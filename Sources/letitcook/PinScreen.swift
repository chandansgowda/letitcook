import AppKit
import LocalAuthentication
import LocalAuthenticationEmbeddedUI

/// Apple's Touch ID view stops reading fingers unless its app is active and its window
/// has keyboard focus. Really having those would take the keyboard away from the app an
/// agent is typing into, so these two only say so while the PIN screen shows.
final class LockApplication: NSApplication {
    var pinScreenShowing = false
    override var isActive: Bool { pinScreenShowing || super.isActive }
}

final class PinPanel: NSPanel {
    override var isKeyWindow: Bool { isVisible }
}

/// The full-screen PIN prompt. It ignores clicks and never takes keyboard focus, so
/// agent input still reaches the apps underneath. Digits arrive from the filter.
final class PinScreen {
    private var windows: [NSWindow] = []
    private var views: [PinView] = []
    private var touchID: LAContext?
    /// Called on the main thread when an enrolled finger matches.
    var onTouchID: (() -> Void)?

    func show() {
        guard windows.isEmpty else { return }
        // With its own view in our window, macOS shows no separate Touch ID dialog.
        (NSApp as? LockApplication)?.pinScreenShowing = true
        let context = LAContext()
        let hasTouchID = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        for screen in NSScreen.screens {
            let window = PinPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.level = NSWindow.Level(Int(CGShieldingWindowLevel()))
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.ignoresMouseEvents = true
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.backgroundColor = .black
            let view = PinView(frame: NSRect(origin: .zero, size: screen.frame.size), touchID: hasTouchID && windows.isEmpty ? context : nil)
            window.contentView = view
            window.orderFrontRegardless()
            windows.append(window)
            views.append(view)
        }
        CATransaction.flush()
        guard hasTouchID else { return }
        touchID = context
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "unlock this Mac") { [weak self] ok, error in
            DispatchQueue.main.async {
                guard let self, self.touchID === context else { return }
                if ok { self.onTouchID?() } else { Store.log("Touch ID: \(error?.localizedDescription ?? "failed")") }
            }
        }
    }

    func hide() {
        (NSApp as? LockApplication)?.pinScreenShowing = false
        touchID?.invalidate()
        touchID = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
        views = []
    }

    func update(filled: Int, message: String) { views.forEach { $0.update(filled: filled, message: message) } }
}

final class PinView: NSView {
    private let dots = (0..<4).map { _ in NSView() }
    private let message = PinView.label(17, .white)

    init(frame: NSRect, touchID: LAContext?) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        for dot in dots {
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 9
            dot.layer?.borderWidth = 1.5
            dot.layer?.borderColor = NSColor.white.cgColor
            dot.widthAnchor.constraint(equalToConstant: 18).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 18).isActive = true
        }
        let row = NSStackView(views: dots)
        row.spacing = 22

        let title = Self.label(30, .white, .semibold)
        title.stringValue = "Let it cook"
        let subtitle = Self.label(16, .init(white: 0.7, alpha: 1))
        subtitle.stringValue = "This Mac is busy working. Please leave it open and plugged in."
        let help = Self.label(13, .init(white: 0.6, alpha: 1))
        help.stringValue = "Forgot the PIN? Press L to use your Mac password."

        let stack = NSStackView(views: [title, subtitle, row, message, help])
        if let touchID {
            let icon = LAAuthenticationView(context: touchID, controlSize: .regular)
            stack.insertArrangedSubview(icon, at: 4)
            stack.setCustomSpacing(22, after: message)
            stack.setCustomSpacing(44, after: icon)
        }
        stack.orientation = .vertical
        stack.spacing = 14
        stack.setCustomSpacing(44, after: subtitle)
        stack.setCustomSpacing(22, after: row)
        if touchID == nil { stack.setCustomSpacing(44, after: message) }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -60),
        ])
        update(filled: 0, message: "Enter PIN")
    }

    required init?(coder: NSCoder) { nil }

    func update(filled: Int, message text: String) {
        for (i, dot) in dots.enumerated() { dot.layer?.backgroundColor = (i < filled ? NSColor.white : .clear).cgColor }
        message.stringValue = text
    }

    private static func label(_ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.alignment = .center
        field.isSelectable = false
        return field
    }
}
