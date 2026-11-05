import SwiftUI

/// One row in a settings card: the name on the left, its control on the right,
/// and an optional one-line explanation under the name.
///
/// Every row in "Answer style" used to be laid out its own way: some labels were
/// 14pt semibold, some 12pt regular, toggles sat beside their text while pickers
/// sat at the far edge. One row type means one label size, one place for the
/// control, and one place for the hint, so the eye learns the pattern once.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: detail == nil ? .center : .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.settingsSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control()
        }
    }
}

/// `SettingRow` whose control is an on/off switch.
struct ToggleSettingRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        SettingRow(title: title, detail: detail) {
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .tint(Color.brandOrange)
                .accessibilityLabel(title)
        }
    }
}
