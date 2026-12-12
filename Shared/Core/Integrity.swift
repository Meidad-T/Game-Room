import Foundation
import CryptoKit
import MachO

/// Signs packets so a message can't be edited in transit or by hand (e.g. rewriting the URL to give
/// yourself points). The key ships inside the app, so this stops casual tampering and URL-editing
/// tools — the REAL protection is that every receiver replays the moves with its own rules
/// (`MatchEngine.replay`), so forged outcomes are impossible no matter what.
enum PacketSigner {
    // Split + masked so the key isn't one greppable string in the binary.
    private static let a: [UInt8] = [0x3c, 0x91, 0x5e, 0xd2, 0x07, 0xaa, 0x61, 0x48, 0xf3, 0x2b, 0x9c, 0x10, 0x77, 0xe4, 0x05, 0xb8,
                                     0x5a, 0xc3, 0x26, 0x8f, 0x41, 0xde, 0x13, 0x6c, 0xa9, 0x30, 0xf5, 0x82, 0x1d, 0x6b, 0xc7, 0x94]
    private static let b: [UInt8] = [0x71, 0x0e, 0xb3, 0x45, 0xc8, 0x1f, 0x9a, 0x27, 0x66, 0xd0, 0x3b, 0xe9, 0x84, 0x52, 0xae, 0x09,
                                     0xf1, 0x6d, 0x98, 0x23, 0xbe, 0x47, 0x7c, 0xd5, 0x02, 0x8b, 0x5f, 0x36, 0xe0, 0x19, 0xa4, 0x4d]
    private static var key: SymmetricKey { SymmetricKey(data: zip(a, b).map { $0 ^ $1 }) }

    static func sign(gameID: String, payload: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data("gr1|\(gameID)|\(payload)".utf8), using: key)
        return Data(mac).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func verify(gameID: String, payload: String, tag: String) -> Bool {
        let expected = sign(gameID: gameID, payload: payload)
        // Constant-time compare.
        guard expected.utf8.count == tag.utf8.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(expected.utf8, tag.utf8) { diff |= x ^ y }
        return diff == 0
    }
}

/// Looks for signs that code has been injected into our process (jailbreak tweak loaders such as
/// the one GameSeagull uses: Substrate/Substitute/libhooker/ElleKit/TweakInject, or Frida).
/// The result is sent with each turn; the friend's phone shows an "unverified device" badge.
/// This is a deterrent, not a guarantee — a determined attacker can hide from any client check.
public enum DeviceIntegrity {
    public static let injectedLibraries = 1
    public static let debuggerAttached = 2

    public static let flags: Int = {
        var f = 0
        if scanImages() { f |= injectedLibraries }
        #if !DEBUG
        if debuggerPresent() { f |= debuggerAttached }
        #endif
        return f
    }()

    public static var looksModified: Bool { flags != 0 }

    private static let suspicious = ["substrate", "substitute", "libhooker", "ellekit", "tweakinject", "frida",
                                     "cycript", "sslkillswitch", "libblackjack", "pspawn", "choicy",
                                     "gameseagull", "/var/jb/", "cephei", "rocketbootstrap"]

    private static func scanImages() -> Bool {
        let count = _dyld_image_count()
        for i in 0..<count {
            guard let c = _dyld_get_image_name(i) else { continue }
            let name = String(cString: c).lowercased()
            if suspicious.contains(where: { name.contains($0) }) { return true }
        }
        if let env = getenv("DYLD_INSERT_LIBRARIES"), strlen(env) > 0 { return true }
        return false
    }

    private static func debuggerPresent() -> Bool {
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var size = MemoryLayout<kinfo_proc>.stride
        let r = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        return r == 0 && (info.kp_proc.p_flag & P_TRACED) != 0
    }
}

/// Commit–reveal helper for games with HIDDEN information (e.g. a ship-placement game).
///
/// GameSeagull's "see enemy ships" works because the other player's secret is on your phone. With a
/// commitment, only the hash travels until the end of the match: each player keeps their secret
/// locally (MatchStore.secret), answers the opponent's questions on their own turn, and reveals the
/// secret + salt at the end so the other phone can verify nobody lied.
public struct Commitment: Codable, Equatable {
    public let hash: String

    public static func make(secret: Data) -> (commitment: Commitment, salt: Data) {
        var salt = Data(count: 16)
        var rng = SystemRandomNumberGenerator()
        for i in 0..<16 { salt[i] = UInt8.random(in: 0...255, using: &rng) }
        return (Commitment(hash: digest(secret, salt)), salt)
    }

    public func verify(secret: Data, salt: Data) -> Bool { Commitment.digest(secret, salt) == hash }

    private static func digest(_ secret: Data, _ salt: Data) -> String {
        SHA256.hash(data: salt + secret).map { String(format: "%02x", $0) }.joined()
    }

    public init(hash: String) { self.hash = hash }
}
