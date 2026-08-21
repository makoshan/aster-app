@preconcurrency import AVFoundation
import Foundation

/// Audio for the breathing session: spoken phase cues, a soft tone at each
/// transition, and an optional ambient pad. Everything is synthesized on the
/// device — no bundled tracks, no network, nothing recorded.
@MainActor
final class BreathingAudioGuide {
    private let synthesizer = AVSpeechSynthesizer()
    private let engine = AVAudioEngine()
    private let ambientPlayer = AVAudioPlayerNode()
    private let cuePlayer = AVAudioPlayerNode()
    private var ambientBuffer: AVAudioPCMBuffer?
    private var isEngineRunning = false

    var isVoiceEnabled = true
    var isAmbientEnabled = true

    /// Mixes with whatever the user is already playing and only ducks it while
    /// a cue sounds, so starting a session never silences their own music.
    func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
            .playback,
            mode: .default,
            options: [.mixWithOthers, .duckOthers]
        )
        try? session.setActive(true)
        // Prime everything up front: decoded, prepared players and a running
        // render clock mean each cue later starts in ~a millisecond instead
        // of paying disk/decode/engine-spinup latency at the moment it must
        // land on a second boundary.
        preloadRecordings()
        startEngineIfNeeded()
        if !cuePlayer.isPlaying {
            cuePlayer.play()
        }
    }

    func deactivateSession() {
        stopAmbient()
        activePhrasePlayer?.stop()
        activePhrasePlayer = nil
        synthesizer.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
    }

    func speak(_ phase: BreathingPattern.Phase) {
        guard isVoiceEnabled else { return }
        // A bundled recording (generated once with a natural-voice TTS
        // service) always beats on-device synthesis; the synthesizer is the
        // fallback for builds that ship without the audio files.
        if playRecording(for: phase) {
            return
        }
        // The spoken form (吸气 / 屏住呼吸 / 呼气) at a calm pace, matching how
        // the guided-practice videos this mirrors actually talk; guidance read
        // at announcement speed feels like being ordered around.
        speakText(ttsText(for: phase), rate: 0.48)
    }

    /// What the on-device synthesizer is fed. 屏 is a heteronym the system
    /// voice reads as píng; 秉 carries exactly the bǐng sound and this string
    /// is never displayed anywhere.
    private func ttsText(for phase: BreathingPattern.Phase) -> String {
        switch phase {
        case .hold: L("breathing.spoken.holdTTS")
        default: phase.spokenGuidance
        }
    }

    /// Decoded and prepared once per session; keyed by resource name.
    private var preparedPlayers: [String: AVAudioPlayer] = [:]
    private var activePhrasePlayer: AVAudioPlayer?

    private static let recordingNames = [
        "breathing-inhale", "breathing-hold", "breathing-exhale",
        "breathing-count-3", "breathing-count-2", "breathing-count-1",
    ]

    private func preloadRecordings() {
        guard preparedPlayers.isEmpty else { return }
        for name in Self.recordingNames {
            guard
                let url = Bundle.main.url(forResource: name, withExtension: "mp3"),
                let player = try? AVAudioPlayer(contentsOf: url)
            else { continue }
            player.prepareToPlay()
            preparedPlayers[name] = player
        }
    }

    private static func recordingName(
        for phase: BreathingPattern.Phase
    ) -> String {
        switch phase {
        case .inhale: "breathing-inhale"
        case .hold: "breathing-hold"
        case .exhale: "breathing-exhale"
        }
    }

    private func playPrepared(_ name: String, volume: Float) -> Bool {
        guard LocalizationStore.shared.current == .chineseSimplified else { return false }
        preloadRecordings()
        guard let player = preparedPlayers[name] else { return false }
        activePhrasePlayer?.stop()
        player.currentTime = 0
        player.volume = volume
        activePhrasePlayer = player
        return player.play()
    }

    private func playRecording(for phase: BreathingPattern.Phase) -> Bool {
        synthesizer.stopSpeaking(at: .immediate)
        return playPrepared(Self.recordingName(for: phase), volume: 0.9)
    }

    /// The recorded 三/二/一 for the pre-session countdown. Recordings only:
    /// with no files present the countdown stays silent rather than falling
    /// back to a robotic synthesized number.
    func playCountdownNumber(_ number: Int) {
        guard isVoiceEnabled else { return }
        _ = playPrepared("breathing-count-\(number)", volume: 0.8)
    }

    /// Schedules the phase's pacing beats sample-accurately against the audio
    /// render clock. The phase cue owns beat one; soft ticks begin one second
    /// later, avoiding two sounds on the downbeat. Batching at phase start
    /// removes both UI-frame quantization and per-call dispatch latency.
    ///
    /// `phaseStartedAt` is when the phase actually began, which is up to one
    /// frame before this call: the change is noticed on a UI frame. Without
    /// subtracting that lateness every phase would sit on its own slightly
    /// shifted grid and the ticks would stop agreeing with the numerals.
    func scheduleTicks(count: Int, phaseStartedAt: Date) {
        guard isAmbientEnabled || isVoiceEnabled, count > 0 else { return }
        startEngineIfNeeded()
        guard
            let buffer = tickBuffer(),
            let nodeTime = cuePlayer.lastRenderTime,
            let playerTime = cuePlayer.playerTime(forNodeTime: nodeTime)
        else {
            return
        }
        let sampleRate = buffer.format.sampleRate
        let lateness = max(0, Date().timeIntervalSince(phaseStartedAt))
        for second in 1..<count {
            let offset = Double(second) - lateness
            // A late beat is worse than a missing one.
            guard offset > 0 else { continue }
            let when = AVAudioTime(
                sampleTime: playerTime.sampleTime
                    + AVAudioFramePosition(offset * sampleRate),
                atRate: sampleRate
            )
            cuePlayer.scheduleBuffer(
                buffer,
                at: when,
                options: [],
                completionHandler: nil
            )
        }
        if !cuePlayer.isPlaying {
            cuePlayer.play()
        }
    }

    private var cachedTickBuffer: AVAudioPCMBuffer?

    private func tickBuffer() -> AVAudioPCMBuffer? {
        if let cachedTickBuffer { return cachedTickBuffer }
        cachedTickBuffer = makeToneBuffer(
            frequency: 330,
            duration: 0.3,
            amplitude: 0.04
        )
        return cachedTickBuffer
    }

    /// The best-sounding voice for the current interface language: premium and
    /// enhanced variants (downloadable in 设置 → 辅助功能 → 朗读内容) beat the
    /// compact default by a wide margin, and cost nothing to prefer.
    ///
    /// 每次取而不缓存成 `static let`：呼吸引导会念出「吸气」「呼气」，用户切到
    /// 英文之后还用中文音色念英文，出来的是一串听不懂的音。
    private static var preferredVoice: AVSpeechSynthesisVoice? {
        let tag = LocalizationStore.shared.current.speechLanguageTag
        let candidates = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == tag }
        let ranking: [AVSpeechSynthesisVoiceQuality] = [.premium, .enhanced]
        for quality in ranking {
            if let voice = candidates.first(where: { $0.quality == quality }) {
                return voice
            }
        }
        return AVSpeechSynthesisVoice(language: tag)
    }

    private func speakText(_ text: String, rate: Double) {
        guard isVoiceEnabled else { return }
        // A cue that arrives late is worse than none: drop the previous one
        // rather than queueing behind it.
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.preferredVoice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(rate)
        utterance.pitchMultiplier = 0.9
        utterance.volume = 0.7
        synthesizer.speak(utterance)
    }


    /// The phase's downbeat, at second zero. Rising tone to breathe in, steady
    /// for the hold, falling to let go.
    ///
    /// It is beat one; later pacing ticks start one second into the phase.
    func playCue(for phase: BreathingPattern.Phase) {
        guard isAmbientEnabled || isVoiceEnabled else { return }
        let frequency: Double
        switch phase {
        case .inhale: frequency = 528
        case .hold: frequency = 440
        case .exhale: frequency = 396
        }
        guard
            let buffer = makeToneBuffer(
                frequency: frequency,
                duration: 0.14,
                amplitude: 0.15
            )
        else { return }
        startEngineIfNeeded()
        cuePlayer.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        if !cuePlayer.isPlaying {
            cuePlayer.play()
        }
    }

    func startAmbient() {
        guard isAmbientEnabled else { return }
        startEngineIfNeeded()
        guard let buffer = ambientPadBuffer() else { return }
        ambientPlayer.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
        ambientPlayer.volume = 0.16
        if !ambientPlayer.isPlaying {
            ambientPlayer.play()
        }
    }

    func stopAmbient() {
        ambientPlayer.stop()
        cuePlayer.stop()
        if isEngineRunning {
            engine.stop()
            isEngineRunning = false
        }
    }

    private func startEngineIfNeeded() {
        guard !isEngineRunning else { return }
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)
        guard let format else { return }
        if ambientPlayer.engine == nil {
            engine.attach(ambientPlayer)
            engine.connect(ambientPlayer, to: engine.mainMixerNode, format: format)
        }
        if cuePlayer.engine == nil {
            engine.attach(cuePlayer)
            engine.connect(cuePlayer, to: engine.mainMixerNode, format: format)
        }
        do {
            try engine.start()
            isEngineRunning = true
        } catch {
            isEngineRunning = false
        }
    }

    /// A slow two-note pad. Deliberately plain: this is a background texture
    /// to breathe over, not something to listen to.
    private func ambientPadBuffer() -> AVAudioPCMBuffer? {
        if let ambientBuffer { return ambientBuffer }
        let sampleRate = 44_100.0
        let duration = 12.0
        guard
            let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(sampleRate * duration)
            ),
            let channel = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = buffer.frameCapacity

        let root = 174.0
        let fifth = 261.0
        for frame in 0..<Int(buffer.frameLength) {
            let time = Double(frame) / sampleRate
            // Very slow amplitude drift so the loop point is inaudible.
            let drift = 0.5 + 0.5 * sin(2 * .pi * time / duration)
            let value = sin(2 * .pi * root * time) * 0.6
                + sin(2 * .pi * fifth * time) * 0.4 * drift
            channel[frame] = Float(value * 0.25)
        }
        ambientBuffer = buffer
        return buffer
    }

    private func makeToneBuffer(
        frequency: Double,
        duration: Double,
        amplitude: Double
    ) -> AVAudioPCMBuffer? {
        let sampleRate = 44_100.0
        guard
            let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(sampleRate * duration)
            ),
            let channel = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = buffer.frameCapacity

        let frames = Int(buffer.frameLength)
        for frame in 0..<frames {
            let time = Double(frame) / sampleRate
            // Fade both ends; a raw square edge clicks.
            let progress = Double(frame) / Double(frames)
            let envelope = sin(.pi * progress)
            channel[frame] = Float(
                sin(2 * .pi * frequency * time) * amplitude * envelope
            )
        }
        return buffer
    }
}
