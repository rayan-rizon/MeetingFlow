import SwiftUI

struct AuthTextField: View {
    let placeholder: String
    @Binding var text: String
    let icon: String
    var isSecure: Bool = false
    
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isFocused: Bool
    
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 24)
            
            if isSecure {
                SecureField("", text: $text, prompt: Text(placeholder).foregroundStyle(placeholderColor))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(textColor)
                    .tint(.brandOrange)
                    .focused($isFocused)
            } else {
                TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(placeholderColor))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(textColor)
                    .tint(.brandOrange)
                    .focused($isFocused)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.thinMaterial)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(fieldFill)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .light ? 0.58 : 0.10),
                                Color.primary.opacity(colorScheme == .light ? 0.02 : 0.05)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isFocused 
                    ? Color.brandOrange.opacity(colorScheme == .light ? 0.9 : 0.7)
                    : Color.primary.opacity(colorScheme == .light ? 0.10 : 0.08),
                    lineWidth: 1
                )
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .light ? 0.05 : 0.10),
            radius: 8,
            x: 0,
            y: 4
        )
        .animation(.easeInOut(duration: 0.2), value: isFocused)
    }

    private var textColor: Color {
        colorScheme == .light ? Color.black.opacity(0.90) : Color.white.opacity(0.95)
    }

    private var placeholderColor: Color {
        colorScheme == .light ? Color.black.opacity(0.62) : Color.white.opacity(0.58)
    }

    private var iconColor: Color {
        if isFocused { return .brandOrange }
        return colorScheme == .light ? Color.black.opacity(0.62) : Color.white.opacity(0.56)
    }

    private var fieldFill: Color {
        colorScheme == .light ? Color.white.opacity(0.88) : Color.black.opacity(0.40)
    }
}

#Preview {
    ZStack {
        Color(red: 0.05, green: 0.05, blue: 0.08).ignoresSafeArea()
        VStack(spacing: 16) {
            AuthTextField(placeholder: "Email Address", text: .constant(""), icon: "envelope.fill")
            AuthTextField(placeholder: "Password", text: .constant(""), icon: "lock.fill", isSecure: true)
        }
        .padding()
        .frame(width: 350)
    }
}
