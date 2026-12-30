import SwiftUI

/// The main action on a tab: light blue when available, dim grey when not.
/// The colour is fixed because `.borderedProminent` follows the system accent,
/// and the Graphite accent makes an available button look disabled.
struct ActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .foregroundStyle(isEnabled ? Color.black : Color.secondary)
            .background(isEnabled ? Color(red: 0.40, green: 0.74, blue: 1.0) : Color.gray.opacity(0.2),
                        in: RoundedRectangle(cornerRadius: 7))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 7))
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    static var action: ActionButtonStyle { ActionButtonStyle() }
}
