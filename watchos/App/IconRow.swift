import SwiftUI

extension Color {
    /// The lime of RefApp's icons and highlights.
    static let refAccent = Color(red: 0.79, green: 0.96, blue: 0.21)
}

/// A menu choice as a rounded box: the label on the left, a small filled icon on the right.
/// Big enough to hit while running.
struct IconRowLabel: View {
    let title: String
    var subtitle: String? = nil
    let icon: String
    var tint: Color = .refAccent
    var titleColor: Color = .white

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(titleColor)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 30, height: 30)
                .background(Circle().fill(tint))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.12)))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct IconRow: View {
    let title: String
    var subtitle: String? = nil
    let icon: String
    var tint: Color = .refAccent
    var titleColor: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            IconRowLabel(title: title, subtitle: subtitle, icon: icon, tint: tint, titleColor: titleColor)
        }
        .buttonStyle(.plain)
    }
}
