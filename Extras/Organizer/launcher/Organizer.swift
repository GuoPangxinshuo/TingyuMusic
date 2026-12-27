import Foundation

struct Report {
    let ok: Bool
    let details: String
}

func organize(in home: URL) -> Report {
    let command = home.appendingPathComponent("tingyu")
    guard FileManager.default.isExecutableFile(atPath: command.path) else {
        return Report(ok: false, details: "无法运行个人目录里的 tingyu。请检查文件是否还在，以及它是否有执行权限。")
    }
    let process = Process()
    process.executableURL = command
    process.currentDirectoryURL = home
    process.environment = [
        "HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "LC_ALL": "en_US.UTF-8", "PYTHONNOUSERSITE": "1", "PYTHONUTF8": "1"
    ]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    process.standardInput = FileHandle.nullDevice
    do {
        try process.run()
    } catch {
        return Report(ok: false, details: error.localizedDescription)
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let ok = process.terminationReason == .exit && process.terminationStatus == 0
    var text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    let errorHeading = "整理已停止。"
    if !ok && text.hasPrefix(errorHeading) { text.removeFirst(errorHeading.count) }
    if !ok && (text.contains("Operation not permitted") || text.contains("Permission denied")) {
        return Report(ok: false, details: "没有文件访问权限。请在「系统设置 → 隐私与安全性 → 文件与文件夹」里检查「整理音乐」的权限。\n\n" + text)
    }
    return Report(ok: ok, details: text.isEmpty ? (ok ? "已完成整理。" : "命令意外退出，请检查下载目录和桌面文件夹。") : text)
}
