import SwiftUI

struct AuthTextField: View {
    let placeholder: String
    @Binding var text: String
    let icon: String
    var isSecure: Bool = false
    
    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isFocused ? .primary : .secondary)
                    .frame(width: 20)
                    .scaleEffect(isFocused ? 1.1 : 1.0)
                    .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isFocused)

                if isSecure {
                    SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(.secondary.opacity(0.7)))
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .focused($isFocused)
                } else {
                    TextField("", text: $text, prompt: Text(placeholder).foregroundColor(.secondary.opacity(0.7)))
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .focused($isFocused)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isFocused ? Color.white.opacity(0.08) : Color.white.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(
                        isFocused 
                        ? Color(red: 1.0, green: 0.62, blue: 0.04)
                        : Color.white.opacity(0.1),
                        lineWidth: 1.5
                    )
            )
            .shadow(color: isFocused ? Color.purple.opacity(0.15) : Color.clear, radius: 8, x: 0, y: 4)
            .onHover { h in isHovered = h }
            .animation(.easeInOut(duration: 0.2), value: isFocused)
        }
    }
}

#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        VStack(spacing: 20) {
            AuthTextField(placeholder: "Email Address", text: .constant(""), icon: "envelope.fill")
            AuthTextField(placeholder: "Password", text: .constant(""), icon: "lock.fill", isSecure: true)
        }
        .padding()
        .frame(width: 350)
    }
}
