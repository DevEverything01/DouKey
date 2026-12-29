import AppKit
import Carbon
import SwiftUI
import ServiceManagement

@main
struct MenuApplication: App {
    @NSApplicationDelegateAdaptor(AppController.self) private var app

    init() {
        if CommandLine.arguments.contains("--remove-login") {
            if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
                try? SMAppService.mainApp.unregister()
            }
            exit(0)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            Panel(hub: app.hub, open: app.show)
        } label: {
            Image(systemName: app.hub.paused ? "mic.slash" : "mic")
                .symbolRenderingMode(.monochrome)
                .accessibilityLabel(String(localized: "配对键，\(app.hub.status)"))
        }
        .menuBarExtraStyle(.window)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { app.show(app.hub.section) }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let hub = Hub()
    private var window: NSWindow?
    private let instance = Instance()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        guard instance.acquire() else {
            instance.activateOwner()
            NSApp.terminate(nil)
            return
        }
        hub.start()
        // Opening from Finder must also work if the menu item is hidden.
        // A login launch stays in the menu bar without taking focus.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let reason = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
        let background =
            reason == keyAELaunchedAsLogInItem || reason == keyAELaunchedAsServiceItem
            || CommandLine.arguments.contains("--background")
        if CommandLine.arguments.contains("--first-install") {
            show(.device)
        } else if !background || CommandLine.arguments.contains("--settings") {
            show(hub.section)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show(hub.section)
        return true
    }

    func show(_ section: Hub.Section) {
        hub.section = section
        hub.practicing = section == .practice
        hub.editing = nil
        hub.shortcutIssue = nil
        if window == nil {
            let panel = NSWindow(
                contentRect: NSRect(origin: .zero, size: hub.settingsSize),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered, defer: false)
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.isMovableByWindowBackground = true
            panel.backgroundColor = .windowBackgroundColor
            panel.delegate = self
            let view = NSHostingView(
                rootView: SettingsView(hub: hub) { [weak panel] title, size in
                    guard let panel else { return }
                    panel.title = title
                    // Keep the title bar and tabs stationary as the pane changes.
                    var frame = panel.frame
                    frame.origin.y = frame.maxY - size.height
                    frame.size = size
                    let next = panel.constrainFrameRect(frame, to: panel.screen)
                    if panel.frame != next { panel.setFrame(next, display: true) }
                })
            view.safeAreaRegions = []
            view.sizingOptions = []
            panel.contentView = view
            panel.center()
            panel.setFrameAutosaveName("SettingsFrame")
            window = panel
        }
        guard let window else { return }
        window.title = section.title
        // MenuBarExtra surrenders activation as it dismisses. Bring this
        // particular window forward even if the previous app is still active.
        // Never keep a floating level above the user's editor.
        if window.isMiniaturized { window.deminiaturize(nil) }
        if NSApp.isHidden { NSApp.unhide(nil) }
        window.orderFrontRegardless()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak window] in
            guard let window, window.isVisible, !window.isKeyWindow else { return }
            NSApp.activate()
            window.orderFrontRegardless()
            window.makeKey()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        hub.refresh()
    }

    func windowDidResignKey(_ notification: Notification) {
        hub.editing = nil
        hub.shortcutIssue = nil
    }

    func windowWillClose(_ notification: Notification) {
        hub.editing = nil
        hub.practicing = false
    }

    func applicationWillTerminate(_ notification: Notification) { hub.stop() }
}
