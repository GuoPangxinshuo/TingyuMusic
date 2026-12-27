import AppKit
import UniformTypeIdentifiers

struct BatchReport {
    var added=0,duplicates=0,repaired=0,network=0,failed=0,lists=0,missing=0,skipped=0,joined=0
    var covers=0,lyrics=0
    var localIssues=[AttachmentBatch.Issue]()
    var unresolved:Int {localIssues.count}
    mutating func record(_ receipt:MatchReceipt,for id:String) {
        if receipt.cover {covers+=1}
        if receipt.lyrics {lyrics+=1}
        // Only retire a warning for the exact item that the network lookup fixed.
        if receipt.changed {
            localIssues.removeAll{$0.recordID==id && ($0.kind == .cover ? receipt.cover:receipt.lyrics)}
        }
    }
    var allHaveArt=false,allHaveWords=false
    var batch=UUID(),onlinePending=0
    var onlineRows=[Int:String](),chooseVersion=[Int:String]()
    var incomplete=false
    var notes=[String]()
    var hasResults:Bool {added+duplicates+repaired+network+failed+lists+missing+skipped+joined+covers+lyrics+unresolved>0 || !notes.isEmpty}
    var sentence:String {
        var parts=[String]()
        if added>0 {parts.append("新增 \(added) 首")}
        if repaired>0 {parts.append("找回 \(repaired) 首")}
        if covers>0 {parts.append("封面 \(covers) 张")}
        if lyrics>0 {parts.append("歌词 \(lyrics) 份")}
        if unresolved>0 {parts.append("待确认 \(unresolved) 项")}
        if joined>0 {parts.append("加入歌单 \(joined) 首")}
        if lists>0 {parts.append("\(lists) 个歌单")}
        if duplicates>0 {parts.append("已有 \(duplicates) 首")}
        if covers==0 && lyrics==0 && duplicates>0 && allHaveArt && allHaveWords {
            parts.append("封面和歌词已齐")
        }
        if network>0 {parts.append("本机 NCM \(network) 个")}
        if failed>0 {parts.append("\(failed) 个未导入")}
        if missing>0 {parts.append("待补 \(missing) 首")}
        if skipped>0 {parts.append("跳过 \(skipped) 个")}
        if onlinePending>0 {parts.insert("联网匹配 \(onlinePending) 首",at:0)}
        else if !chooseVersion.isEmpty {parts.append("可手动匹配 \(chooseVersion.count) 首")}
        if incomplete {parts.insert("已停止",at:0)}
        return parts.isEmpty ? (notes.first ?? "没有找到可导入的文件"):parts.joined(separator:" · ")
    }
    mutating func log(_ message:String) {
        if notes.count<500 {notes.append(String(message.prefix(400)))}
    }
}

enum ImportScan {
    static func files(_ urls:[URL]) async ->[URL] {
        let fm=FileManager.default
        var result=[URL](),seen=Set<String>()
        func add(_ url:URL) {
            guard url.isFileURL,!url.lastPathComponent.hasPrefix("."),seen.insert(url.standardizedFileURL.path).inserted else {return}
            result.append(url)
        }
        for url in urls where url.isFileURL {
            if Task.isCancelled {break}
            let attr=try? url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
            if attr?.isSymbolicLink==true {continue}
            guard attr?.isDirectory==true else {add(url);continue}
            let keys:[URLResourceKey]=[.isRegularFileKey,.isSymbolicLinkKey,.isDirectoryKey]
            guard let iter=fm.enumerator(at:url,includingPropertiesForKeys:keys,options:[.skipsHiddenFiles,.skipsPackageDescendants]) else {continue}
            var matches=[URL]()
            while let child=iter.nextObject() as? URL {
                if Task.isCancelled {break}
                guard let meta=try? child.resourceValues(forKeys:Set(keys)),meta.isSymbolicLink != true else {iter.skipDescendants();continue}
                if meta.isDirectory==true && child.lastPathComponent=="已移除" {iter.skipDescendants();continue}
                if meta.isRegularFile==true && AudioImport.accepts(child) {matches.append(child)}
            }
            matches.sorted{$0.path.localizedStandardCompare($1.path) == .orderedAscending}.forEach(add)
        }
        return result.filter{!AudioImport.listTypes.contains($0.pathExtension.lowercased())} +
               result.filter{AudioImport.listTypes.contains($0.pathExtension.lowercased())}
    }
    static func current(_ id:String?) async throws->LocalCatalog {try CloudCatalog.read(preferred:id)}
}
extension Home {
    var importDestination:String? {
        guard panel == .music,!listening.showingPlayer else {return nil}
        if case .list(let id)=listening.page {return id}
        if listening.page == .likes {return "likes"}
        return nil
    }
    func pickMusic(folders:Bool=false,playlist:Bool=false,link:String?=nil){
        guard !importing else {return}
        let dialog=NSOpenPanel()
        dialog.title = playlist ? "导入歌单":(folders ? "导入整个文件夹":(link==nil ? "添加本地歌曲":"为这首歌关联本地音频"))
        dialog.message = playlist ? "按歌名和歌手匹配音乐库，不访问歌单中的网址。":(folders ? "包含子文件夹、同名歌词和 meta 里的封面。再次导入只补缺失的文件。":"保留原文件，自动查找同目录下的歌词和封面。视频只取声音。")
        dialog.prompt = link==nil ? "导入":"关联"
        dialog.canChooseDirectories=folders;dialog.canChooseFiles = !folders
        dialog.allowsMultipleSelection=link==nil
        if !folders {
            let exts=playlist ? AudioImport.listTypes:AudioImport.audioTypes.union(AudioImport.otherTypes).union(link==nil ? ["ncm"]:[])
            dialog.allowedContentTypes=(playlist ? [UTType]():[.audio,.movie])+exts.compactMap{UTType(filenameExtension:$0)}
        }
        let target=link==nil && !playlist ? importDestination:nil
        let done:(NSApplication.ModalResponse)->Void={ [weak self] result in
            if result == .OK {
                self?.setDialog(nil)
                self?.beginMusicImport(dialog.urls,into:target,link:link)
            }
        }
        if let win=scene?.window {dialog.beginSheetModal(for:win,completionHandler:done)}
        else {dialog.begin(completionHandler:done)}
    }
    func beginMusicImport(_ urls:[URL],into group:String?=nil,link:String?=nil) {
        guard !importing,!urls.isEmpty else {return}
        importing=true;importText="正在读取文件"
        importJob=Task { @MainActor [weak self] in
            await self?.importMusic(urls,into:group,link:link)
        }
    }
    func syncLocalCloud() {
        guard !importing else {return}
        setDialog(nil)
        importing=true;importText="正在核对网易云歌单"
        importJob=Task { @MainActor [weak self] in
            guard let self=self else {return}
            var summary=BatchReport()
            do {
                let catalog=try await ImportScan.current(self.data.collection.origin)
                guard !Task.isCancelled else {self.importing=false;self.importText="";return}
                self.mergeCatalog(catalog)
                summary.lists=catalog.lists.count+1
                summary.log("读取了本机网易云歌单，已修改的歌单顺序会保留。")
            } catch {
                summary.log("未读到网易云歌单信息，仍会检查本地下载文件夹。")
            }
            await self.importMusic([CloudCatalog.musicFolder],report:summary,cloudScan:true)
        }
    }
    func cancelImport(){importJob?.cancel();importText="正在收尾"}
    func mergeCatalog(_ catalog:LocalCatalog) {
        var shelf=data.collection
        shelf.absorb(catalog)
        let lookup=CatalogLookup(shelf.cloud)
        for record in data.customMusic ?? [] {shelf.match(record,lookup:lookup)}
        data.collection=shelf
    }
    func applyFile(_ record:LocalRecord,link:String?=nil,lookup:CatalogLookup?=nil) {
        var next=data
        var shelf=next.collection
        var files=next.customMusic ?? []
        let key=record.id.uuidString
        if let i=files.firstIndex(where:{$0.id==record.id}) {files[i]=record}
        else {files.append(record)}
        shelf.match(record,preferred:link,lookup:lookup)
        shelf.deleted.removeAll{$0.id==key}
        next.customMusic=files
        next.collection=shelf
        data=next
    }
    @MainActor func importMusic(_ urls:[URL],into group:String?=nil,link:String?=nil,report:BatchReport=BatchReport(),cloudScan:Bool=false,showReport:Bool=true) async {
        importing=true;importText="正在整理文件"
        let scanned=await ImportScan.files(urls)
        var summary=report
        var ids=[String]()
        var attachments=[AttachmentBatch.Request](),online=[OnlineRequest]()
        let lookup=Dictionary((data.customMusic ?? []).compactMap{ v->(String,LocalRecord)? in
            if let n=v.originalName {return (n,v)}
            return nil
        },uniquingKeysWith:{x,_ in x})
        let removed=Set(data.collection.deleted.compactMap{$0.file?.originalName})
        let catalog=CatalogLookup(data.collection.cloud)
        let cloudMap=catalog.titles,cloudByName=catalog.names
        for (number,url) in scanned.enumerated() {
            if Task.isCancelled {break}
            let name=url.lastPathComponent
            let ext=url.pathExtension.lowercased()
            importText="导入 \(number+1) / \(scanned.count)"
            if AudioImport.listTypes.contains(ext) {
                do {
                    let matched=try importPlaylist(url)
                    summary.lists+=1;summary.missing+=matched.missing
                    summary.log("\(name) · 已匹配 \(matched.count) 首，缺少 \(matched.missing) 首")
                } catch {summary.failed+=1;summary.log(name+" · 无法读取歌单")}
                continue
            }
            if ext=="ncm" {
                if link != nil {summary.skipped+=1;summary.log(name+" · NCM 需要通过网易云打开，关联请选择其他格式");continue}
                let parts=AudioImport.parts(url.deletingPathExtension().lastPathComponent)
                let match=cloudByName[name] ?? cloudMap[TrackMatch.key(parts.title)]?.first(where:{TrackMatch.nameMatches(name,$0)})
                if let item=match,let local=data.collection.links[item.id] {
                    summary.duplicates+=1;ids.append(local);continue
                }
                if let item=match,Self.netEaseFile(name,root:CloudCatalog.musicFolder) != nil {
                    if item.protectedName != name,let i=data.collection.cloud.firstIndex(where:{$0.id==item.id}) {
                        data.collection.cloud[i].protectedName=name
                    }
                    ids.append(item.token)
                    summary.network+=1
                } else {summary.skipped+=1;summary.log(name+" · 需在网易云客户端打开")}
                continue
            }
            if cloudScan && removed.contains(name) {summary.skipped+=1;continue}
            let primary=cloudByName[name]?.id
            if cloudScan,let prev=lookup[name],prev.tune.audioURL(in:mix.media) != nil {
                attachments.append(.init(file:url,id:prev.id.uuidString))
                summary.duplicates+=1;ids.append(prev.id.uuidString);continue
            }
            if cloudScan,let remote=primary,data.collection.suppress.contains("wy-"+remote) {summary.skipped+=1;continue}
            do {
                let forced=link.flatMap{UUID(uuidString:$0)}
                let tombstones=data.collection.deleted.compactMap{$0.file?.tune}
                let item=try await AudioImport.make(url,folder:mix.media,known:records+tombstones,forcedID:forced)
                let existed=data.customMusic?.contains(where:{$0.id==item.id}) ?? false
                let target=link.flatMap{$0.hasPrefix("wy-") ? String($0.dropFirst(3)):nil} ?? primary
                applyFile(item,link:target,lookup:catalog)
                attachments.append(.init(file:url,id:item.id.uuidString,fresh:!existed))
                ids.append(item.id.uuidString)
                if existed {summary.repaired+=1} else {summary.added+=1}
                if (summary.repaired+summary.added)%8==0 {flush()}
            } catch AudioImportIssue.duplicate(let song) {
                if data.collection.deleted.contains(where:{$0.id==song}) {
                    guard !cloudScan else {summary.skipped+=1;continue}
                    restoreSongs([song],fromImport:true)
                    guard !data.collection.deleted.contains(where:{$0.id==song}) else {summary.failed+=1;summary.log(name+" · 未能从最近删除恢复");continue}
                    summary.repaired+=1
                } else {summary.duplicates+=1}
                ids.append(song)
                attachments.append(.init(file:url,id:song))
                if let link=link,link.hasPrefix("wy-") {data.collection.link(String(link.dropFirst(3)),to:song)}
                else if let remote=primary,data.collection.links[remote]==nil {data.collection.link(remote,to:song)}
            } catch is CancellationError {break}
            catch {
                summary.failed+=1
                let reason=(error as? AudioImportIssue)?.errorDescription ?? "格式或权限不支持"
                summary.log(name+" · "+reason)
            }
            await Task.yield()
        }
        if !attachments.isEmpty && !Task.isCancelled {
            importText="正在匹配封面和歌词"
            let snapshot=data.customMusic ?? []
            let result=await AttachmentBatch.install(attachments,roots:urls,scanned:scanned,media:mix.media,
                                                       records:snapshot,shelf:data.collection)
            if !result.improved.isEmpty {
                // Preserve edits made while the import was running.
                for old in snapshot {
                    guard let updated=result.improved[old.id.uuidString],
                          data.customMusic?.contains(old)==true else {continue}
                    applyFile(updated,lookup:catalog)
                }
            }
            summary.covers+=result.covers.count;summary.lyrics+=result.lyrics.count
            summary.localIssues.append(contentsOf:result.issues)
            let checked=Set(attachments.map(\.id))
            summary.allHaveArt=checked.isSubset(of:result.knownCovers)
            summary.allHaveWords=checked.isSubset(of:result.knownLyrics)
            if cloudScan {for detail in result.details {summary.log(detail)}}
            else {online=missingMaterials(attachments,result,summary:&summary)}
            refreshCovers(result.covers)
            if !result.lyrics.isEmpty {
                if result.lyrics.contains(currentTrack.id) {listening.songDetails=false}
                listening.notesRevision &+= 1
            }
        }
        if let group=group {summary.joined=addSongs(ids,to:group,quiet:true)}
        summary.incomplete=Task.isCancelled
        // Import, drop and the sidebar organizer all finish here. Repairs,
        // duplicate scans and online artwork updates must not erase the last batch.
        let additions=attachments.filter(\.fresh).map(\.id).unique
        if !additions.isEmpty {
            data.newSongIDs=additions
            homeCollection = .inbox
        }
        importSummary=summary
        libraryIndex=nil
        selectLocalTrackIfNeeded()
        importing=false;importText=""
        importJob=nil
        flush();mediaSync()
        if !summary.incomplete && !dirty {queueMatches(online)}
        if !dirty {
            toast(String(summary.sentence.prefix(55)),seconds:3)
            if showReport && (summary.failed>0 || summary.skipped>0 || summary.missing>0 || summary.unresolved>0 || summary.incomplete || cloudScan) && panel == .music && listening.dialog==nil {setDialog(.report)}
        }
    }
}
