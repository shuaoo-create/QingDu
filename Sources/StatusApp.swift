import AppKit
import SwiftUI

@MainActor
final class StatusApp: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private let panel = NSPopover()
    private let model = Model(check: CommandLine.arguments.contains("--live-check"))
    private var lastBadge = ""
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var fallback: NSPanel?
    private var starting = true
    private let reports = Reports.shared
    private var reportTimer: Timer?
    private let setup = CommandLine.arguments.contains("--register-reports")
    private var receiveResult = "no-folder"

    func application(_ application: NSApplication, open urls: [URL]) {
        guard setup, let url = urls.first, url.lastPathComponent == "情绪报告" else { return }
        do {
            try Reports.authorize(url)
            receiveResult = "registered"
        } catch {
            let e = error as NSError
            receiveResult = "failed " + e.domain + " " + String(e.code)
        }
    }

    private func pickFolder() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = false
        picker.canCreateDirectories = true
        picker.message = "请选择晴度项目里的「情绪报告」文件夹。仅用此文件夹保存报告。"
        picker.prompt = "保存到此处"
        if let i = CommandLine.arguments.firstIndex(of:"--choose-reports"), CommandLine.arguments.count > i+1 {
            picker.directoryURL = URL(fileURLWithPath:CommandLine.arguments[i+1],isDirectory:true)
        }
        NSApp.activate(ignoringOtherApps:true)
        picker.begin { [weak self] result in
            guard result == .OK, let url = picker.url else { return }
            do {
                try Reports.authorize(url)
                self?.reports.refresh(snapshot:true)
            } catch {
                self?.model.reportError = true
                self?.model.reportMessage = "无法保存目录授权，请重新选择"
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if setup {
            DispatchQueue.main.asyncAfter(deadline:.now() + 1.0) {
                print(self.receiveResult)
                NSApp.terminate(nil)
            }
            return
        }
        reports.status = { [weak self] text, next, error in
            self?.model.reportMessage = text
            self?.model.reportAt = next
            self?.model.reportError = error
        }
        model.onSample = { [weak self] r in self?.reports.sample(r) }
        model.onRating = { [weak self] value in self?.reports.rate(value) }
        model.chooseFolder = { [weak self] in self?.pickFolder() }
        model.exportReport = { [weak self] in self?.reports.refresh(snapshot:true,reveal:true) }
        reports.refresh(snapshot:true)
        reportTimer = Timer.scheduledTimer(withTimeInterval:300,repeats:true) { _ in
            Reports.shared.refresh(snapshot:true)
        }
        item = NSStatusBar.system.statusItem(withLength: 44)
        item.autosaveName = "QingDuStatus"
        item.isVisible = true
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.target = self
            button.action = #selector(click)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("晴度")
        }
        panel.behavior = .transient
        panel.animates = false
        panel.contentViewController = NSHostingController(rootView: Panel(model: model))
        panel.contentSize = Panel.size
        model.redraw = { [weak self] in self?.refresh() }
        refresh()
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification, "sleep", true)
        observe(workspace, NSWorkspace.didWakeNotification, "sleep", false)
        observe(workspace, NSWorkspace.screensDidSleepNotification, "display", true)
        observe(workspace, NSWorkspace.screensDidWakeNotification, "display", false)
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification, "session", true)
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification, "session", false)
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"), "lock", true)
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked"), "lock", false)
        model.trial.log("app-ready")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.starting = false
            if !CommandLine.arguments.contains("--quiet") { self.show() }
            if CommandLine.arguments.contains("--choose-reports") { self.pickFolder() }
            if self.model.trial.enabled || CommandLine.arguments.contains("--start-monitoring") {
                self.model.start()
            }
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ reason: String, _ sleeping: Bool) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                if sleeping { self?.model.suspend(reason) } else {
                    self?.model.wake(reason)
                    if reason == "sleep" { self?.reports.refresh(snapshot:true) }
                }
            }
        }
        observers.append((center, token))
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !starting { show() }
        return true
    }

    private func refresh() {
        guard let b = item.button else { return }
        let text = model.badge
        if lastBadge != text {
            lastBadge = text
            b.image = Style.badge(text, band: model.reading.map { Band($0.score) })
            if let reading = model.reading, b.image != nil, b.image?.isTemplate == false, item.isVisible {
                model.trial.rendered(reading.score)
            }
        }
        let hint = model.tooltip
        if b.toolTip != hint {
            b.toolTip = hint
            b.setAccessibilityValue(hint)
        }
    }

    @objc private func click() {
        if NSApp.currentEvent?.type == .rightMouseUp && model.phase.busy {
            model.stop()
            return
        }
        if panel.isShown { panel.performClose(nil) }
        else if let f = fallback, f.isVisible { f.orderOut(nil) }
        else { show() }
    }

    private func show() {
        NSApp.activate(ignoringOtherApps: true)
        if let button = item.button, let window = button.window,
           let screen = window.screen, screen.frame.intersects(window.frame), item.isVisible {
            fallback?.orderOut(nil)
            if !panel.isShown {
                panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            }
            panel.contentViewController?.view.window?.makeKey()
            if panel.isShown { return }
        }
        // The menu bar may be full on a notched display. Reopening still exposes controls.
        if fallback == nil {
            let w = NSPanel(contentRect: NSRect(origin: .zero, size: Panel.size),
                            styleMask: [.titled, .closable, .fullSizeContentView],
                            backing: .buffered, defer: false)
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.isMovableByWindowBackground = true
            w.contentViewController = NSHostingController(rootView: Panel(model: model).padding(.top, 24))
            w.center()
            fallback = w
        }
        fallback?.makeKeyAndOrderFront(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        for (center, token) in observers { center.removeObserver(token) }
        reportTimer?.invalidate()
        model.stop()
        reports.flush()
    }
}

@main
enum Entry {
    @MainActor static func main() {
        umask(0o077)
        if let command = CommandLine.arguments.dropFirst().first,
           ["--report-due","--snapshot","--schedule"].contains(command) {
            exit(Reports.shared.command(command))
        }
        let app = NSApplication.shared
        let delegate = StatusApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
