import AgentTokenCore
import AppKit
import SwiftUI

/// Native non-activating, always-on-top NSPanel visible across Spaces and Full-Screen apps.
@MainActor
public final class FloatingHUDPanel: NSPanel {
    private let hostingView: NSHostingView<FloatingHUDView>
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    private static let autosaveKey = "AgentTokenHUDFloatingFrame"

    public init(store: UsageStore) {
        self.hostingView = NSHostingView(rootView: FloatingHUDView(store: store))

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 48),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.hidesOnDeactivate = false
        self.isMovableByWindowBackground = true
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false // SwiftUI view draws its own crisp shadow around rounded mask
        self.isReleasedWhenClosed = false
        self.ignoresMouseEvents = store.settings.hudClickThrough

        hostingView.translatesAutoresizingMaskIntoConstraints = false
        self.contentView = hostingView

        // Restore saved position or place near top-right of main screen
        if !self.setFrameAutosaveName(Self.autosaveKey) {
            positionDefaultTopRight()
        } else if self.frame.origin == .zero {
            positionDefaultTopRight()
        }

        resizeToFitContent(animated: false)
        clampToVisibleScreens()

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clampToVisibleScreens()
            }
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func syncWithSettings(_ settings: MonitorSettings) {
        self.ignoresMouseEvents = settings.hudClickThrough
        resizeToFitContent(animated: true)
        if settings.showFloatingHUD {
            self.orderFrontRegardless()
        } else {
            self.orderOut(nil)
        }
    }

    public func resizeToFitContent(animated: Bool) {
        hostingView.layoutSubtreeIfNeeded()
        let targetSize = hostingView.fittingSize
        guard targetSize.width > 20, targetSize.height > 20 else { return }

        // Anchor top-left corner so expanding/collapsing grows downward gracefully
        let currentFrame = self.frame
        let newOriginY = currentFrame.maxY - targetSize.height
        let newFrame = NSRect(
            x: currentFrame.origin.x,
            y: newOriginY,
            width: targetSize.width,
            height: targetSize.height
        )
        self.setFrame(newFrame, display: true, animate: animated)
        clampToVisibleScreens()
    }

    private func positionDefaultTopRight() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vis = screen.visibleFrame
        let size = hostingView.fittingSize
        let x = vis.maxX - max(size.width, 320) - 20
        let y = vis.maxY - max(size.height, 48) - 16
        self.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func clampToVisibleScreens() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let targetScreen = screens.first(where: { $0.visibleFrame.intersects(self.frame) }) ?? NSScreen.main ?? screens[0]
        let vis = targetScreen.visibleFrame
        var f = self.frame
        if f.maxX > vis.maxX { f.origin.x = vis.maxX - f.width }
        if f.minX < vis.minX { f.origin.x = vis.minX }
        if f.maxY > vis.maxY { f.origin.y = vis.maxY - f.height }
        if f.minY < vis.minY { f.origin.y = vis.minY }
        if f != self.frame {
            self.setFrameOrigin(f.origin)
        }
    }
}
