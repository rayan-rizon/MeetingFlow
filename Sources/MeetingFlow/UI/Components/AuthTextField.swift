import SwiftUI

struct AuthTextField: View {
    let placeholder: String
    @Binding var text: String
    let icon: String
    var isSecure: Bool = false
    
    @FocusState private var isFocused: Bool
    
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(isFocused ? .white : Color(white: 0.5))
                .frame(width: 24)
            
            if isSecure {
                SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(Color(white: 0.5)))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundColor(.white)
                    .focused($isFocused)
            } else {
                TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Color(white: 0.5)))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundColor(.white)
                    .focused($isFocused)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.12)) // Solid dark gray
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isFocused 
                    ? Color(red: 1.0, green: 0.62, blue: 0.04) // Bright orange border
                    : Color.clear,
                    lineWidth: 1
                )
        )
        .animation(.easeInOut(duration: 0.2), value: isFocused)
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
