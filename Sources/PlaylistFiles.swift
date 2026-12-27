import Foundation
import AppKit
import UniformTypeIdentifiers

struct PortableList:Codable {
    struct Entry:Codable {
        let title:String
        let artist:String
        let album:String
        let duration:Double
        let cloudID:String?
        let filename:String?
    }
    var version=1
    var name:String
    var tracks:[Entry]
    var artwork:Int?
}
extension Home {
    func portableList(_ section:ListenSection)->PortableList {
        let index=library
        let originals=Dictionary(uniqueKeysWithValues:(data.customMusic ?? []).map{($0.id.uuidString,$0.originalName)})
        let tracks=index.idList(section).compactMap {id->PortableList.Entry? in
            guard let t=index.rows[id] else {return nil}
            return PortableList.Entry(title:t.title,artist:t.artist,album:t.album,duration:t.seconds,cloudID:t.cloudID,filename:originals[id] ?? nil)
        }
        return PortableList(name:index.name(section),tracks:tracks,artwork:index.coverNumber(section.key))
    }
    func exportPlaylist(_ section:ListenSection) {
        let list=portableList(section)
        let base=String(list.name.replacingOccurrences(of:"/",with:"-").prefix(60))
        let picker=NSSavePanel()
        picker.isExtensionHidden=false;picker.canCreateDirectories=true
        picker.title="导出歌单"
        picker.message="保存封面样式、歌曲信息与顺序，音乐文件保留在本机。"
        picker.nameFieldStringValue=base+".aflist"
        if let type=UTType(filenameExtension:"aflist") {picker.allowedContentTypes=[type]}
        guard let w=scene?.window else {return}
        picker.beginSheetModal(for:w){[weak self] result in
            guard result == .OK,let url=picker.url else {return}
            do {try JSONEncoder().encode(list).write(to:url,options:.atomic);self?.toast("已导出 \(list.tracks.count) 首歌的歌单")}
            catch {self?.toast("导出歌单失败，请检查权限")}
        }
    }
    private func receiveList(_ url:URL)throws->PortableList {
        guard url.isFileURL,(try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)<16_777_216 else {throw SaveProblem.invalid}
        let raw=try Data(contentsOf:url)
        if url.pathExtension.lowercased()=="aflist" {
            let list=try JSONDecoder().decode(PortableList.self,from:raw)
            guard list.version==1,list.tracks.count<=50_000 else {throw SaveProblem.invalid}
            return list
        }
        guard let text=String(data:raw,encoding:.utf8) else {throw SaveProblem.invalid}
        var tracks=[PortableList.Entry](),label=""
        for line in text.components(separatedBy:.newlines) {
            let s=line.trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{feff}")))
            if s.isEmpty {continue}
            if s.hasPrefix("#EXTINF:") {label=String(s.split(separator:",",maxSplits:1).dropFirst().first ?? "");continue}
            if s.hasPrefix("#") {continue}
            defer {label=""}
            // Playlist lines are names for lookup only. Never open a path or URL from a list.
            if s.contains("://") && !s.lowercased().hasPrefix("file://") {continue}
            let filename=(s.replacingOccurrences(of:"\\",with:"/") as NSString).lastPathComponent
            let file=filename.removingPercentEncoding ?? filename
            let parts=AudioImport.parts(label.isEmpty ? (file as NSString).deletingPathExtension:label)
            tracks.append(.init(title:parts.title,artist:parts.artist,album:"",duration:0,cloudID:nil,filename:file))
            if tracks.count>50_000 {throw SaveProblem.invalid}
        }
        guard !tracks.isEmpty else {throw SaveProblem.invalid}
        return PortableList(name:url.deletingPathExtension().lastPathComponent,tracks:tracks)
    }
    func importPlaylist(_ url:URL)throws->(count:Int,missing:Int) {
        let list=try receiveList(url)
        let index=library
        let candidates=index.idList(.catalog).compactMap{index.rows[$0]}
        let byTitle=Dictionary(grouping:candidates,by:{TrackMatch.key($0.title)})
        let byName=Dictionary(grouping:(data.customMusic ?? []),by:{$0.originalName ?? ""})
        var missing=0
        var tracks=[String]()
        for entry in list.tracks {
            if let key=entry.cloudID,plainDigits(key),let song=index.rows[index.resolve("wy-"+key)] {
                tracks.append(song.id);continue
            }
            if let file=entry.filename,!file.isEmpty,let items=byName[file],items.count==1 {
                tracks.append(items[0].id.uuidString);continue
            }
            let pool=(byTitle[TrackMatch.key(entry.title)] ?? []).filter{item in
                (entry.artist.isEmpty || TrackMatch.equal(entry.title,entry.artist,item.title,item.artist)) &&
                (entry.duration==0 || abs(item.seconds-entry.duration)<2)
            }
            if let t=pool.first, pool.count==1 || !entry.artist.isEmpty {tracks.append(t.id)}
            else {missing+=1}
        }
        let original=Self.cleanListName(list.name)
        let base=String((original.isEmpty ? "新歌单":original).prefix(40))
        var name=base,n=2
        while !validListName(name) {name=base+" \(n)";n+=1}
        guard let id=createList(name,with:tracks,show:false) else {throw SaveProblem.invalid}
        if let art=list.artwork,(0..<16).contains(art) {changeCover(id,to:art)}
        return (tracks.unique.count,missing)
    }
}
