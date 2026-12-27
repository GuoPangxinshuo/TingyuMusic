import Foundation
import AppKit

extension Home {
    static func cleanListName(_ name:String)->String {
        String(name.components(separatedBy:.newlines).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines).prefix(50))
    }
    func validListName(_ text:String,except id:String?=nil)->Bool {
        let name=Self.cleanListName(text)
        guard !name.isEmpty else {return false}
        return !data.collection.lists.contains{$0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame}
    }
    @discardableResult func createList(_ name:String,with ids:[String]=[],show:Bool=true)->String? {
        guard validListName(name) else {toast("请输入一个还没用过的歌单名");return nil}
        var shelf=data.collection
        let tracks=library.resolved(ids)
        let list=AlbumList(name:Self.cleanListName(name),ids:tracks)
        shelf.lists.insert(list,at:0)
        data.collection=shelf
        if show {go(.list(list.id))} else {setDialog(nil)}
        return list.id
    }
    func renameList(_ id:String,to text:String) {
        var shelf=data.collection
        guard let i=shelf.lists.firstIndex(where:{$0.id==id}),validListName(text,except:id) else {return}
        shelf.lists[i].name=Self.cleanListName(text)
        shelf.lists[i].edited=true
        data.collection=shelf;setDialog(nil)
    }
    func changeCover(_ key:String,to number:Int?) {
        guard library.members[key] != nil,number.map({(0..<16).contains($0)}) ?? true else {return}
        var shelf=data.collection
        var choices=shelf.covers ?? [:]
        choices[key]=number
        shelf.covers=choices.isEmpty ? nil:choices
        data.collection=shelf
        setDialog(nil)
    }
    func deleteList(_ id:String) {
        var shelf=data.collection
        guard let i=shelf.lists.firstIndex(where:{$0.id==id}) else {return}
        let gone=shelf.lists.remove(at:i)
        shelf.covers?.removeValue(forKey:id)
        if gone.source != nil {shelf.retiredLists.append(id)}
        if shelf.queueSource==id {shelf.queueSource=nil}
        data.collection=shelf
        if listening.page.key==id {go(.local)} else {setDialog(nil)}
        toast("已删除歌单，歌曲仍保留在音乐库")
    }
    @discardableResult func addSongs(_ ids:[String],to listID:String,quiet:Bool=false)->Int {
        let index=library
        let new=index.resolved(ids)
        let current=Set(index.members[listID] ?? [])
        let added=new.filter{!current.contains($0)}
        var shelf=data.collection
        if listID=="likes" {shelf.likes=added+shelf.likes}
        else if let idx=shelf.lists.firstIndex(where:{$0.id==listID}) {
            shelf.lists[idx].ids+=added
            if !added.isEmpty {shelf.lists[idx].edited=true}
        } else {return 0}
        if !added.isEmpty {data.collection=shelf}
        if !quiet {
            setDialog(nil);clearSelection()
            toast(added.isEmpty ? "所选歌曲已在歌单里":"已加入 \(added.count) 首歌")
        }
        return added.count
    }
    func detach(_ ids:[String],from section:ListenSection) {
        let index=library
        var shelf=data.collection
        let excluded=Set(ids)
        func remove(_ raw:String)->Bool {excluded.contains(index.resolve(raw))}
        switch section {
        case .likes:shelf.likes.removeAll(where:remove)
        case .recent:shelf.recent.removeAll(where:remove)
        case .queue:removeFromQueue(ids);return
        case .list(let key):
            if let i=shelf.lists.firstIndex(where:{$0.id==key}) {
                shelf.lists[i].ids.removeAll(where:remove);shelf.lists[i].edited=true
            }
        default:return
        }
        data.collection=shelf;clearSelection()
        toast("已移出当前列表，音乐库保留原曲")
    }
    func moveSong(_ key:String,step:Int) {
        guard permitsReorder else {return}
        let ids=library.idList(listening.page)
        guard let old=ids.firstIndex(of:key),ids.indices.contains(old+step) else {return}
        arrangeSongs([key],before:old+step+(step>0 ? 1:0))
    }
    // An insertion point is a gap in the original sequence. Subtracting
    // the selected rows above it works for single and disjoint selections.
    @discardableResult func arrangeSongs(_ selected:[String],before gap:Int)->Bool {
        guard canArrangeSongs,!selected.isEmpty else {return false}
        let section=listening.page
        let previous=library.idList(section)
        guard (0...previous.count).contains(gap) else {return false}
        let moving=Set(selected)
        let keys=previous.filter{moving.contains($0)}
        guard let key=keys.first,keys.count==moving.count else {return false}
        var ids=previous.filter{!moving.contains($0)}
        let place=previous.prefix(gap).filter{!moving.contains($0)}.count
        ids.insert(contentsOf:keys,at:place)
        guard ids != previous else {return false}
        var shelf=data.collection
        switch section {
        case .list(let id):
            guard let i=shelf.lists.firstIndex(where:{$0.id==id}) else {return false}
            shelf.lists[i].ids=ids;shelf.lists[i].edited=true
        case .likes:shelf.likes=ids
        case .queue:
            if shelf.shuffle {shelf.shuffled=ids} else {shelf.queue=ids}
            shelf.queueSource=nil
        default:return false
        }
        data.collection=shelf
        if listening.selecting {clearSelection()}
        listening.location=key;listening.scroll &+= 1
        return true
    }
    func updateSong(_ id:String,title:String,artist:String,album:String) {
        let name=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,let i=data.customMusic?.firstIndex(where:{$0.id.uuidString==id}) else {return}
        var next=data
        next.customMusic?[i].title=String(name.prefix(240))
        next.customMusic?[i].artist=artist.isEmpty ? nil:String(artist.prefix(220))
        next.customMusic?[i].album=album.isEmpty ? nil:String(album.prefix(240))
        data=next;setDialog(nil);iconUpdate()
    }
    func removeMusic(_ record:LocalRecord) {deleteSongs([record.id.uuidString])}
    private func moveRecord(_ track:Tune,toArchive:Bool)throws {
        guard track.localID != nil else {return}
        let live=track.url(in:mix.media), archive=track.archived(in:mix.media)
        let from=toArchive ? live:archive,to=toArchive ? archive:live
        let fm=FileManager.default
        guard fm.fileExists(atPath:from.path) else {return}
        try fm.createDirectory(at:to.deletingLastPathComponent(),withIntermediateDirectories:true)
        try fm.moveItem(at:from,to:to)
    }
    func deleteSongs(_ raw:[String]) {
        guard !importing else {toast("导入完成后再删除歌曲");return}
        let index=library
        let ids=raw.unique.filter{index.rows[$0] != nil}
        guard !ids.isEmpty else {return}
        let old=currentTrack.id
        var next=data,shelf=data.collection,failed=0
        let all=Dictionary(uniqueKeysWithValues:(next.customMusic ?? []).map{($0.id.uuidString,$0)})
        // Positions count all tracks, including earlier deletions that have
        // not yet been restored. This lets a batch be restored one by one in
        // any order without reversing the original playlist.
        let wanted=Set(ids)
        var positions=[String:[String:Int]]()
        for name in ["likes"]+shelf.lists.map(\.id) {
            let gaps=shelf.deleted.compactMap{$0.positions[name]}.sorted()
            var indexOfGap=0,position=0
            for song in index.members[name] ?? [] {
                while indexOfGap<gaps.count && gaps[indexOfGap]<=position {
                    position+=1;indexOfGap+=1
                }
                if wanted.contains(song) {positions[song,default:[:]][name]=position}
                position+=1
            }
        }
        let linkedByKey=Dictionary(grouping:shelf.links.keys,by:{shelf.links[$0] ?? ""})
        var removed=Set<String>(),trash=[DeletedSong]()
        for key in ids {
            guard !shelf.hidden.contains(key) else {continue}
            if let file=all[key] {
                do {try moveRecord(file.tune,toArchive:true)} catch {failed+=1;continue}
            } else if key.hasPrefix("wy-") {shelf.suppress.insert(key)}
            else {shelf.hidden.append(key)}
            let slots=positions[key] ?? [:]
            let links=linkedByKey[key] ?? []
            for link in links {
                shelf.links.removeValue(forKey:link);shelf.suppress.insert("wy-"+link)
            }
            trash.append(DeletedSong(id:key,file:all[key],positions:slots,links:links,removed:Date()))
            removed.insert(key)
        }
        guard !removed.isEmpty else {toast("无法删除，请检查音乐库文件夹权限");return}
        shelf.deleted=trash+shelf.deleted.filter{!removed.contains($0.id)}
        func erase(_ id:String)->Bool {removed.contains(index.resolve(id))}
        shelf.likes.removeAll(where:erase);shelf.queue.removeAll(where:erase)
        shelf.recent.removeAll(where:erase);shelf.shuffled.removeAll(where:erase)
        for i in shelf.lists.indices {
            let original=shelf.lists[i].ids.count
            shelf.lists[i].ids.removeAll(where:erase)
            if shelf.lists[i].source != nil && shelf.lists[i].ids.count<original && shelf.lists[i].fetched==nil {
                shelf.lists[i].fetched=original
            }
        }
        next.customMusic?.removeAll{removed.contains($0.id.uuidString)}
        if removed.contains(old) {
            cancelOpening();mix.reset();playing=false
            next.track=next.library.firstIndex(where:{!shelf.hidden.contains($0.id)}) ?? 0
            next.savedSeconds=nil
        } else {next.track=next.library.firstIndex(where:{$0.id==old}) ?? 0}
        next.collection=shelf;data=next
        flush();mediaSync()
        setDialog(nil);clearSelection()
        if !dirty {toast("已放入最近删除 \(removed.count) 首"+(failed>0 ? "，\(failed) 首未移动":""))}
    }
    func restoreSong(_ id:String) {restoreSongs([id])}
    func restoreSongs(_ keys:[String],fromImport:Bool=false) {
        guard !importing || fromImport else {toast("导入完成后再恢复");return}
        var next=data,shelf=next.collection
        let wanted=Set(keys)
        var revived=[DeletedSong]()
        for entry in shelf.deleted where wanted.contains(entry.id) {
            if let file=entry.file {
                let tune=file.tune
                do {
                    if !FileManager.default.fileExists(atPath:tune.url(in:mix.media).path) {
                        try moveRecord(tune,toArchive:false)
                    }
                    guard tune.audioURL(in:mix.media) != nil else {continue}
                } catch {continue}
                if next.customMusic==nil {next.customMusic=[]}
                if !(next.customMusic?.contains(where:{$0.id==file.id}) ?? false) {next.customMusic?.append(file)}
            } else if entry.id.hasPrefix("wy-") {
                shelf.suppress.remove(entry.id)
                let id=String(entry.id.dropFirst(3))
                if let song=library.catalog[id],let found=next.customMusic?.first(where:{TrackMatch.matched($0,song)}) {
                    shelf.links[id]=found.id.uuidString
                }
            } else {shelf.hidden.removeAll{$0==entry.id}}
            for link in entry.links {
                shelf.suppress.remove("wy-"+link)
                if shelf.links[link]==nil {shelf.links[link]=entry.id}
            }
            revived.append(entry)
        }
        let recovered=Set(revived.map(\.id))
        shelf.deleted.removeAll{recovered.contains($0.id)}
        func restoring(_ original:[String],_ name:String)->[String] {
            var items=original
            let slots=revived.compactMap{ e->(Int,String)? in
                guard let pos=e.positions[name] else {return nil}
                return (pos,e.id)
            }.sorted{$0.0<$1.0}
            let gaps=shelf.deleted.compactMap{$0.positions[name]}.sorted()
            var skipped=0,inserted=Set(items)
            for (position,song) in slots where inserted.insert(song).inserted {
                while skipped<gaps.count && gaps[skipped]<position {skipped+=1}
                let positionNow=max(0,position)-skipped
                items.insert(song,at:max(0,min(items.count,positionNow)))
            }
            return items
        }
        shelf.likes=restoring(shelf.likes,"likes")
        for i in shelf.lists.indices {shelf.lists[i].ids=restoring(shelf.lists[i].ids,shelf.lists[i].id)}
        next.collection=shelf;data=next
        if fromImport {return}
        if listening.page == .trash && shelf.deleted.isEmpty {go(.local,locate:revived.first?.id)}
        setDialog(nil);clearSelection();flush();mediaSync()
        if !dirty {toast(recovered.isEmpty ? "本机缺少音频副本，请重新导入":"已恢复 \(recovered.count) 首及原歌单位置")}
    }
    // Only archived UUID-named copies are eligible. Never remove the original,
    // anything from the bundle, a live record or a download owned by another app.
    func recycleCopies(_ ids:[String]) {
        guard !importing else {toast("导入结束后再清理");return}
        let wanted=Set(ids)
        var next=data.collection
        let fm=FileManager.default
        let live=Set((data.customMusic ?? []).map{$0.id})
        var moved=Set<String>(),failed=0
        for entry in next.deleted where wanted.contains(entry.id) {
            guard let file=entry.file,entry.id==file.id.uuidString,!live.contains(file.id),file.valid else {continue}
            let archive=file.tune.archived(in:mix.media)
            let expected=mix.media.resolvingSymlinksInPath().appendingPathComponent("已移除",isDirectory:true)
            guard archive.resolvingSymlinksInPath().deletingLastPathComponent().path==expected.path else {failed+=1;continue}
            if fm.fileExists(atPath:archive.path) {
                guard SongNotes.regular(archive,Int.max) else {failed+=1;continue}
                do {
                    #if TEST_ROOM
                    if runQA {
                        let bin=folder.appendingPathComponent("temporary-test-trash",isDirectory:true)
                        try fm.createDirectory(at:bin,withIntermediateDirectories:true)
                        try fm.moveItem(at:archive,to:bin.appendingPathComponent(archive.lastPathComponent))
                    } else {try fm.trashItem(at:archive,resultingItemURL:nil)}
                    #else
                    try fm.trashItem(at:archive,resultingItemURL:nil)
                    #endif
                } catch {failed+=1;continue}
            } else if fm.fileExists(atPath:file.tune.url(in:mix.media).path) {failed+=1;continue}
            moved.insert(entry.id);next.delays?.removeValue(forKey:entry.id)
        }
        // A purged copy leaves no reserved slot. Close its gap in every
        // affected list, even when the next archived song is restored later.
        var closed=[String:[Int]]()
        for entry in next.deleted where moved.contains(entry.id) {
            for (name,index) in entry.positions {closed[name,default:[]].append(index)}
        }
        next.deleted.removeAll{moved.contains($0.id)}
        closed=closed.mapValues{$0.sorted()}
        for i in next.deleted.indices {
            for (name,index) in next.deleted[i].positions {
                guard let slots=closed[name] else {continue}
                var lower=0,upper=slots.count
                while lower<upper {
                    let mid=lower+(upper-lower)/2
                    if slots[mid]<index {lower=mid+1} else {upper=mid}
                }
                next.deleted[i].positions[name]=max(0,index-lower)
            }
        }
        if !moved.isEmpty,let marks=data.passages {
            let left=marks.filter{!moved.contains($0.track)}
            data.passages=left.isEmpty ? nil:left
        }
        data.collection=next;flush()
        if listening.page == .trash && next.deleted.isEmpty {go(.local)}
        else {clearSelection();setDialog(nil)}
        if !dirty {toast("已清理 \(moved.count) 份导入副本"+(failed>0 ? "，\(failed) 份未移动":""))}
    }
    func openNetEase(_ id:String) {
        guard let row=library.rows[id],let key=row.cloudID,plainDigits(key) else {return}
        if row.status == .protected {
            guard let name=library.catalog[key]?.protectedName,let url=Self.netEaseFile(name,root:CloudCatalog.musicFolder) else {
                libraryIndex=nil
                toast("原来的 NCM 文件已移动，请更新本地音乐");return
            }
            guard let client=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.netease.163music") else {
                toast("请先在这台 Mac 上安装网易云音乐");return
            }
            if playing || opening {togglePlay()}
            NSWorkspace.shared.open([url],withApplicationAt:client,configuration:NSWorkspace.OpenConfiguration()){[weak self] _,error in
                if error != nil { DispatchQueue.main.async { self?.toast("网易云音乐未能打开该文件") } }
            }
            return
        }
        openNetEasePage(key,playlist:false)
    }
    static func netEaseFile(_ name:String,root:URL)->URL? {
        guard name==(name as NSString).lastPathComponent,(name as NSString).pathExtension.lowercased()=="ncm",
              !name.contains("/"),!name.contains("\\") else {return nil}
        let url=root.appendingPathComponent(name)
        guard (try? url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) == false, url.resolvingSymlinksInPath().deletingLastPathComponent().path==root.resolvingSymlinksInPath().path,
              (try? url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile)==true else {return nil}
        return url
    }
    func openNetEasePage(_ number:String,playlist:Bool) {
        guard plainDigits(number) else {return}
        let page=playlist ? "playlist":"song"
        guard let url=URL(string:"https://music.163.com/"+page+"?id="+number) else {return}
        if !NSWorkspace.shared.open(url) {toast("未能打开网易云页面")}
    }
}


extension Home {
    func requestRemove(_ ids:[String]) {
        guard !ids.isEmpty else {return}
        switch listening.page {
        case .local:setDialog(.deleteSongs(ids))
        case .trash:restoreSongs(ids)
        case .catalog:setDialog(.deleteSongs(ids))
        default:detach(ids,from:listening.page)
        }
    }
    func returnFromMusic() {
        if listening.dialog != nil {setDialog(nil)}
        else if listening.choosingScene {chooseScene(false)}
        else if listening.panorama {showPanorama(false)}
        else if listening.studio {closeStudio()}
        else if listening.showingPlayer {showPlayer(false)}
        else if listening.selecting {clearSelection()}
        else if !listening.query.isEmpty {listening.query=""}
        else {open(nil)}
    }
    func searchSongs() {
        if panel == .music,listening.studio,listening.studioPage == .words {listening.search &+= 1;return}
        if panel != .music {open(.music)}
        if listening.showingPlayer {showPlayer(false)}
        if listening.dialog==nil {listening.search &+= 1}
    }
}
