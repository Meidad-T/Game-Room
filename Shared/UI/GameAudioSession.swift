import AVFoundation

/// The ONE audio-session policy of Game Room. The core sound (`GameSound`) and the games with their own audio engine
/// (Beat Pads, Sing It Back) all go through it, so none of them undoes what another one needs:
/// - Resting category: `.ambient` + `.mixWithOthers` (the silent switch mutes it, other apps' audio keeps playing).
/// - A game may take `.playback` (hear something over the silent switch, other audio ducks) or `.record`
///   (`.playAndRecord` + speaker) while it needs it, then `relax()` back to `.ambient`. Taking `.record` stops any
///   core music first (it must never be recorded).
/// - `relax()` deactivates the session (other apps' audio comes back to full volume) only when the core engine is not
///   running: deactivating under a running engine would cut Game Room's own effects.
/// - The core engine never changes a category a game took (`activateForCoreSound`): it only turns the default
///   `.soloAmbient` into `.ambient`.
/// Every call swallows errors: no audio session = a silent game, never a crash.
public enum GameAudioSession {
    public enum Mode: Equatable { case ambient, playback, record }

    /// The mode a game asked for last (nil = none yet, or the last change failed and is retried next time).
    public private(set) static var mode: Mode?

    /// Takes `m` (sets the category when it isn't already that one — also after a media-services reset wiped it) and
    /// ALWAYS (re)activates the session: an interruption or `relax()` leaves it inactive with the same category, and a
    /// recorder started on an inactive session gets no input. False = the session refused (stay silent / no mic).
    @discardableResult
    public static func use(_ m: Mode) -> Bool {
        // The microphone is about to listen: Game Room's background music (whoever asked for it) fades out first so it
        // never ends up in a recording.
        if m == .record { GameSound.stopMusic(fade: 0.15) }
        let s = AVAudioSession.sharedInstance()
        do {
            if mode != m || s.category != category(m) {
                try setCategory(m, on: s)
                mode = m
            }
            try s.setActive(true)
            return true
        } catch {
            mode = nil
            NSLog("GameRoom audio session (\(m)) failed: \(error)")
            return false
        }
    }

    /// Back to `.ambient`; the session is deactivated (`.notifyOthersOnDeactivation`) unless Game Room's core engine
    /// is running right now.
    public static func relax() {
        let s = AVAudioSession.sharedInstance()
        if mode != .ambient || s.category != .ambient {
            try? setCategory(.ambient, on: s)
            mode = .ambient
        }
        guard !GameSoundEngine.shared.isEngineRunning else { return }
        try? s.setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Core engine (`GameSoundEngine`): `.ambient` over the default category only, then active.
    static func activateForCoreSound() {
        let s = AVAudioSession.sharedInstance()
        if s.category == .soloAmbient { try? setCategory(.ambient, on: s) }
        try? s.setActive(true)
    }

    private static func category(_ m: Mode) -> AVAudioSession.Category {
        switch m {
        case .ambient: return .ambient
        case .playback: return .playback
        case .record: return .playAndRecord
        }
    }

    private static func setCategory(_ m: Mode, on s: AVAudioSession) throws {
        switch m {
        case .ambient: try s.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        case .playback: try s.setCategory(.playback, mode: .default, options: [.duckOthers])
        case .record: try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        }
    }
}
