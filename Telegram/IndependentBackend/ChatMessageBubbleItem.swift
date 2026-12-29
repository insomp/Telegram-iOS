import SwiftUI

struct ChatMessageBubbleItem: View {
    let post: Post
    let outgoing: Bool
    let room: Room
    let neighbors: MessageBubbleImageNeighbors
    let header: Bool
    let bookmark: () -> Void
    let viewPhoto: () -> Void
    @Environment(\.colorScheme) private var appearance

    private var background: some View {
        let bitmap = messageBubbleImage(incoming: !outgoing, neighbors: neighbors)
        let c = bitmap.capInsets
        let fill = outgoing ? (appearance == .dark ? Color(red: 0.11, green: 0.34, blue: 0.46)
                            : Color(red: 0.84, green: 0.98, blue: 0.78)) : Color(uiColor: .secondarySystemGroupedBackground)
        return Image(uiImage: bitmap).renderingMode(.template)
            .resizable(capInsets: EdgeInsets(top: c.top, leading: c.left, bottom: c.bottom, trailing: c.right))
            .foregroundColor(fill).shadow(color: .black.opacity(0.07), radius: 1, y: 1)
    }

    var body: some View {
        HStack {
            if outgoing { Spacer(minLength: 44) }
            VStack(alignment: .leading, spacing: 4) {
                if !outgoing && header && !room.direct {
                    Text("@\(post.sender)").font(.subheadline.weight(.semibold)).foregroundColor(.accentColor)
                }
                if post.image {
                    Button(action: viewPhoto) {
                        Label("View photo", systemImage: "photo.fill")
                            .padding(12).background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                if !post.text.isEmpty {
                    Text(verbatim: post.text)
                        .font(emojiOnlyCount(post.text) == nil ? .body : .system(size: 42))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    Text(post.timestamp, style: .time).font(.caption2).foregroundStyle(.secondary)
                    if !room.direct {
                        Button(action: bookmark) {
                            Image(systemName: post.saved ? "bookmark.fill" : "bookmark").font(.caption)
                                .frame(minWidth: 30, minHeight: 26)
                        }.accessibilityLabel(post.saved ? "Remove bookmark" : "Bookmark")
                    }
                }
            }
            .padding(.leading, outgoing ? 14 : 20).padding(.trailing, outgoing ? 20 : 14)
            .padding(.vertical, 9).background(background)
            .padding(.top, header ? 4 : 0)
            if !outgoing { Spacer(minLength: 44) }
        }
    }
}
