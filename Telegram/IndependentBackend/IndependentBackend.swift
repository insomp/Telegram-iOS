import SwiftUI
import UserNotifications
import WebKit

typealias Fields = [String: Any]

struct ChatFailure: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

struct Member: Decodable, Identifiable {
    let username, fingerprint: String
    var id: String { username }
}

struct Room: Decodable, Identifiable, Equatable {
    let id, count, unread, last: Int
    let title, kind, owner, sender: String
    let canPost, muted: Bool
    var direct: Bool { id == 0 }
    var channel: Bool { kind == "channel" }
    var symbol: String { direct ? "lock.fill" : channel ? "megaphone.fill" : "person.2.fill" }
    var detail: String { direct ? "Direct message" : "\(count) " + (count == 1 ? "member" : "members") }
    let preview: String?
    let date: TimeInterval?
    var previewLine: String {
        if let preview = preview, !preview.isEmpty {
            if kind == "group", !sender.isEmpty { return "@\(sender): " + preview }
            return preview
        }
        if direct { return last == 0 ? "Start a private conversation" : "Encrypted messages" }
        return kind.capitalized + " · " + detail + (last > 0 ? " · @\(sender)" : "")
    }
}

struct Post: Decodable, Identifiable {
    let id: Int
    let date: TimeInterval
    let sender, text: String
    let image: Bool
    var saved: Bool
    var timestamp: Date { Date(timeIntervalSince1970: date) }
}

struct Page: Decodable { let posts: [Post]; let more: Bool }
struct Roster: Decodable { let members: [Member]; let approval: String }
private struct Snapshot: Decodable {
    struct Notice: Decodable { let id: Int }
    let paired: Bool
    let rooms: [Room]
    let alerts: [Notice]
    let warning: String?
}

@MainActor final class ChatSession: ObservableObject {
    weak var bridge: IndependentBackend?
    @Published var ready = false
    @Published var user: Member?
    @Published var paired = false
    @Published var rooms: [Room] = []
    @Published var active: Int?
    @Published var alerts = false
    @Published var warning = ""
    @Published var signingOut = false
    private var refreshInProgress = false
    private var epoch = UUID()

    func call(_ op: String, _ args: Fields = [:]) async throws -> Fields {
        guard let bridge = bridge, ready else { throw ChatFailure("Restart Independent Chat to reconnect.") }
        let session = epoch
        let response = try await bridge.command(op, args)
        guard epoch == session else { throw ChatFailure("This session has ended.") }
        return response
    }

    func decode<T: Decodable>(_ type: T.Type, _ value: Fields) throws -> T {
        let data = try JSONSerialization.data(withJSONObject: value)
        return try JSONDecoder().decode(type, from: data)
    }

    func authenticate(_ op: String, _ args: Fields) async throws {
        let response = try await call(op, args)
        warning = ""
        user = try decode(Member.self, response)
        await refresh()
    }

    func reset() {
        epoch = UUID()
        active = nil
        rooms = []
        user = nil
        paired = false
        alerts = false
        warning = ""
        signingOut = false
    }

    func logout() async {
        guard !signingOut else { return }
        signingOut = true
        do {
            let response = try await call("logout")
            reset()
            warning = response["warning"] as? String ?? ""
        } catch {
            bridge?.restart()
        }
    }

    func refresh(force: Bool = false) async {
        guard user != nil, !signingOut, force || !refreshInProgress else { return }
        refreshInProgress = true
        defer { refreshInProgress = false }
        let session = epoch
        do {
            let value = try await call("list")
            let snapshot = try decode(Snapshot.self, value)
            paired = snapshot.paired
            if snapshot.rooms != rooms { rooms = snapshot.rooms }
            warning = snapshot.warning ?? ""
            if alerts, snapshot.alerts.contains(where: { $0.id != active }) {
                let text = UNMutableNotificationContent()
                text.title = "Independent Chat"
                text.body = "You have a new encrypted message."
                text.sound = .default
                let request = UNNotificationRequest(identifier: UUID().uuidString, content: text, trigger: nil)
                try? await UNUserNotificationCenter.current().add(request)
            }
        } catch {
            if session == epoch { warning = error.localizedDescription }
        }
    }
}

// A one-point, non-interactive local process hosts only the bundled DCE2 protocol.
// The sign-in, message list, conversations, media viewer and composer are native.
@MainActor final class IndependentBackend: NSObject, WKNavigationDelegate {
    let session = ChatSession()
    private weak var host: UIView?
    private var transport = PinnedTransport()
    private var browser: WKWebView?
    private var waiters: [String: CheckedContinuation<Fields, Error>] = [:]
    private let entry = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "web")
    private struct Deployment: Decodable {
        let host: String
        let port: Int
        let certificate: String
    }
    private let configFile = Bundle.main.url(forResource: "deployment", withExtension: "json", subdirectory: "web")
    private lazy var deployment: Deployment? = {
        guard let file = configFile, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Deployment.self, from: data)
    }()

    func attach(to host: UIView) {
        self.host = host
        session.bridge = self
        start()
    }

    private func start() {
        guard let entry = entry, deployment != nil else {
            session.warning = "The app needs its bundled public server settings."
            return
        }
        let rules = """
        [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
        """
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "ChatLocalV1", encodedContentRuleList: rules
        ) { [weak self] list, _ in
            guard let self = self else { return }
            guard let list = list else {
                self.session.warning = "Could not enforce local-only loading."
                return
            }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.preferences.javaScriptCanOpenWindowsAutomatically = false
            config.userContentController.add(list)
            config.userContentController.add(WeakHandler(owner: self), name: "native")
            let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
            web.navigationDelegate = self
            web.isUserInteractionEnabled = false
            web.accessibilityElementsHidden = true
            self.browser = web
            self.host?.insertSubview(web, at: 0)
            web.loadFileURL(entry, allowingReadAccessTo: entry.deletingLastPathComponent())
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self, weak web] in
                guard let self = self, self.browser === web, !self.session.ready else { return }
                self.session.warning = "Could not start the secure messaging engine. Reopen Independent Chat."
            }
        }
    }

    func restart() {
        browser?.navigationDelegate = nil
        browser?.removeFromSuperview()
        browser = nil
        transport.cancel()
        transport = PinnedTransport()
        session.ready = false
        session.reset()
        let pending = waiters
        waiters.removeAll()
        for waiter in pending.values { waiter.resume(throwing: ChatFailure("Sign in again.")) }
        start()
    }

    private func isEntry(_ url: URL?) -> Bool {
        guard let url = url, let entry = entry, url.isFileURL else { return false }
        return url.standardizedFileURL.path == entry.standardizedFileURL.path
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigation: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let allowed = !session.ready && navigation.targetFrame?.isMainFrame == true && isEntry(navigation.request.url)
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === browser { restart() }
    }

    func command(_ op: String, _ args: Fields) async throws -> Fields {
        guard let web = browser, isEntry(web.url), session.ready else {
            throw ChatFailure("Secure messaging is still starting.")
        }
        let id = "ui" + UUID().uuidString
        let json = String(decoding: try JSONSerialization.data(withJSONObject: args), as: UTF8.self)
        return try await withCheckedThrowingContinuation { continuation in
            waiters[id] = continuation
            web.callAsyncJavaScript("window.pairCall(id, op, JSON.parse(json))",
                arguments: ["id":id, "op":op, "json":json], in: nil, in: .page) { [weak self] result in
                if case .failure = result {
                    self?.waiters.removeValue(forKey: id)?.resume(throwing: ChatFailure("Could not run that action."))
                }
            }
        }
    }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard message.name == "native", message.frameInfo.isMainFrame,
              let web = browser, message.webView === web,
              isEntry(message.frameInfo.request.url), isEntry(web.url),
              let args = message.body as? Fields,
              let id = args["id"] as? String, id.utf8.count <= 128,
              let action = args["action"] as? String else { return }
        if action == "ready" {
            session.ready = true
            session.warning = ""
            return
        }
        if action == "result" {
            guard let waiter = waiters.removeValue(forKey: id) else { return }
            if args["ok"] as? Bool == true, let result = args["value"] as? Fields {
                waiter.resume(returning: result)
            } else {
                let error = ChatFailure(args["error"] as? String ?? "Request failed.")
                if args["sessionExpired"] as? Bool == true, session.user != nil {
                    session.reset()
                    session.warning = "Your session has expired. Sign in again on this device."
                }
                waiter.resume(throwing: error)
            }
            return
        }
        let reply: (Bool, Any) -> Void = { [weak self, weak web] ok, value in
            DispatchQueue.main.async {
                guard let self = self, let web = web, web === self.browser, self.isEntry(web.url) else { return }
                web.callAsyncJavaScript("window.nativeReply(id, ok, value)",
                    arguments: ["id": id, "ok": ok, "value": value], in: nil, in: .page, completionHandler: nil)
            }
        }
        switch action {
        case "request":
            guard let host = args["host"] as? String, let port = args["port"] as? Int,
                  let pem = args["certificate"] as? String, let request = args["request"] as? Fields,
                  let target = deployment, target.host == host, target.port == port,
                  target.certificate.trimmingCharacters(in: .whitespacesAndNewlines) ==
                    pem.trimmingCharacters(in: .whitespacesAndNewlines) else {
                reply(false, "configuration")
                return
            }
            transport.send(host: host, port: port, pem: pem, request: request, completion: reply)
        case "load", "save":
            guard let key = args["key"] as? String else { reply(false, "storage"); return }
            if key == "pair.connection" {
                guard action == "load", let file = configFile, let data = try? Data(contentsOf: file),
                      let settings = String(data: data, encoding: .utf8) else {
                    reply(false, "configuration")
                    return
                }
                reply(true, settings)
            } else {
                Vault.perform(action: action, key: key, value: args["value"], completion: reply)
            }
        default: reply(false, "unsupported")
        }
    }

    deinit { transport.cancel() }
}

private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var owner: IndependentBackend?
    init(owner: IndependentBackend) { self.owner = owner }
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        owner?.receive(message)
    }
}
