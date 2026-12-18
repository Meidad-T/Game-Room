import UIKit
import SpriteKit

/// Where the host puts the small avatar button that opens the quick settings (Music / Sound effects / Haptics) on a
/// stage that hides the shared score bar (`GameStage.hidesHUD`).
public enum QuickSettingsButtonPlacement: Equatable {
    /// Top-left corner of the safe area (default).
    case topLeading
    /// Top-right corner of the safe area.
    case topTrailing
    /// Center of the button, in scene coordinates (y up).
    case at(CGPoint)
    /// No host button: the stage opens the quick settings itself (`showQuickSettings(below:)`), e.g. from its own avatar.
    case hidden
}

// Sound for games (docs/ADDING_A_GAME.md "Sound"). Every call is a silent no-op when the player turned sound off or
// audio is unavailable. Effects are quiet while a replay is fast-forwarded (Skip).
extension GameStage {
    /// Plays a sound effect (see `GameSoundEffect`). `volume` 0...2, `pitch` = rate multiplier, `pan` -1...1.
    public func playSound(_ effect: GameSoundEffect, volume: Float = 1, pitch: Float = 1, pan: Float = 0) {
        guard speed <= 2 else { return }
        GameSound.play(effect, volume: volume, pitch: pitch, pan: pan)
    }

    /// Plays a sound effect panned slightly toward `point` (scene coordinates) — a pop on the left sounds left.
    public func playSound(_ effect: GameSoundEffect, at point: CGPoint, volume: Float = 1, pitch: Float = 1) {
        let w = max(1, size.width)
        let pan = Float(max(-1, min(1, point.x / w * 2 - 1))) * 0.45
        playSound(effect, volume: volume, pitch: pitch, pan: pan)
    }

    /// Starts (or crossfades to) a music track. `tempo` in BPM (nil = the track's own), `intensity` 0...1.
    /// The host stops it automatically when the game screen goes away.
    public func startMusic(_ track: GameMusicTrack, tempo: Double? = nil, intensity: Double = 0.5) {
        GameSound.startMusic(track, tempo: tempo, intensity: intensity, owner: self)
    }

    /// 0 = a calm bed ... 1 = every layer (smoothed). Raise it as the pressure builds, drop it after a big moment.
    public func setMusicIntensity(_ intensity: Double) {
        GameSound.setMusicIntensity(intensity, owner: self)
    }

    /// Glides the music to `bpm`.
    public func setMusicTempo(_ bpm: Double) {
        GameSound.setMusicTempo(bpm, owner: self)
    }

    /// Fades this stage's music out.
    public func stopMusic(fade: TimeInterval = 0.8) {
        GameSound.stopMusic(fade: fade, owner: self)
    }

    /// Opens the quick settings row (Music / Sound effects / Haptics) under `rect` (scene coordinates) — call it when
    /// the player taps their own avatar in a header you draw yourself (`hidesHUD`).
    public func showQuickSettings(below rect: CGRect) {
        quickSettingsHandler?(rect)
    }
}
