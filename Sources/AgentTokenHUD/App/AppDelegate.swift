import AgentTokenCore
import AppKit
import Observation
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store: UsageStore
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var hudPanel: FloatingHUDPanel!
    private var settingsWindow: NSWindow?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?

    public init(store: UsageStore) {
        self.store = store
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupStatusItem()
        setupPopover()
        setupFloatingHUD()

        store.onSettingsChanged = { [weak self] newSettings in
            guard let self else { return }
            self.hudPanel.syncWithSettings(newSettings)
            self.updateStatusBarButton()
        }
        store.onOpenSettingsRequested = { [weak self] in
            self?.openSettingsWindow()
        }

        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }

        store.start()
        observeMenuBarChanges()
        observeHUDLayoutChanges()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        stopPopoverDismissMonitors()
        if let resignActiveObserver {
            NotificationCenter.default.removeObserver(resignActiveObserver)
            self.resignActiveObserver = nil
        }
        store.stop()
    }

    // MARK: - Setup

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusBarButton()
    }

    private func setupPopover() {
        let maxHeight = (NSScreen.main?.visibleFrame.height ?? 720) - 48
        let size = NSSize(width: 472, height: min(620, max(460, maxHeight)))
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = size
        popover.delegate = self

        let hostingController = NSHostingController(rootView: MenuBarPopoverView(store: store))
        // Prevent macOS 26/27 ScrollView + swipeActionsContainer from expanding NSPopover past fixed height
        hostingController.sizingOptions = []
        hostingController.preferredContentSize = size
        popover.contentViewController = hostingController
    }

    private func setupFloatingHUD() {
        hudPanel = FloatingHUDPanel(store: store)
        hudPanel.syncWithSettings(store.settings)
    }

    // MARK: - Narrow Reactive Observation Loops

    private func observeMenuBarChanges() {
        withObservationTracking {
            _ = store.menuBarCompactTitle
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateStatusBarButton()
                self.observeMenuBarChanges()
            }
        }
    }

    private func observeHUDLayoutChanges() {
        withObservationTracking {
            _ = store.showFloatingHUD
            _ = store.hudDisplayMode
            _ = store.hudClickThrough
            _ = store.primaryHUDSession
            _ = store.topActiveSessions
            _ = store.lowestQuota
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.hudPanel.syncWithSettings(self.store.settings)
                self.observeHUDLayoutChanges()
            }
        }
    }

    private func updateStatusBarButton() {
        guard let button = statusItem.button else { return }
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        button.image = NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: "AgentTokenHUD")?
            .withSymbolConfiguration(symbolConfig)

        let title = store.menuBarCompactTitle
        if title.isEmpty {
            button.title = ""
        } else {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            button.attributedTitle = NSAttributedString(
                string: " \(title)",
                attributes: [.font: font]
            )
        }
    }

    // MARK: - Menu Bar Actions

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            closePopover()
        } else {
            NSApp.activate()
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            startPopoverDismissMonitors()
        }
    }

    private func closePopover() {
        stopPopoverDismissMonitors()
        if popover.isShown {
            popover.performClose(nil)
        }
    }

    public func popoverDidClose(_ notification: Notification) {
        stopPopoverDismissMonitors()
    }

    private func startPopoverDismissMonitors() {
        stopPopoverDismissMonitors()

        // Reliable outside-click dismissal for LSUIElement apps (including Bartender/Ice collapsed status items)
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }

        // Dismiss on Escape key while popover is open
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.closePopover()
                return nil
            }
            return event
        }
    }

    private func stopPopoverDismissMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()

        let hudItem = NSMenuItem(
            title: store.showFloatingHUD ? "隐藏悬浮窗" : "显示悬浮窗",
            action: #selector(menuToggleHUD),
            keyEquivalent: "h"
        )
        hudItem.target = self
        menu.addItem(hudItem)

        let modeTitle = store.hudDisplayMode == .pill ? "切换悬浮窗：迷你卡片" : "切换悬浮窗：胶囊条"
        let modeItem = NSMenuItem(title: modeTitle, action: #selector(menuToggleHUDMode), keyEquivalent: "m")
        modeItem.target = self
        modeItem.isEnabled = store.showFloatingHUD
        menu.addItem(modeItem)

        let clickItem = NSMenuItem(
            title: store.hudClickThrough ? "解除悬浮窗点击穿透" : "锁定悬浮窗（点击穿透）",
            action: #selector(menuToggleClickThrough),
            keyEquivalent: ""
        )
        clickItem.target = self
        clickItem.isEnabled = store.showFloatingHUD
        menu.addItem(clickItem)

        menu.addItem(.separator())

        let refreshItem = NSMenuItem(title: "立即刷新", action: #selector(menuRefreshNow), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 AgentTokenHUD", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuToggleHUD() { store.toggleFloatingHUD() }
    @objc private func menuToggleHUDMode() { store.toggleHUDMode() }
    @objc private func menuToggleClickThrough() { store.toggleHUDClickThrough() }
    @objc private func menuRefreshNow() { store.refreshNow() }
    @objc private func menuOpenSettings() { openSettingsWindow() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: - Settings Window

    private func openSettingsWindow() {
        popover.performClose(nil)

        if let settingsWindow {
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 500),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "AgentTokenHUD 设置"
        window.center()
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: SettingsView(store: store))
        self.settingsWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}
