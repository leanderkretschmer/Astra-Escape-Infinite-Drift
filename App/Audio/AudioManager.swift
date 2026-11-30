import AVFoundation
import Observation
import UIKit
import os

/// Zentrales Audio-System: Musik (Crossfade, Loop) und Soundeffekte (Voice-Pool).
///
/// **Audio-Session `.ambient`:** Ein Casual-Game soll die Musik/Podcasts des Spielers nicht
/// abwürgen und den Stummschalter respektieren. `.ambient` mischt sich mit anderen Apps.
/// Läuft bereits fremde Musik (`secondaryAudioShouldBeSilencedHint`), pausiert unsere Musik
/// automatisch – die Soundeffekte bleiben aktiv.
///
/// **SFX:** `AVAudioEngine` mit festem Pool aus Player-Voices (Player → Varispeed → SFX-Mixer).
/// Puffer werden einmal vorgeladen; Varispeed liefert die Tonhöhen-Variation.
///
/// **Musik:** Zwei `AVAudioPlayer` im Wechsel, Endlosschleife, sanftes Überblenden.
@MainActor
@Observable
final class AudioManager {
    static let shared = AudioManager()

    // MARK: Einstellungen (UserDefaults)

    var musicVolume: Float {
        didSet { defaults.set(musicVolume, forKey: Keys.music); applyMusicVolume(fade: 0.15) }
    }
    var sfxVolume: Float {
        didSet { defaults.set(sfxVolume, forKey: Keys.sfx); sfxMixer.outputVolume = sfxVolume }
    }
    var isMuted: Bool {
        didSet { defaults.set(isMuted, forKey: Keys.muted); applyMuteState() }
    }

    // MARK: Interner Zustand

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let log = Logger(subsystem: "AstraEscape", category: "Audio")

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let sfxMixer = AVAudioMixerNode()
    @ObservationIgnored private var voices: [Voice] = []
    @ObservationIgnored private var nextVoice = 0
    @ObservationIgnored private var buffers: [SoundEvent: AVAudioPCMBuffer] = [:]
    @ObservationIgnored private var lastPlayed: [SoundEvent: TimeInterval] = [:]
    @ObservationIgnored private var creditChain = 0

    @ObservationIgnored private var currentTrack: MusicTrack?
    @ObservationIgnored private var musicPlayer: AVAudioPlayer?
    @ObservationIgnored private var fadingPlayers: [AVAudioPlayer] = []

    @ObservationIgnored private var isPrepared = false
    @ObservationIgnored private var isInterrupted = false
    @ObservationIgnored private var isInBackground = false
    @ObservationIgnored private var otherAudioPlaying = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private static let voiceCount = 12
    private static let crossfade: TimeInterval = 1.6

    private enum Keys {
        static let music = "astra.audio.musicVolume"
        static let sfx = "astra.audio.sfxVolume"
        static let muted = "astra.audio.muted"
    }

    private struct Voice {
        let player: AVAudioPlayerNode
        let varispeed: AVAudioUnitVarispeed
    }

    private init() {
        musicVolume = defaults.object(forKey: Keys.music) as? Float ?? 0.7
        sfxVolume = defaults.object(forKey: Keys.sfx) as? Float ?? 0.9
        isMuted = defaults.bool(forKey: Keys.muted)
        #if DEBUG && targetEnvironment(simulator)
        // Simulator-Läufe (Tests, Screenshots) spielen sonst hörbar auf dem Mac.
        // Ton nur mit Startargument `-AstraSound`. Wird nicht gespeichert (kein didSet im init).
        if !ProcessInfo.processInfo.arguments.contains("-AstraSound") {
            isMuted = true
        }
        #endif
    }

    // MARK: Start

    /// Session konfigurieren, Puffer laden, Engine starten. Mehrfachaufrufe sind harmlos.
    func prepare() {
        guard !isPrepared else { return }
        isPrepared = true
        configureSession()
        loadBuffers()
        buildGraph()
        startEngine()
        observeSystem()
    }

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.ambient, mode: .default)
            try session.setActive(true)
        } catch {
            log.error("Audio-Session konnte nicht aktiviert werden: \(error.localizedDescription)")
        }
        otherAudioPlaying = session.secondaryAudioShouldBeSilencedHint
    }

    private func loadBuffers() {
        for event in SoundEvent.allCases {
            guard let url = Bundle.main.url(forResource: event.rawValue, withExtension: "caf") else {
                log.error("Sound fehlt im Bundle: \(event.rawValue).caf")
                continue
            }
            do {
                let file = try AVAudioFile(forReading: url)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(file.length)) else { continue }
                try file.read(into: buffer)
                buffers[event] = buffer
            } catch {
                log.error("Sound \(event.rawValue) nicht lesbar: \(error.localizedDescription)")
            }
        }
    }

    private func buildGraph() {
        // Alle SFX-Dateien sind Mono/44,1 kHz – ein gemeinsames Format für alle Voices.
        let format = buffers.values.first?.format
            ?? AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        engine.attach(sfxMixer)
        engine.connect(sfxMixer, to: engine.mainMixerNode, format: nil)
        sfxMixer.outputVolume = sfxVolume
        for _ in 0..<Self.voiceCount {
            let voice = Voice(player: AVAudioPlayerNode(), varispeed: AVAudioUnitVarispeed())
            engine.attach(voice.player)
            engine.attach(voice.varispeed)
            engine.connect(voice.player, to: voice.varispeed, format: format)
            engine.connect(voice.varispeed, to: sfxMixer, format: format)
            voices.append(voice)
        }
        engine.prepare()
    }

    private func startEngine() {
        guard !engine.isRunning, !isInterrupted, !isInBackground else { return }
        do {
            try engine.start()
        } catch {
            log.error("Audio-Engine startet nicht: \(error.localizedDescription)")
        }
    }

    // MARK: Soundeffekte

    func play(_ event: SoundEvent) {
        guard isPrepared, !isMuted, sfxVolume > 0, let buffer = buffers[event] else { return }
        startEngine()
        guard engine.isRunning else { return }

        let now = ProcessInfo.processInfo.systemUptime
        let last = lastPlayed[event] ?? 0
        guard now - last >= event.minInterval else { return }

        // Credit-Ketten steigen leicht in der Tonhöhe – schnelle Pickups klingen nach „Combo“.
        var rate: Float = 1
        if event == .creditPickup {
            creditChain = now - last < 0.7 ? min(creditChain + 1, 8) : 0
            rate += Float(creditChain) * 0.025
        }
        lastPlayed[event] = now
        if event.rateJitter > 0 {
            rate += Float.random(in: -event.rateJitter...event.rateJitter)
        }

        // Round-Robin: die älteste Voice wird notfalls abgeschnitten.
        let voice = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        voice.player.stop()
        voice.varispeed.rate = rate
        voice.player.volume = event.baseVolume
        voice.player.scheduleBuffer(buffer, at: nil, options: [])
        voice.player.play()
    }

    // MARK: Musik

    /// Wechselt (mit Überblendung) zum gewünschten Track; `nil` blendet die Musik aus.
    func playMusic(_ track: MusicTrack?) {
        prepare()
        guard track != currentTrack else { return }
        currentTrack = track
        fadeOutCurrent()
        guard let track else { return }

        guard let url = Bundle.main.url(forResource: track.rawValue, withExtension: "m4a") else {
            log.error("Musik fehlt im Bundle: \(track.rawValue).m4a")
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1
            player.volume = 0
            player.prepareToPlay()
            musicPlayer = player
            if canPlayMusic {
                player.play()
                player.setVolume(targetMusicVolume(for: track), fadeDuration: Self.crossfade)
            }
        } catch {
            log.error("Musik \(track.rawValue) nicht abspielbar: \(error.localizedDescription)")
        }
    }

    private var canPlayMusic: Bool {
        !isMuted && !isInterrupted && !isInBackground && !otherAudioPlaying
    }

    private func targetMusicVolume(for track: MusicTrack) -> Float {
        musicVolume * track.gain
    }

    private func fadeOutCurrent() {
        guard let old = musicPlayer else { return }
        musicPlayer = nil
        old.setVolume(0, fadeDuration: Self.crossfade)
        fadingPlayers.append(old)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.crossfade + 0.1))
            old.stop()
            self?.fadingPlayers.removeAll { $0 === old }
        }
    }

    private func applyMusicVolume(fade: TimeInterval) {
        guard let player = musicPlayer, let track = currentTrack, player.isPlaying else { return }
        player.setVolume(targetMusicVolume(for: track), fadeDuration: fade)
    }

    /// Spielt/pausiert die Musik passend zum aktuellen Zustand (Stumm, Unterbrechung, Hintergrund …).
    private func refreshMusicPlayback(fade: TimeInterval = 0.8) {
        guard let player = musicPlayer, let track = currentTrack else { return }
        if canPlayMusic {
            if !player.isPlaying {
                player.volume = 0
                player.play()
            }
            player.setVolume(targetMusicVolume(for: track), fadeDuration: fade)
        } else if player.isPlaying {
            player.pause()
        }
    }

    private func applyMuteState() {
        if isMuted {
            voices.forEach { $0.player.stop() }
        }
        refreshMusicPlayback(fade: 0.4)
    }

    // MARK: Systemereignisse (Anruf, Hintergrund, Fremd-Audio, Medien-Reset)

    private func observeSystem() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: session, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            let began = AVAudioSession.InterruptionType(rawValue: raw) == .began
            MainActor.assumeIsolated { self?.handleInterruption(began: began) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.silenceSecondaryAudioHintNotification,
                                            object: session, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt ?? 0
            let begin = AVAudioSession.SilenceSecondaryAudioHintType(rawValue: raw) == .begin
            MainActor.assumeIsolated {
                self?.otherAudioPlaying = begin
                self?.refreshMusicPlayback()
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMediaReset() }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange,
                                            object: engine, queue: .main) { [weak self] _ in
            // Z. B. Kopfhörer ab-/angesteckt: Engine hat gestoppt und muss neu gestartet werden.
            MainActor.assumeIsolated { self?.startEngine() }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setBackground(true) }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setBackground(false) }
        })
    }

    private func handleInterruption(began: Bool) {
        isInterrupted = began
        if began {
            musicPlayer?.pause()
        } else {
            reactivate()
        }
    }

    private func setBackground(_ background: Bool) {
        isInBackground = background
        if background {
            musicPlayer?.pause()
            engine.pause()
        } else {
            reactivate()
        }
    }

    private func reactivate() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(true)
        otherAudioPlaying = session.secondaryAudioShouldBeSilencedHint
        startEngine()
        refreshMusicPlayback()
    }

    /// Nach einem Medien-Server-Reset sind alle Audio-Objekte ungültig: Session und Musik neu aufsetzen.
    private func handleMediaReset() {
        configureSession()
        engine.stop()
        startEngine()
        let track = currentTrack
        musicPlayer?.stop()
        musicPlayer = nil
        currentTrack = nil
        playMusic(track)
    }
}
