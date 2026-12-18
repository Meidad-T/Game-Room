import Foundation

/// Game Room's sound: synthesized effects + procedural background music (all in code, no audio files), and the
/// player's sound settings. Safe to call from anywhere at any time — when audio is off or unavailable every call is a
/// silent no-op. Games: use the `GameStage` helpers (`playSound`, `startMusic`, `setMusicIntensity`, `stopMusic`);
/// party games / UIKit screens call `GameSound` directly.
///
///     GameSound.play(.correct)
///     GameSound.startMusic(.quiz, tempo: 136, intensity: 0.3, owner: self)
///     GameSound.setMusicIntensity(0.9)         // the clock is running out
///     GameSound.stopMusic(owner: self)
///
/// Settings live in `SharedDefaults` (App Group): the home-screen app's switches and the in-game quick settings (tap
/// your own avatar) change them for every game. `settingsDidChange` is posted for music, effects AND haptics changes.
public enum GameSound {
    /// Posted (main thread) when `musicEnabled`, `effectsEnabled` or `Haptics.isEnabled` changes.
    public static let settingsDidChange = Notification.Name("GameRoomSoundSettingsDidChange")

    private static let musicKey = "gr.music"
    private static let effectsKey = "gr.soundEffects"

    /// Background music on/off. On by default. Turning it off fades the playing track out at once; turning it back on
    /// fades the requested track in again.
    public static var musicEnabled: Bool {
        get { SharedDefaults.store.object(forKey: musicKey) as? Bool ?? true }
        set {
            guard newValue != musicEnabled else { return }
            SharedDefaults.store.set(newValue, forKey: musicKey)
            onMain { GameSoundEngine.shared.musicEnabledChanged(newValue) }
            postChange()
        }
    }

    /// Sound effects on/off. On by default. Turning it off also silences effects that are still ringing.
    public static var effectsEnabled: Bool {
        get { SharedDefaults.store.object(forKey: effectsKey) as? Bool ?? true }
        set {
            guard newValue != effectsEnabled else { return }
            SharedDefaults.store.set(newValue, forKey: effectsKey)
            onMain { GameSoundEngine.shared.effectsEnabledChanged(newValue) }
            postChange()
        }
    }

    static func postChange() {
        onMain { NotificationCenter.default.post(name: settingsDidChange, object: nil) }
    }

    // MARK: Effects

    /// Plays an effect now. `volume` 0...2 (1 = the library's balanced level), `pitch` = playback-rate multiplier
    /// (1 = as designed, 2 = an octave up), `pan` -1 (left) ... 1 (right). Repeated taps / pops cycle through a few
    /// pitch variants automatically. Up to 48 sounds overlap (music included); the oldest is reused after that.
    public static func play(_ effect: GameSoundEffect, volume: Float = 1, pitch: Float = 1, pan: Float = 0) {
        onMain { GameSoundEngine.shared.play(effect, volume: volume, pitch: pitch, pan: pan) }
    }

    /// Renders the effect library off the main thread so the first sounds are instant (the hosts call it).
    public static func prepare() {
        onMain { GameSoundEngine.shared.prepareEffects() }
    }

    // MARK: Music

    /// Starts (or crossfades to) `track` at `tempo` BPM (nil = the track's own) and `intensity` 0...1 (0 = a calm bed,
    /// 1 = every layer, fills and risers). Same track already playing: only tempo / intensity change.
    /// `owner`: who started it — `stopMusic(owner:)` / `setMusicIntensity(_:owner:)` from anyone else are ignored, so a
    /// screen going away never stops the next screen's music (the game hosts stop their stage's music automatically).
    public static func startMusic(_ track: GameMusicTrack, tempo: Double? = nil, intensity: Double = 0.5, owner: AnyObject? = nil) {
        onMain { GameSoundEngine.shared.startMusic(track, tempo: tempo, intensity: intensity, owner: owner) }
    }

    /// 0...1, smoothed (rises over ~0.5 s, drops in ~0.2 s): layers come in / out with it.
    public static func setMusicIntensity(_ intensity: Double, owner: AnyObject? = nil) {
        onMain { GameSoundEngine.shared.setIntensity(intensity, owner: owner) }
    }

    /// New tempo in BPM (50...200), glides there in ~0.5 s.
    public static func setMusicTempo(_ bpm: Double, owner: AnyObject? = nil) {
        onMain { GameSoundEngine.shared.setTempo(bpm, owner: owner) }
    }

    /// Fades the music out over `fade` seconds.
    public static func stopMusic(fade: TimeInterval = 0.8, owner: AnyObject? = nil) {
        onMain { GameSoundEngine.shared.stopMusic(fade: fade, owner: owner) }
    }

    /// The track asked for right now (it may be silent: music off, app in the background, still building).
    public static var requestedTrack: GameMusicTrack? { GameSoundEngine.shared.request?.track }

    private static func onMain(_ body: @escaping () -> Void) {
        if Thread.isMainThread { body() } else { DispatchQueue.main.async(execute: body) }
    }
}
