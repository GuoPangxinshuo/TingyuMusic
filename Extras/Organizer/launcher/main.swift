import AppKit

final class Launcher: NSObject, NSApplicationDelegate {
    let home = FileManager.default.homeDirectoryForCurrentUser
    var progress: NSAlert?
    var finished = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
            guard !self.finished else { return }
            let alert = NSAlert()
            alert.messageText = "正在整理音乐…"
            alert.informativeText = "正在核对文件内容，请稍候。"
            let indicator = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 240, height: 16))
            indicator.isIndeterminate = true
            indicator.startAnimation(nil)
            alert.accessoryView = indicator
            alert.addButton(withTitle: "整理中").isEnabled = false
            self.progress = alert
            alert.layout()
            alert.window.center()
            alert.window.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.global(qos: .utility).async {
            let report = organize(in: self.home)
            DispatchQueue.main.async { self.show(report) }
        }
    }

    func show(_ result: Report) {
        finished = true
        progress?.window.orderOut(nil)
        progress = nil
        let alert = NSAlert()
        alert.alertStyle = result.ok ? .informational : .warning
        alert.messageText = result.ok ? "音乐整理完成" : "整理已停止"
        alert.informativeText = result.details
        alert.addButton(withTitle: "好")
        if result.ok {
            alert.addButton(withTitle: "打开「2」")
            alert.addButton(withTitle: "打开「1」")
        }
        NSApp.activate(ignoringOtherApps: true)
        let choice = alert.runModal()
        if result.ok && (choice == .alertSecondButtonReturn || choice == .alertThirdButtonReturn) {
            let folder = choice == .alertSecondButtonReturn ? "2" : "1"
            NSWorkspace.shared.open(home.appendingPathComponent("Desktop/" + folder))
        }
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = Launcher()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
