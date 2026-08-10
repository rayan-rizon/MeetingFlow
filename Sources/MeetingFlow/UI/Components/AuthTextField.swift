import SwiftUI

/// Single-line auth input.
///
/// Deliberately flat: one fill, one hairline, no drop shadow. The previous
/// version stacked `.thinMaterial` + a solid fill + a diagonal gradient and
/// then added a shadow, which muddied the glass and made every field read as a
/// raised slab. Focus is communicated by the border and the icon tint alone.
struct AuthTextField: View {
    let placeholder: String
    @Binding var text: String
    let icon: String
    var isSecure: Bool = false
    /// Lets the caller opt into the platform's password-manager autofill.
    var contentType: NSTextContentType? = nil

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isFocused: Bool
    @State private var revealSecure = false

    private var showsPlainText: Bool { !isSecure || revealSecure }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(iconColor)
                .frame(width: 16)

            Group {
                if showsPlainText {
                    TextField(
                        "",
                        text: $text,
                        prompt: Text(placeholder).foregroundStyle(placeholderColor)
                    )
                } else {
                    SecureField(
                        "",
                        text: $text,
                        prompt: Text(placeholder).foregroundStyle(placeholderColor)
                    )
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .foregroundStyle(textColor)
            .tint(.brandOrange)
            .focused($isFocused)
            .textContentType(contentType)

            // Reveal toggle lives inside the field so the row height never changes.
            if isSecure {
                Button {
                    revealSecure.toggle()
                } label: {
                    Image(systemName: revealSecure ? "eye.slash" : "eye")
                        .font(.system(size: 12))
                        .foregroundStyle(placeholderColor)
                }
                .buttonStyle(.plain)
                .help(revealSecure ? "Hide password" : "Show password")
                .accessibilityLabel(revealSecure ? "Hide password" : "Show password")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(fieldFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }

    private var textColor: Color {
        colorScheme == .light ? Color.black.opacity(0.90) : Color.white.opacity(0.94)
    }

    /// Dimmer than before — at 0.58 the placeholder read as already-filled text.
    private var placeholderColor: Color {
        colorScheme == .light ? Color.black.opacity(0.38) : Color.white.opacity(0.32)
    }

    private var iconColor: Color {
        if isFocused { return .brandOrange }
        return colorScheme == .light ? Color.black.opacity(0.40) : Color.white.opacity(0.34)
    }

    private var fieldFill: Color {
        colorScheme == .light ? Color.black.opacity(0.03) : Color.white.opacity(0.04)
    }

    private var borderColor: Color {
        if isFocused { return Color.brandOrange.opacity(0.65) }
        return colorScheme == .light ? Color.black.opacity(0.10) : Color.white.opacity(0.10)
    }
}

#Preview {
    ZStack {
        Color(red: 0.027, green: 0.027, blue: 0.039).ignoresSafeArea()
        VStack(spacing: 10) {
            AuthTextField(placeholder: "Email address", text: .constant(""), icon: "envelope")
            AuthTextField(placeholder: "Password", text: .constant(""), icon: "lock", isSecure: true)
        }
        .padding()
        .frame(width: 360)
    }
}
