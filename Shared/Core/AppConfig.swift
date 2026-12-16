import Foundation

/// App-wide configuration in ONE place.
public enum AppConfig {
    /// Every game message links here. Phones/Macs WITHOUT Game Room that open the link see the "coming soon"
    /// page (source: ~/Documents/Random Projects/Magic Games Website/gameroom/play/index.html — it reads `?g=<game>`
    /// to name the game). When the site is hosted, set this to its real address, e.g.
    /// "https://<your-domain>/gameroom/play/". Only NEW messages use the new address; old ones keep theirs.
    public static let messageLinkBase = "https://gameroom.app/play/"

    /// The App Store ID once Game Room is published. iOS itself offers recipients without the app an App Store
    /// download for iMessage-app bubbles once the app is live; keep this for in-app share links.
    public static let appStoreID: String? = nil

    /// Send turns as live bubbles (`MSMessageLiveLayout`: each phone draws its own "You win" / "Your turn" bubble)
    /// when the friend's app can render them and the user's "Live bubbles" switch is on. `false` = always the
    /// spoiler-free template bubble (the safe fallback). See `LiveBubbles`.
    public static let liveBubbles = true
}
