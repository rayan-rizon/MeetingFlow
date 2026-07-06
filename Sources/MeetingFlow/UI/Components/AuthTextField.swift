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
                    .fill(colorScheme == .light ? Color.white.opacity(0.78) : Color.black.opacity(0.28))
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.thinMaterial)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .light ? 0.52 : 0.08),
                                Color.clear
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
        .animation(.easeInOut(duration: 0.2), value: isFocused)
    }

    private var textColor: Color {
        colorScheme == .light ? Color.black.opacity(0.88) : Color.white.opacity(0.94)
    }

    private var placeholderColor: Color {
        colorScheme == .light ? Color.black.opacity(0.48) : Color.white.opacity(0.48)
    }

    private var iconColor: Color {
        if isFocused { return .brandOrange }
        return colorScheme == .light ? Color.black.opacity(0.56) : Color.white.opacity(0.50)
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
