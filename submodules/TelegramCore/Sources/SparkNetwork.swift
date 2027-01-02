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
    
    /// What Telegram's servers have and the one of this network does not: boosts, messages to channels, links to
    /// folders, pictures in polls, help with texts from an AI and more. The screens do not offer them.
    public static var hasExtras: Bool {
        return false
    }
    
    /// What makes people, groups and chats look and sound different: colors, backgrounds of single chats, tags of
    /// members, own notification sounds, birthdays, music and channels on profiles; also checklists, the filter for
    /// spam, statistics, and notifications of stories and reactions. What Telegram sells of it is for everybody here.
    public static var hasPersonal: Bool {
        return true
    }
    
    /// Emoji that are pictures of their own: in messages, as a reaction, next to a name, or as a pattern behind it. They
    /// are for everybody here, see `canUseEmoji`.
    public static var hasCustomEmoji: Bool {
        return true
    }
    
    /// What Telegram has for stories only with Premium and this server for everybody: how long they are shown, links
    /// on them and formatted captions.
    public static var hasStoriesForAll: Bool {
        return true
    }
    
    /// Klipy, where the server finds GIFs, asks for these words in the search field.
    public static let gifSearchPlaceholder = "Search KLIPY"
    
    // Channels and groups have names of their own, which are not Spark Names. The server puts one of these in front of
    // them, so that they are never taken for the person of the same name, and links become https://domain/channel/name
    // and https://domain/group/name.
    private static let channelPrefix = "channel/"
    private static let groupPrefix = "group/"
    
    // Contacts that are passed on have the Spark Name, with its @, where Telegram has the phone number.
    
    /// What stands for a person in a contact that is passed on, or nil when they have no name.
    public static func contactName(of user: TelegramUser) -> String? {
        guard let name = user.usernames.first(where: { $0.isActive })?.username ?? user.username, !name.isEmpty else {
            return nil
        }
        return "@" + name
    }
    
    public static func isContactName(_ phoneNumber: String) -> Bool {
        return phoneNumber.hasPrefix("@")
    }
    
    /// What comes before the name of a channel, or group, where it is typed.
    public static func channelLinkPrefix(isGroup: Bool) -> String {
        return "\(domain)/\(isGroup ? groupPrefix : channelPrefix)"
    }
    
    private static func prefix(of addressName: String) -> String? {
        let name = addressName.lowercased()
        return [channelPrefix, groupPrefix].first(where: { name.hasPrefix($0) })
    }
    
    /// Whether an address name is that of a channel or a group.
    public static func isChannelName(_ addressName: String) -> Bool {
        return prefix(of: addressName) != nil
    }
    
    /// The name of a channel or group as people type it.
    public static func shortChannelName(_ addressName: String) -> String {
        return String(addressName.dropFirst(prefix(of: addressName)?.count ?? 0))
    }
    
    /// The address name of the channel, or group, that has this name.
    public static func fullChannelName(_ name: String, isGroup: Bool) -> String {
        return isChannelName(name) ? name : (isGroup ? groupPrefix : channelPrefix) + name
    }
    
    /// How an address name is shown: with an @ if it is a person's.
    public static func shownName(_ addressName: String) -> String {
        return isChannelName(addressName) ? addressName : "@" + addressName
    }
    
    /// Puts the two parts of a link's path that name a channel or group together.
    public static func joinChannelName(_ pathComponents: [String]) -> [String] {
        guard pathComponents.count >= 2, let prefix = prefix(of: pathComponents[0] + "/") else {
            return pathComponents
        }
        return [prefix + pathComponents[1]] + pathComponents.dropFirst(2)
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

public extension TelegramUser {
    /// Whether this account can send custom emoji, use them as a reaction and put them next to its name.
    var canUseEmoji: Bool {
        return SparkNetwork.hasCustomEmoji || self.isPremium
    }
}

public extension EnginePeer {
    var canUseEmoji: Bool {
        return SparkNetwork.hasCustomEmoji || self.isPremium
    }
}
