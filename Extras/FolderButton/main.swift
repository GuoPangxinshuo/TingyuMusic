import AppKit

// 只填写桌面已有的文件夹名称。
let folderName = "2"
let manager = FileManager.default
let folder = manager.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    .appendingPathComponent(folderName, isDirectory: true)
var directory: ObjCBool = false
if folderName.isEmpty || folderName.contains("/") || [".", ".."].contains(folderName)
    || !manager.fileExists(atPath: folder.path, isDirectory: &directory) || !directory.boolValue
    || !NSWorkspace.shared.open(folder) {
    let alert = NSAlert()
    alert.messageText = "无法打开文件夹"
    alert.informativeText = "请确认桌面上有名为「\(folderName)」的文件夹。"
    alert.runModal()
}
