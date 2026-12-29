import SwiftUI
import UserNotifications

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension View {
    func chatError(_ error: Binding<String>) -> some View {
        alert("Independent Chat", isPresented: Binding(get: { !error.wrappedValue.isEmpty },
               set: { if !$0 { error.wrappedValue = "" } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error.wrappedValue) }
    }
}

struct ChatAvatar: View {
    let name: String
    let size: CGFloat
    private var initials: String {
        let words = name.split(whereSeparator: { $0.isWhitespace || $0 == "_" || $0 == "@" })
        return words.prefix(2).map { String($0.prefix(1)).uppercased() }.joined()
    }
    var body: some View {
        let index = name.utf8.reduce(0) { ($0 * 33 + Int($1)) % avatarPlaceholderGradientColors.count }
        let palette = avatarPlaceholderGradientColors[index].map { Color(uiColor: $0) }
        Circle().fill(LinearGradient(colors: palette, startPoint: .bottom, endPoint: .top))
            .frame(width: size, height: size)
            .overlay(Text(initials).font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                .foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.6))
            .accessibilityHidden(true)
    }
}

struct AccountView: View {
    @EnvironmentObject var session: ChatSession
    @State private var register = false
    @State private var username = ""
    @State private var pass = ""
    @State private var invite = ""
    @State private var error = ""
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 12) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 50))
                        .foregroundStyle(.white)
                        .frame(width: 94, height: 94)
                        .background(LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading,
                                                    endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 28))
                    Text("Independent Chat").font(.largeTitle.bold())
                    Text(register ? "Create an account with your invitation." : "Sign in on the device that holds your keys.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                Picker("Account", selection: $register) {
                    Text("Sign in").tag(false)
                    Text("Create account").tag(true)
                }.pickerStyle(.segmented).onChange(of: register) { _ in error = "" }
                VStack(spacing: 14) {
                    TextField("Username", text: $username).textContentType(.username)
                        .accessibilityIdentifier("username")
                    Divider()
                    SecureField("Passphrase · 15 or more characters", text: $pass)
                        .textContentType(register ? .newPassword : .password).accessibilityIdentifier("passphrase")
                    if register {
                        Divider()
                        TextField("Account invitation", text: $invite).accessibilityIdentifier("accountInvite")
                    }
                }
                .padding(18).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { submit() }
                if !error.isEmpty || !session.warning.isEmpty {
                    Text(error.isEmpty ? session.warning : error).font(.subheadline).foregroundColor(.red)
                }
                Button(action: submit) {
                    Group {
                        if busy || !session.ready { ProgressView().tint(.white) }
                        else { Text(register ? "Create account" : "Sign in").font(.headline) }
                    }.frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.borderedProminent).disabled(!session.ready || busy)
                .accessibilityIdentifier("submit")
                Label("End-to-end encrypted", systemImage: "lock.fill")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .disabled(busy).frame(maxWidth: 430).padding(.horizontal, 24).padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }

    private func submit() {
        guard !busy, session.ready else { return }
        let args: Fields = ["username": username.trimmed, "passphrase": pass, "invite": invite.trimmed]
        let op = register ? "register" : "login"
        pass = ""; error = ""; busy = true
        Task {
            defer { busy = false }
            do { try await session.authenticate(op, args) }
            catch { self.error = error.localizedDescription }
        }
    }
}

enum Sheet: String, Identifiable {
    case account, group, channel, join
    var id: String { rawValue }
    var title: String {
        switch self {
        case .account: return "Account"
        case .group: return "New group"
        case .channel: return "New channel"
        case .join: return "Join with a code"
        }
    }
}

struct NewRoom: View {
    @EnvironmentObject var session: ChatSession
    @Environment(\.dismiss) private var dismiss
    let mode: Sheet
    let open: (Int) -> Void
    @State private var value = ""
    @State private var error = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                TextField(mode == .join ? "Invitation code" : "Name", text: $value)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if mode == .channel { Text("Only the channel owner can publish.").font(.footnote) }
                if !error.isEmpty { Text(error).foregroundColor(.red) }
                Button(mode == .join ? "Join" : "Create") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            let reply: Fields
                            if mode == .join { reply = try await session.call("join", ["code": value.trimmed]) }
                            else { reply = try await session.call("create", ["kind": mode.rawValue, "title": value.trimmed]) }
                            guard let id = reply["id"] as? Int else { throw ChatFailure("Invalid conversation.") }
                            await session.refresh(force: true)
                            open(id)
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(value.trimmed.isEmpty || busy)
                if busy { ProgressView() }
            }.navigationTitle(mode.title)
                .toolbar { Button("Cancel") { dismiss() } }
        }
    }
}

struct KeyRow: View {
    let member: Member
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("@\(member.username)").font(.headline)
            Text(member.fingerprint).font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct Settings: View {
    @EnvironmentObject var session: ChatSession
    @Environment(\.dismiss) private var dismiss
    let user: Member
    @State private var error = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("My identity fingerprint") { KeyRow(member: user) }
                Section {
                    Toggle("Local alerts", isOn: Binding(get: { session.alerts }, set: setAlerts))
                } footer: { Text("Alerts work while this app is open and connected.") }
                Section {
                    Button("Sign out", role: .destructive) { Task { await session.logout() } }
                        .disabled(session.signingOut)
                }
                Section("About") {
                    Text("Independent Chat 0.5.1 (8)")
                    Text("Independent client with code adapted from Telegram-iOS under GNU GPL v2 or later.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("Settings").chatError($error)
        }
    }
    private func setAlerts(_ enabled: Bool) {
        guard enabled else { session.alerts = false; return }
        Task {
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                guard session.user?.username == user.username else { return }
                session.alerts = granted
                if !granted { error = "Allow notifications in Settings to turn on alerts." }
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct RoomInfo: View {
    @EnvironmentObject var session: ChatSession
    @Environment(\.dismiss) private var dismiss
    let initial: Room
    let leave: () -> Void
    @State private var roster: [Member] = []
    @State private var error = ""
    @State private var invite = ""
    @State private var copied = false
    @State private var pending = ""
    @State private var busy = false
    private var room: Room { session.rooms.first { $0.id == initial.id } ?? initial }
    private var owner: Bool { room.owner == session.user?.username }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        ChatAvatar(name: room.title, size: 52)
                        VStack(alignment: .leading) {
                            Text(room.title).font(.headline)
                            Text(room.detail).foregroundStyle(.secondary)
                        }
                    }
                    if !room.direct {
                        Button(room.muted ? "Unmute" : "Mute") { perform("mute", ["muted": !room.muted]) }
                        if owner {
                            Button("Create invitation") { perform("invite") }
                            if !invite.isEmpty {
                                Text(invite).font(.system(.footnote, design: .monospaced))
                                Button(copied ? "Copied for 2 minutes" : "Copy code") {
                                    UIPasteboard.general.setItems([["public.utf8-plain-text": invite]],
                                        options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120)])
                                    copied = true
                                }
                            }
                        } else {
                            Button("Leave \(room.kind)", role: .destructive) { pending = "leave" }
                        }
                    }
                }
                Section {
                    ForEach(roster) { member in
                        VStack(alignment: .leading, spacing: 6) {
                            KeyRow(member: member)
                            if !room.direct {
                                Text(member.username == room.owner ? "Owner" : room.channel ? "Subscriber" : "Member")
                                    .font(.caption.bold()).foregroundColor(.accentColor)
                                if owner && member.username != room.owner {
                                    Button("Remove", role: .destructive) { pending = "@" + member.username }
                                }
                            }
                        }
                    }
                } header: { Text("Members and fingerprints") }
                  footer: { Text("Compare these fingerprints with your contacts through a trusted channel.") }
                if busy { ProgressView() }
            }
            .disabled(busy)
            .navigationTitle("Conversation info").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task { await load() }
            .chatError($error)
            .confirmationDialog(pending == "leave" ? "Leave this conversation?" : "Remove \(pending)?",
                isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = "" } }),
                titleVisibility: .visible, presenting: pending) { action in
                    Button(action == "leave" ? "Leave" : "Remove", role: .destructive) {
                        if action == "leave" { perform("leave") }
                        else { perform("remove", ["username": String(action.dropFirst())]) }
                    }
                }
        }
    }

    private func load() async {
        do {
            let value = try await session.call("members", ["id":room.id])
            roster = try session.decode(Roster.self, value).members
        } catch { self.error = error.localizedDescription }
    }

    private func perform(_ op: String, _ args: Fields = [:]) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                var fields = args
                fields["id"] = room.id
                let result = try await session.call(op, fields)
                if op == "invite" {
                    invite = result["code"] as? String ?? ""
                    copied = false
                    return
                }
                if op == "leave" { dismiss(); leave() }
                await session.refresh(force: true)
                if op == "remove" { await load() }
            } catch { self.error = error.localizedDescription }
        }
    }
}
