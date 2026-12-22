import AppKit
import SwiftUI

@MainActor
final class LogViewerState: ObservableObject {
    @Published var projectId: String = ""
    @Published var title: String = "日志"
    @Published var logPath: String = ""
    @Published var content: String = "加载中…"
    @Published var isLoading: Bool = false

    func reload() {
        guard !projectId.isEmpty else { return }
        isLoading = true
        Task {
            defer { isLoading = false }
            let res = await LocalControlEngine.shared.readProjectLogs(projectId: projectId)
            self.logPath = res.logFile ?? ""
            self.content = res.content ?? res.error ?? "（无内容）"
        }
    }
}

struct LogViewerWindowView: View {
    @ObservedObject var state: LogViewerState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title)
                        .font(.headline)
                    if !state.logPath.isEmpty {
                        Text(state.logPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(state.content, forType: .string)
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                .controlSize(.small)

                Button {
                    state.reload()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(state.isLoading)
            }

            Divider()

            ScrollView([.vertical, .horizontal]) {
                Text(state.content)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .textSelection(.enabled)
                    .padding(10)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
        .padding(14)
        .frame(minWidth: 640, minHeight: 420)
    }
}

@MainActor
final class LogWindowController {
    static let shared = LogWindowController()
    private var window: NSWindow?
    private let state = LogViewerState()

    func showLogs(for projectId: String, displayName: String) {
        state.projectId = projectId
        state.title = "\(displayName) · 最近日志"
        state.content = "加载中…"
        state.logPath = ""

        if let existing = window {
            existing.title = state.title
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            state.reload()
            return
        }

        let contentView = NSHostingView(rootView: LogViewerWindowView(state: state))
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = state.title
        win.contentView = contentView
        win.isReleasedWhenClosed = false
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
        state.reload()
    }
}
