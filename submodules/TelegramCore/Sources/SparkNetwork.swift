import Foundation
import MtProtoKit

/// The network this app belongs to: one server, where people are known by the Firo Spark Name they own.
///
/// The values come from `MTSparkNetwork`, which tools/spark/configure_network.py writes.
public enum SparkNetwork {
    public static var appName: String {
        return MTSparkNetwork.appName
    }
    
    /// The host of links to people: https://domain/name.
    public static var domain: String {
        return MTSparkNetwork.domain
    }
    
    public static var webUrl: String {
        return MTSparkNetwork.webUrl
    }
    
    public static var datacenterId: Int {
        return MTSparkNetwork.datacenterId
    }
    
    /// Whether a link with this host leads to people and chats of this network, as t.me does for Telegram's.
    public static func isLinkHost(_ host: String?) -> Bool {
        guard let host else {
            return false
        }
        return host.lowercased() == domain.lowercased()
    }
    
    public static func isNameCharacter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a" ... "z", "A" ... "Z", "0" ... "9", "-", ".":
            return true
        default:
            return false
        }
    }
    
    /// The name in what somebody typed, without the @, or nil when it cannot be a Spark Name:
    /// 1 to 20 letters, digits, hyphens and dots.
    public static func parseName(_ text: String) -> String? {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("@") {
            name.removeFirst()
        }
        guard (1 ... 20).contains(name.unicodeScalars.count), name.unicodeScalars.allSatisfy(isNameCharacter) else {
            return nil
        }
        return name
    }
    
    /// The code in the address that the server sends with a sign-in: https://chat.example.org/sign?c=ABCDE-FGHJK.
    public static func parseCode(_ url: String) -> String? {
        guard let items = URLComponents(string: url)?.queryItems, let code = items.first(where: { $0.name == "c" })?.value, !code.isEmpty else {
            return nil
        }
        return code
    }
    
    /// The message that a person signs. The server puts the same one together, to the letter.
    public static func signMessage(name: String, code: String) -> String {
        return "\(appName) sign-in: server=\(domain) name=@\(name) code=\(code)"
    }
    
    /// A signature as it was pasted, without the spaces and line breaks of the paste, or nil when it is not one.
    public static func parseSignature(_ text: String) -> String? {
        let hex = text.filter { !$0.isWhitespace }.lowercased()
        guard hex.utf8.count == 260, hex.utf8.allSatisfy({ (48 ... 57).contains($0) || (97 ... 102).contains($0) }) else {
            return nil
        }
        return hex
    }
}
