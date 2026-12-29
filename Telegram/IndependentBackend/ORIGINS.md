# Source origins

This branch starts at [TelegramMessenger/Telegram-iOS commit 4334a025cfdfcbf10ed5d98d5f07914797e7c19f](https://github.com/TelegramMessenger/Telegram-iOS/tree/4334a025cfdfcbf10ed5d98d5f07914797e7c19f). See Telegram's [iOS source and GPL notice](https://telegram.org/apps#source-code), the [GNU GPL version 2 text](COPYING), and the [upstream README](../../README.md). Telegram publishes its iOS code under GPL v2 or later. Share the corresponding source and licence notices with any binary distribution. Independent Chat is an unofficial fork.

## Code shared with the upstream iPhone application

- Telegram/Telegram-iOS/main.m calls UIApplicationMain. The independent flag uses UIKit's application class. AppDelegate shares application-scene selection. TelegramUI's original SceneDelegate forwards the window and lifecycle events. AppDelegate supplies a private service and covers the screen while inactive.
- TelegramRootController shares openChats, openChatsController and openRootCompose. Independent mode uses UINavigationController and UITabBarController, limiting the available destinations to Chats and Settings. It omits account-dependent stories, contacts and calls.
- ChatListControllerImpl consumes room snapshots through a native UITableView. The independent ChatListItem and ChatListBadgeNode variants share the original iPhone avatar, typography, badge measurements and wide-digit handling. Text, optional preview, timestamp and unread count come from the independent service and local decryption.
- ChatControllerImpl uses ChatNavigationButton and the original secondary navigation dispatch. The independent ChatControllerNode uses SwiftUI for message scrolling, search, the recipient sheet and photo controls. ChatMessageBubbleImages shares the actual corner policy and Core Graphics body and tail paths. The independent image uses a tintable mask without wallpaper effects.
- ChatTextInputPanelNode uses a native multiline UITextView with shared upstream sizing, line limits, insets, placeholder and action-control geometry. HighlightTrackingButton supplies the send button. The AvatarPlaceholderColors palette and gallery zoom scale calculations are shared. The photo viewer uses UIScrollView in place of the full account-bound gallery.
- ChatNavigationButton.swift, HighlightTrackingButton.swift, ChatTextInputPlaceholderLayout.swift and ChatTextInputActionControlsWidth.swift compile unchanged. EmojiText.swift comes from the same repository's WatchApp. DaySeparatorView adapts its date label for iOS 16.

## Independent implementation

The target includes the independent service's DCE2 mobile protocol under web. The non-interactive local WKWebView runs only the protocol scripts. Native views own sign-in, navigation, conversations, information sheets, search and media. All service requests pass through the pinned TLS transport. Vault uses a device-only Keychain item and protected files. Tests are outside the target. The runtime includes [libsodium](web/SODIUM-LICENSE.txt) and [libsodium wrappers](web/WRAPPERS-LICENSE.txt) under their ISC notices. Verify the vendored bundle using tests/verify_sodium.py.

The scheme selects independent account and presentation paths at compile time. It never builds TelegramCore, Postbox, TDLib or the MTProto session code. It is a native fork with a reduced service scope, without feature parity with the full official iPhone client.
