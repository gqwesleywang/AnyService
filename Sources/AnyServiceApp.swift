import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private let state = AppState()
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        writeLog("AnyService launched (pid=\(ProcessInfo.processInfo.processIdentifier), os=\(ProcessInfo.processInfo.operatingSystemVersionString))")

        NSApp.setActivationPolicy(.accessory)

        popover.contentSize = NSSize(width: 416, height: 540)
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: MenuBarView(state: state))

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.isVisible = true
        if let button = item.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
            button.imagePosition = .imageLeading
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item

        updateStatusButton()

        Publishers.CombineLatest3(state.$overview, state.$isOffline, state.$showCountInMenuBar)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _ in
                self?.updateStatusButton()
            }
            .store(in: &cancellables)

        writeLog("StatusItem installed: isVisible=\(item.isVisible), buttonFrame=\(String(describing: item.button?.frame))")
    }

    private func updateStatusButton() {
        guard let button = statusItem?.button else { return }

        let symbolName = state.isOffline ? "exclamationmark.triangle.fill" : "server.rack"
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "AnyService") {
            let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            let styled = img.withSymbolConfiguration(config) ?? img
            styled.isTemplate = !state.isOffline
            button.image = styled
        }

        let countText = state.menuBarCountText
        if countText.isEmpty {
            button.title = state.isOffline ? " !" : (button.image == nil ? "AnyService" : "")
        } else {
            button.title = " \(countText)"
        }
        button.toolTip = state.isOffline ? "AnyService · 主服务 :8788 未响应" : "AnyService · 运行中项目 \(countText)"
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            Task { @MainActor in
                await state.refresh(silent: true)
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func writeLog(_ message: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
        let url = URL(fileURLWithPath: "/tmp/anyservice.log")
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: url.path) {
                if let fh = try? FileHandle(forWritingTo: url) {
                    fh.seekToEndOfFile()
                    fh.write(data)
                    try? fh.close()
                }
            } else {
                try? data.write(to: url)
            }
        }
    }
}

@main
struct AnyServiceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
