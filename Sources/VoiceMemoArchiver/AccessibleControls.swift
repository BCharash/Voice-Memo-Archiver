import AppKit
import SwiftUI

/// Grayscale fill plus border/icon changes communicate availability without hue.
struct PrimaryActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing:6) {
            Image(systemName:enabled ? "arrow.right.circle.fill" : "minus.circle")
            configuration.label
        }
        .font(.system(size:12,weight:.semibold))
        .foregroundStyle(enabled ? (scheme == .dark ? Color.black : Color.white) : (scheme == .dark ? Color(white:0.75) : Color(white:0.30)))
        .padding(.horizontal,10).padding(.vertical,7)
        .background(enabled ? (scheme == .dark ? Color.white : Color.black) : (scheme == .dark ? Color(white:0.18) : Color(white:0.88)),in:RoundedRectangle(cornerRadius:7))
        .overlay {RoundedRectangle(cornerRadius:7).strokeBorder(enabled ? Color.primary : Color.secondary,style:StrokeStyle(lineWidth:enabled ? 2:1,dash:enabled ? []:[3,2]))}
        .opacity(configuration.isPressed && enabled ? 0.8:1)
        .accessibilityValue(enabled ? "Ready" : "Unavailable")
    }
}

struct SelectionStatus: Equatable {
    let total: Int
    let selected: Int
    var state: NSControl.StateValue {
        if total == 0 || selected == 0 {return .off}
        return selected >= total ? .on : .mixed
    }
    var selectOnClick: Bool { state != .on }
}

/// Native mixed-state checkbox: unchecked -> all, mixed -> all, checked -> none.
struct SelectAllCheckbox: NSViewRepresentable {
    var status: SelectionStatus
    var title = "Select All"
    var change: (Bool) -> Void
    @Environment(\.isEnabled) private var enabled
    func makeCoordinator() -> Coordinator {Coordinator(self)}
    func makeNSView(context: Context) -> NSButton {
        let button=NSButton(checkboxWithTitle:title,target:context.coordinator,action:#selector(Coordinator.clicked(_:)))
        button.allowsMixedState=true
        button.controlSize = .small
        button.font = .systemFont(ofSize:NSFont.smallSystemFontSize)
        button.setContentHuggingPriority(.required,for:.horizontal)
        return button
    }
    func updateNSView(_ button:NSButton,context:Context) {
        context.coordinator.parent=self
        button.title=title
        button.state=status.state
        button.isEnabled=enabled && status.total > 0
        button.setAccessibilityLabel(title)
    }
    final class Coordinator:NSObject {
        var parent:SelectAllCheckbox
        init(_ parent:SelectAllCheckbox){self.parent=parent}
        @objc func clicked(_ button:NSButton) {
            let select=parent.status.selectOnClick
            button.state=select ? .on:.off
            parent.change(select)
        }
    }
}
