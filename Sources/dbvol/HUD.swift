import AppKit

/// Small non-activating overlay near the bottom of the screen, in place of the system volume popup.
final class HUD {
    private let panel: NSPanel
    private let label: NSTextField
    private let caption: NSTextField
    private var hideWork: DispatchWorkItem?

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 80),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hasShadow = true

        let blur = NSVisualEffectView(frame: panel.contentView!.bounds)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 14
        blur.autoresizingMask = [.width, .height]
        panel.contentView?.addSubview(blur)

        label = NSTextField(labelWithString: "")
        label.font = .monospacedDigitSystemFont(ofSize: 26, weight: .semibold)
        label.alignment = .center
        label.textColor = .labelColor
        label.frame = NSRect(x: 0, y: 30, width: 220, height: 34)
        label.autoresizingMask = [.width]
        blur.addSubview(label)

        caption = NSTextField(labelWithString: "")
        caption.font = .systemFont(ofSize: 12, weight: .medium)
        caption.alignment = .center
        caption.textColor = .secondaryLabelColor
        caption.frame = NSRect(x: 0, y: 10, width: 220, height: 18)
        caption.autoresizingMask = [.width]
        blur.addSubview(caption)
    }

    func show(_ text: String, subtitle: String = "") {
        label.stringValue = text
        caption.stringValue = subtitle
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.minY + 120))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                self?.panel.animator().alphaValue = 0
            }, completionHandler: { self?.panel.orderOut(nil) })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }
}
