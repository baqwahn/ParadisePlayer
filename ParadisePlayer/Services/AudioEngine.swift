import AVFoundation
import Observation

/// Wiedergabe mit AVAudioEngine:
/// Player -> Varispeed (Pitch wie am Plattenspieler) -> TimePitch (Key Lock) -> EQ -> Gain -> Ausgang.
/// Bei Pitch 0 sind Varispeed und TimePitch umgangen, der Klang bleibt unverändert.
@MainActor
@Observable
final class AudioEngine {
    private(set) var isPlaying = false
    private(set) var isLoaded = false
    private(set) var duration: TimeInterval = 0

    // Pitch
    var pitchPercent: Double = 0 { didSet { applyPitch() } }
    var keyLock = false { didSet { applyPitch() } }

    // Equalizer (3 Bänder wie am DJ-Mixer, erweiterbar)
    static let eqBandNames = ["Low", "Mid", "High"]
    static let eqGainRange: ClosedRange<Float> = -26...10
    var eqEnabled = true { didSet { applyEQ() } }
    var eqGains: [Float] = [0, 0, 0] { didSet { applyEQ() } }
    var eqKills: [Bool] = [false, false, false] { didSet { applyEQ() } }

    /// Lautheitsausgleich in dB (vom AppModel aus LUFS und Ziel berechnet).
    var normalizationDB: Float = 0 { didSet { applyGain() } }
    /// Lautstärke der App (0…1), am Mac per Regler.
    var volume: Float = 1 { didSet { applyGain() } }

    var isEQActive: Bool {
        eqEnabled && (eqGains.contains { $0 != 0 } || eqKills.contains(true))
    }

    /// Wird aufgerufen, wenn ein Track bis zum Ende gespielt wurde.
    @ObservationIgnored var onTrackFinished: (() -> Void)?
    /// Wird bei Play, Pause, Springen und Tempo-Änderung aufgerufen (für Sperrbildschirm-Anzeige).
    @ObservationIgnored var onPlaybackChange: (() -> Void)?

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let varispeed = AVAudioUnitVarispeed()
    private let timePitch = AVAudioUnitTimePitch()
    private let eq = AVAudioUnitEQ(numberOfBands: 3)
    /// Verstärker für Lautheitsausgleich und Lautstärke (nur globalGain, kein Filter).
    private let gain = AVAudioUnitEQ(numberOfBands: 1)
    @ObservationIgnored private var gainTask: Task<Void, Never>?

    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private var connectedFormat: AVAudioFormat?
    @ObservationIgnored private var segmentStartFrame: AVAudioFramePosition = 0
    @ObservationIgnored private var pausedFrame: AVAudioFramePosition = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        configureSession()
        engine.attach(player)
        engine.attach(varispeed)
        engine.attach(timePitch)
        engine.attach(eq)
        engine.attach(gain)
        gain.bands[0].bypass = true
        configureEQBands()
        if let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2) {
            connectChain(format: format)
        }
        applyPitch()
        applyEQ()
        applyGain()
        observeNotifications()
    }

    // MARK: Laden

    func load(url: URL) throws {
        stopPlayer()
        let newFile = try AVAudioFile(forReading: url)
        let format = newFile.processingFormat
        if connectedFormat?.sampleRate != format.sampleRate || connectedFormat?.channelCount != format.channelCount {
            engine.stop()
            connectChain(format: format)
        }
        file = newFile
        duration = Double(newFile.length) / format.sampleRate
        pausedFrame = 0
        isLoaded = true
        try startEngineIfNeeded()
    }

    func unload() {
        stopPlayer()
        file = nil
        isLoaded = false
        duration = 0
        pausedFrame = 0
    }

    // MARK: Transport

    func play() {
        guard let file, !isPlaying else { return }
        do { try startEngineIfNeeded() } catch { return }
        guard schedule(file: file, from: pausedFrame) else {
            onTrackFinished?()
            return
        }
        // Die ersten ~0,25 s vorab dekodieren, damit nach einem Sprung nichts stottert
        player.prepare(withFrameCount: AVAudioFrameCount(file.processingFormat.sampleRate * 0.25))
        isPlaying = true
        onPlaybackChange?()

        // Wurde die Engine gerade erst gestartet (Kaltstart), kurz warten,
        // bis die Audio-Ausgabe stabil läuft, und dann weich einblenden.
        let sinceStart = engineStartTime.map { ContinuousClock.now - $0 } ?? .seconds(10)
        let coldStart = sinceStart < .milliseconds(600)
        let gen = generation
        fadeTask?.cancel()
        engine.mainMixerNode.outputVolume = 0
        fadeTask = Task { [weak self] in
            if coldStart {
                try? await Task.sleep(for: .milliseconds(600) - sinceStart)
            }
            guard let self, !Task.isCancelled, self.generation == gen, self.isPlaying else { return }
            self.player.play()
            await self.fadeIn(milliseconds: coldStart ? 300 : 60)
        }
    }

    /// Blendet die Lautstärke von 0 auf 1 ein (verhindert Knacken beim Start und beim Springen).
    private func fadeIn(milliseconds: Int) async {
        let steps = max(1, milliseconds / 10)
        for step in 1...steps {
            try? await Task.sleep(for: .milliseconds(10))
            if Task.isCancelled { return }
            engine.mainMixerNode.outputVolume = Float(step) / Float(steps)
        }
        engine.mainMixerNode.outputVolume = 1
    }

    func pause() {
        guard isPlaying else { return }
        pausedFrame = currentFrame()
        stopPlayer()
        onPlaybackChange?()
    }

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    func seek(to time: TimeInterval) {
        guard let file else { return }
        let sampleRate = file.processingFormat.sampleRate
        let clamped = max(0, min(time, duration))
        let wasPlaying = isPlaying
        // Erst stumm schalten, dann stoppen: kein Knacken beim Abbrechen
        if wasPlaying { engine.mainMixerNode.outputVolume = 0 }
        stopPlayer()
        // Tempo- und EQ-Bausteine leeren, sonst spielen sie noch Reste der alten Stelle
        varispeed.reset()
        timePitch.reset()
        eq.reset()
        pausedFrame = min(AVAudioFramePosition(clamped * sampleRate), max(file.length - 1, 0))
        if wasPlaying { play() } else { onPlaybackChange?() }
    }

    var currentTime: TimeInterval {
        guard let file else { return 0 }
        return Double(currentFrame()) / file.processingFormat.sampleRate
    }

    // MARK: EQ

    func resetEQ() {
        eqGains = [0, 0, 0]
        eqKills = [false, false, false]
    }

    // MARK: Intern

    private func currentFrame() -> AVAudioFramePosition {
        guard isPlaying,
              let nodeTime = player.lastRenderTime,
              let playerTime = player.playerTime(forNodeTime: nodeTime) else { return pausedFrame }
        let frame = segmentStartFrame + playerTime.sampleTime
        return min(max(frame, 0), file?.length ?? 0)
    }

    /// Plant die Wiedergabe ab `frame`. Gibt `false` zurück, wenn nichts mehr zu spielen ist.
    private func schedule(file: AVAudioFile, from frame: AVAudioFramePosition) -> Bool {
        let remaining = file.length - frame
        guard remaining > 0 else { return false }
        segmentStartFrame = frame
        let gen = generation
        player.scheduleSegment(
            file,
            startingFrame: frame,
            frameCount: AVAudioFrameCount(remaining),
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { @Sendable _ in
            Task { @MainActor in self.segmentFinished(generation: gen) }
        }
        return true
    }

    private func segmentFinished(generation gen: Int) {
        // Ältere Segmente (nach Seek, Pause oder Trackwechsel) ignorieren.
        guard gen == generation, isPlaying else { return }
        isPlaying = false
        pausedFrame = file?.length ?? 0
        onPlaybackChange?()
        onTrackFinished?()
    }

    private func stopPlayer() {
        generation += 1
        fadeTask?.cancel()
        player.stop()
        isPlaying = false
    }

    private func startEngineIfNeeded() throws {
        guard !engine.isRunning else { return }
        engine.prepare()
        try engine.start()
        engineStartTime = .now
    }

    private func connectChain(format: AVAudioFormat) {
        engine.disconnectNodeOutput(player)
        engine.disconnectNodeOutput(varispeed)
        engine.disconnectNodeOutput(timePitch)
        engine.disconnectNodeOutput(eq)
        engine.disconnectNodeOutput(gain)
        engine.connect(player, to: varispeed, format: format)
        engine.connect(varispeed, to: timePitch, format: format)
        engine.connect(timePitch, to: eq, format: format)
        engine.connect(eq, to: gain, format: format)
        engine.connect(gain, to: engine.mainMixerNode, format: format)
        connectedFormat = format
    }

    /// Setzt Ausgleich + Lautstärke als Verstärkung, weich über ca. 0,2 s (kein Sprung, kein Knacken).
    private func applyGain() {
        let volumeDB: Float = volume <= 0.001 ? -96 : 20 * log10(volume)
        let target = max(-96, min(24, normalizationDB + volumeDB))
        let start = gain.globalGain
        gainTask?.cancel()
        guard abs(target - start) > 0.05 else { gain.globalGain = target; return }
        gainTask = Task { [weak self] in
            let steps = 10
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(20))
                guard let self, !Task.isCancelled else { return }
                self.gain.globalGain = start + (target - start) * Float(step) / Float(steps)
            }
        }
    }

    private func applyPitch() {
        let rate = Float(1 + pitchPercent / 100)
        let neutral = abs(pitchPercent) < 0.0001
        if keyLock {
            varispeed.bypass = true
            timePitch.rate = rate
            timePitch.pitch = 0
            timePitch.bypass = neutral
        } else {
            timePitch.bypass = true
            varispeed.rate = rate
            varispeed.bypass = neutral
        }
        onPlaybackChange?()
    }

    private func configureEQBands() {
        let bands = eq.bands
        bands[0].filterType = .lowShelf
        bands[0].frequency = 150
        bands[1].filterType = .parametric
        bands[1].frequency = 1_000
        bands[1].bandwidth = 1.5
        bands[2].filterType = .highShelf
        bands[2].frequency = 4_500
        for band in bands {
            band.gain = 0
            band.bypass = false
        }
    }

    private func applyEQ() {
        for (i, band) in eq.bands.enumerated() where i < eqGains.count {
            band.gain = eqKills[i] ? -96 : eqGains[i]
        }
        eq.bypass = !eqEnabled
    }

    private func configureSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        // Aktiviert wird erst vor dem ersten Laden, siehe activateSessionIfNeeded()
        #endif
    }

    @ObservationIgnored private var sessionActive = false
    @ObservationIgnored private var engineStartTime: ContinuousClock.Instant?
    @ObservationIgnored private var fadeTask: Task<Void, Never>?

    /// Aktiviert die Audiositzung im Hintergrund und wartet darauf, bevor die Engine startet.
    /// So stellt iOS die Ausgabe nicht mitten im Abspielen um (das hat geknackt).
    func activateSessionIfNeeded() async {
        guard !sessionActive else { return }
        #if os(iOS)
        await Task.detached(priority: .userInitiated) {
            try? AVAudioSession.sharedInstance().setActive(true)
        }.value
        #endif
        sessionActive = true
        // Engine mit dem nun gültigen Ausgabeformat neu starten
        if engine.isRunning {
            engine.stop()
        }
    }

    private func observeNotifications() {
        let center = NotificationCenter.default

        #if os(iOS)
        // Kopfhörer abgezogen -> pausieren
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
            }
        })

        // Anruf o. Ä. -> pausieren
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                if type == AVAudioSession.InterruptionType.began.rawValue { self?.pause() }
            }
        })
        #endif

        // Audio-Hardware hat gewechselt, Engine wurde vom System gestoppt
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        })
    }

    private func handleConfigurationChange() {
        guard isPlaying else { return }
        pausedFrame = currentFrame()
        stopPlayer()
    }
}
