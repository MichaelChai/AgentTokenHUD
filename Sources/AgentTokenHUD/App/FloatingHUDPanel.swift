import AgentTokenCore
import AppKit
import SwiftUI

/// Native non-activating, always-on-top NSPanel visible across Spaces and Full-Screen apps.
/// Uses direct `setFrameOrigin` dragging to guarantee buttery-smooth movement over any window
/// without fighting AppKit's `isMovableByWindowBackground` or SwiftUI hover layouts.
@MainActor
public final class FloatingHUDPanel: NSPanel {
    private let hostingView: NSHostingView<FloatingHUDView>
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?

    private var hasPendingMouseDown = false
    private var isUserDragging = false
    private var dragStartMouseScreen: NSPoint = .zero
    private var dragStartWindowOrigin: NSPoint = .zero
    private var lastDisplayMode: HUDDisplayMode

    private static let autosaveKey = "AgentTokenHUDFloatingFrame"

    public init(store: UsageStore) {
        self.hostingView = NSHostingView(rootView: FloatingHUDView(store: store))
        self.lastDisplayMode = store.hudDisplayMode

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 48),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        // Sit cleanly above standard app floating controls while remaining below system menus
        self.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.hidesOnDeactivate = false
        self.isMovable = true
        self.isMovableByWindowBackground = false // Handled explicitly in sendEvent for zero jitter
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false // SwiftUI view draws its own shadow around the rounded shape
        self.isReleasedWhenClosed = false
        self.ignoresMouseEvents = store.settings.hudClickThrough

        hostingView.translatesAutoresizingMaskIntoConstraints = false
        self.contentView = hostingView

        if !self.setFrameAutosaveName(Self.autosaveKey) || self.frame.origin == .zero {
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

    // MARK: - Smooth Direct Dragging (Zero Flicker, Preserves Button Clicks)

    public override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            hasPendingMouseDown = true
            isUserDragging = false
            dragStartMouseScreen = NSEvent.mouseLocation
            dragStartWindowOrigin = self.frame.origin
            super.sendEvent(event)

        case .leftMouseDragged:
            guard hasPendingMouseDown else {
                super.sendEvent(event)
                return
            }
            let current = NSEvent.mouseLocation
            let dx = current.x - dragStartMouseScreen.x
            let dy = current.y - dragStartMouseScreen.y
            if !isUserDragging && hypot(dx, dy) >= 3.0 {
                isUserDragging = true
            }
            if isUserDragging {
                let newOrigin = NSPoint(
                    x: dragStartWindowOrigin.x + dx,
                    y: dragStartWindowOrigin.y + dy
                )
                self.setFrameOrigin(newOrigin)
                return
            }
            super.sendEvent(event)

        case .leftMouseUp:
            if isUserDragging {
                isUserDragging = false
                hasPendingMouseDown = false
                clampToVisibleScreens()
                self.saveFrame(usingName: Self.autosaveKey)
                // Swallow mouseUp so releasing a drag never accidentally activates a SwiftUI button
                return
            }
            hasPendingMouseDown = false
            super.sendEvent(event)

        default:
            super.sendEvent(event)
        }
    }

    // MARK: - Layout Sync

    public func syncWithSettings(_ settings: MonitorSettings) {
        self.ignoresMouseEvents = settings.hudClickThrough

        let modeChanged = (settings.hudDisplayMode != lastDisplayMode)
        lastDisplayMode = settings.hudDisplayMode

        if !isUserDragging {
            // Only animate when switching between Pill and Card; live token ticks resize silently
            resizeToFitContent(animated: modeChanged)
        }

        if settings.showFloatingHUD {
            self.orderFrontRegardless()
        } else {
            self.orderOut(nil)
        }
    }

    public func resizeToFitContent(animated: Bool) {
        guard !isUserDragging else { return }
        hostingView.layoutSubtreeIfNeeded()
        let targetSize = hostingView.fittingSize
        guard targetSize.width > 20, targetSize.height > 20 else { return }

        let currentFrame = self.frame
        let widthDelta = abs(currentFrame.width - targetSize.width)
        let heightDelta = abs(currentFrame.height - targetSize.height)
        guard widthDelta >= 1.0 || heightDelta >= 1.0 else { return }

        // Anchor top-left corner so expanding/collapsing grows downward gracefully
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
        let x = vis.maxX - max(size.width, 340) - 20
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
