import AppKit
import UniformTypeIdentifiers

enum SaveProblem:Error {case invalid, newer, busy, disk}
extension RoomState {
    static func read(_ raw:Data)throws ->RoomState {
        let value = try JSONDecoder().decode(RoomState.self,from:raw)
        guard value.version <= RoomState.currentVersion else {throw SaveProblem.newer}
        // A damaged JSON file can still contain valid floating-point numbers.
        // Keep time stamps within the representable four-digit calendar.
        func usable(_ date:Date) -> Bool {
            (-62135596800.0..<253402300800.0).contains(date.timeIntervalSince1970)
        }
        guard value.version>=1, usable(value.created),value.focus?.end.map(usable) != false,
              Set(value.tasks.map{$0.id}).count==value.tasks.count,
              Set((value.customMusic ?? []).map{$0.id}).count==(value.customMusic ?? []).count,
              (value.customMusic ?? []).allSatisfy(\.valid),value.shelf?.isValid != false,
              SoundMark.valid(value.passages),value.listeningLog?.valid != false,
              value.journal.allSatisfy({ key,entry in
                  guard DayKey.date(key) != nil,entry.minutes>=0,entry.minutes<1_000_000,
                        entry.sessions>=0,entry.sessions<1_000_000,entry.card?.valid != false else {return false}
                  guard let log = entry.log else {return true}
                  return Set(log.map(\.id)).count == log.count && log.allSatisfy {
                      usable($0.end) && (1...120).contains($0.minutes)
                  }
              }) else {throw SaveProblem.invalid}
        return value
    }
}

extension Home {
    func showSaves() {
        flush()
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            if !NSWorkspace.shared.open(folder) {throw SaveProblem.disk}
        } catch { toast("无法打开存档文件夹") }
    }
    func backupSnapshot(at _:Date)->RoomState {
        var snapshot=data
        snapshot.listeningLog=listeningClock.snapshot(data.listeningLog)
        snapshot.savedSeconds=resumePosition
        return snapshot
    }

    func backupRoom() { exportBackup() }

    func exportBackup() {
        flush()
        let panel=NSSavePanel()
        panel.nameFieldStringValue="听屿音乐 · "+DayKey.key()+".json"
        panel.allowedContentTypes=[.json]
        panel.canCreateDirectories=true
        panel.isExtensionHidden=false
        let save:(NSApplication.ModalResponse)->Void = { [weak self] response in
            guard response == .OK,let url=panel.url,let self=self else {return}
            do {
                let copy=self.backupSnapshot(at:Date())
                try JSONEncoder().encode(copy).write(to:url,options:.atomic)
                self.toast("已保存到「\(url.lastPathComponent)」")
            } catch {self.toast("保存失败，请检查文件夹权限和剩余空间",seconds:4)}
        }
        if let window=scene?.window {panel.beginSheetModal(for:window,completionHandler:save)}
        else {panel.begin(completionHandler:save)}
    }

    var canRestore:Bool {!importing && !savingPhoto}
    func chooseBackup() {
        guard canRestore else {toast("请等文件导入完成后再恢复");return}
        guard let win = scene?.window else {return}
        let dialog = NSOpenPanel()
        dialog.allowsMultipleSelection = false
        dialog.canChooseDirectories = false
        dialog.allowedContentTypes = [.json]
        dialog.title = "选择《听屿音乐》的音乐库备份"
        dialog.prompt = "预览备份"
        dialog.beginSheetModal(for:win){[weak self,weak win] response in
            guard response == .OK,let self = self,let win = win,let url = dialog.url else {return}
            do {
                let snapshot = try RoomState.read(Data(contentsOf:url))
                let warning = NSAlert()
                warning.messageText = "恢复这份音乐库备份吗？"
                let summary = "\(snapshot.customMusic?.count ?? 0) 首已导入歌曲，\(snapshot.collection.lists.count) 个歌单。"
                warning.informativeText = summary+"\n恢复前会留存当前存档。JSON 备份不含音乐文件和背景照片，恢复时会尝试找回已移出的歌曲。"
                warning.addButton(withTitle:"取消")
                let commit = warning.addButton(withTitle:"恢复此备份")
                commit.hasDestructiveAction = true
                warning.beginSheetModal(for:win){ [weak self] choice in
                    guard choice == .alertSecondButtonReturn,let self = self else {return}
                    do {
                        let missing = try self.restore(snapshot)
                        if missing == 0 {self.toast("音乐库已恢复，原存档已留存")}
                        else {self.toast("已恢复，缺 \(missing) 张唱片。可按 ⌘O 重新添加原文件",seconds:6)}
                    }
                    catch { self.toast("无法恢复，请检查存档文件夹和剩余空间") }
                }
            } catch SaveProblem.newer {self.toast("这份备份来自更新的版本")}
            catch {self.toast("无法读取这份备份，当前存档未变")}
        }
    }
    @discardableResult func restore(_ state:RoomState)throws -> Int {
        guard canRestore else {throw SaveProblem.busy}
        let fileManager = FileManager.default
        var replacement = state
        replacement.migrateBuiltinTracks()
        // An older backup predating playlists must not wipe a newer music collection.
        if replacement.shelf==nil,let current=data.shelf {
            var files=replacement.customMusic ?? []
            let existing=Set(files.map(\.id))
            files+=(data.customMusic ?? []).filter{!existing.contains($0.id)}
            replacement.customMusic=files
            replacement.shelf=current
        }
        replacement.normalize()
        let fresh = try JSONEncoder().encode(replacement)
        _ = try RoomState.read(fresh)
        capturePosition()
        dirty = true
        flush()
        guard !dirty else {throw SaveProblem.disk}
        let name = "Room-before-restore-"+DayKey.key()+"-"+UUID().uuidString.prefix(6)+".json"
        try fileManager.copyItem(at:savedFile,to:folder.appendingPathComponent(name))
        try fresh.write(to:savedFile,options:.atomic)
        cancelMatching();importSummary=BatchReport()
        cancelOpening();mix.reset();playing = false;clearPhrase();setSpeed(1);musicDeadline = nil
        removedMark=nil;listening=ListenState()
        listeningClock.reset()
        data = replacement
        dirty = false
        error = ""
        let missing = mix.recoverRecords(data.customMusic ?? [])
        mix.refresh(data);mix.preloadIfNeeded(data)
        mediaSync();iconUpdate()
        open(nil)
        return missing
    }
}
