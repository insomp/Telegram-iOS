import SwiftUI

struct DaySeparatorView: View {
    let label: String

    var body: some View {
        HStack {
            Spacer()
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.white.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.32), in: Capsule())
            Spacer()
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("day.\(label)")
    }
}
