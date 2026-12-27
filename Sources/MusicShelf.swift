import Foundation
import AppKit

struct DeletedSong:Codable,Equatable,Identifiable {
    let id:String
    var file:LocalRecord?
    var positions:[String:Int]
    var links:[String]
    var removed:Date
}
struct MusicShelf:Codable,Equatable {
    var lists:[AlbumList] = []
    var likes:[String] = []
    var recent:[String] = []
    var queue:[String] = []
    var shuffle = false
    var shuffled:[String] = []
    var cloud:[CatalogSong] = []
    var links:[String:String] = [:] // NetEase ID -> local audio ID
    var deleted:[DeletedSong] = []
    var hidden:[String] = []
    var origin:String?
    var originIDs:[String] = []
    var retiredLists:[String] = []
    var originalLikes:[String] = []
    var suppress:Set<String> = []
    var queueSource:String?
    var delays:[String:Double]?
    var covers:[String:Int]?
    var isValid:Bool {
        guard covers?.values.contains(where:{!(0..<16).contains($0)}) != true,
              Set(lists.map(\.id)).count==lists.count,
              Set(cloud.map(\.id)).count==cloud.count,
              Set(deleted.map(\.id)).count==deleted.count else {return false}
        guard lists.allSatisfy({ !$0.name.isEmpty && $0.name.count<=200 && $0.id.count<100 &&
                    $0.ids.count<200_000 && ($0.source.map(plainDigits) ?? true) &&
                    ($0.expected.map{(0...1_000_000).contains($0)} ?? true) &&
                    ($0.fetched.map{(0...1_000_000).contains($0)} ?? true) }),
              cloud.allSatisfy({plainDigits($0.id) && $0.seconds>=0 && $0.seconds<1_000_000 && $0.title.count<=300}),
              deleted.allSatisfy({ $0.file?.valid != false && ($0.file == nil || $0.file?.id.uuidString==$0.id) }) else {return false}
        return (origin.map(plainDigits) ?? true) && delays?.values.contains(where:{!$0.isFinite || abs($0)>600}) != true
    }
    func resolve(_ key:String)->String {
        guard key.hasPrefix("wy-") else {return key}
        return links[String(key.dropFirst(3))] ?? key
    }
    // A refresh keeps the user's own lists, star changes and manual ordering.
    mutating func absorb(_ input:LocalCatalog) {
        let old=Dictionary(uniqueKeysWithValues:cloud.map{($0.id,$0)})
        var byID=old
        var keys=cloud.map(\.id)
        for var item in input.items {
            if let previous=old[item.id] {
                if item.title.isEmpty {
                    item.title=previous.title;item.artist=previous.artist;item.album=previous.album;item.seconds=previous.seconds
                }
                if item.protectedName == nil {item.protectedName=previous.protectedName}
                if item.fileName == nil {item.fileName=previous.fileName}
            } else {keys.append(item.id)}
            if links[item.id] != nil {
                item.protectedName=nil
                if let saved=old[item.id]?.fileName {item.fileName=saved}
            }
            byID[item.id]=item
        }
        cloud=keys.unique.compactMap{byID[$0]}
        let before=Set(originalLikes)
        let newLikes=input.favorites.ids.filter{!before.contains($0) && !suppress.contains($0)}
        likes=(newLikes+likes).unique
        originalLikes=(originalLikes+input.favorites.ids).unique
        origin=input.favorites.source
        for var list in input.lists where !retiredLists.contains(list.id) {
            let loaded=list.ids.count
            list.ids.removeAll{ suppress.contains($0) }
            if list.ids.count<loaded {list.fetched=loaded}
            if let i=lists.firstIndex(where:{$0.id==list.id}) {
                let previous=lists[i]
                if !previous.edited && list.ids.count>=previous.ids.count {lists[i]=list}
            } else {lists.append(list)}
        }
        originIDs=(originIDs+input.lists.map(\.id)).unique
    }
    mutating func link(_ remote:String,to local:String,source:String?=nil) {
        guard !deleted.contains(where:{$0.id=="wy-"+remote}) else {return}
        links[remote]=local
        if let i=cloud.firstIndex(where:{$0.id==remote}) {
            cloud[i].protectedName=nil
            if let name=source,AudioImport.audioTypes.contains((name as NSString).pathExtension.lowercased()) {
                cloud[i].fileName=name
            }
        }
        suppress.remove("wy-"+remote)
    }
    mutating func match(_ entry:LocalRecord,preferred:String?=nil,lookup:CatalogLookup?=nil) {
        if let explicit=preferred {link(explicit,to:entry.id.uuidString,source:entry.originalName)}
        let matches=lookup?.matches(entry) ?? cloud.filter{TrackMatch.matched(entry,$0)}
        for song in matches where links[song.id]==nil {
            link(song.id,to:entry.id.uuidString,source:entry.originalName)
        }
    }
}

extension LocalRecord {
    var valid:Bool {duration>0 && duration<Double(Int32.max) && (fileType.map{AudioImport.audioTypes.contains($0)} ?? true)}
}
struct RecordCollection:Codable {
    var version=1
    var records:[LocalRecord]
    var shelf:MusicShelf
    var valid:Bool {
        version==1 && Set(records.map(\.id)).count==records.count &&
        records.allSatisfy(\.valid) && shelf.isValid
    }
}
enum ListenSection:Equatable {
    case local, likes, recent, queue, catalog, trash, list(String)
    var key:String {
        switch self {
        case .local:return "local"
        case .likes:return "likes"
        case .recent:return "recent"
        case .queue:return "queue"
        case .catalog:return "catalog"
        case .trash:return "trash"
        case .list(let id):return id
        }
    }
    var standardTitle:String {
        switch self {
        case .local:return "本地可播"
        case .likes:return "我喜欢的音乐"
        case .recent:return "最近播放"
        case .queue:return "播放队列"
        case .catalog:return "全部歌曲"
        case .trash:return "最近删除"
        case .list:return "歌单"
        }
    }
}
enum SongScope:String,CaseIterable {
    case all="全部",room="可播",client="网易云",missing="待补"
    var help:String {
        switch self {
        case .all:return "显示所有歌曲"
        case .room:return "只看本机可直接播放的歌曲"
        case .client:return "本机有 NCM 文件，点「云音乐 ↗」用网易云音乐打开"
        case .missing:return "尚无可用的本机音频，可在歌曲详情里关联文件"
        }
    }
}
enum SongOrder:String,CaseIterable {case manual="歌单顺序",title="歌名", artist="歌手",album="专辑",length="时长",latest="最近添加"}
enum SongStatus:Equatable {case local, system, missing, protected, listed, trash}
struct SongLine:Identifiable,Equatable {
    let id:String
    var title:String
    var artist:String
    var album:String
    var seconds:Double
    var status:SongStatus
    var format:String
    var search:String
    var cloudID:String?
    var added:Date?
    var fromMovie=false
    var canPlay:Bool {status == .local || status == .system}
    var scope:SongScope {canPlay ? .room:(status == .protected ? .client:.missing)}
    var detail:String {
        switch status {
        case .protected:return "网易云"
        case .missing:return "文件缺失"
        case .listed:return "待补"
        case .trash:return "恢复"
        default:return fromMovie ? "MV音轨":format
        }
    }
}
final class MusicIndex {
    var catalog=[String:CatalogSong]()
    var rows=[String:SongLine]()
    var offsets=[String:Int]()
    var local=[String]()
    var pending=[String](),external=[String]()
    var liked=Set<String>()
    var bins=[String:SongLine]()
    var shelf:MusicShelf
    var lists=[String:AlbumList]()
    var playableCount=[String:Int]()
    var cloudCount=[String:Int]()
    var members=[String:[String]]()
    var tracks:[Tune]
    private var spelling=[String:String]()
    private(set) var spellingReady=false
    func acceptSpelling(_ table:[String:String]) {
        spelling=table;spellingReady=true;lastKey=nil;homeKey=nil
    }
    // Cached alongside the normal library results. Accepting new phonetics or
    // replacing the library invalidates the results without a per-frame scan.
    private var homeKey:String?
    private var homeRows=[SongLine]()
    func homeMatches(_ text:String)->[SongLine] {
        let query=SongQuery(text)
        let key=query.key
        guard !key.isEmpty else {return []}
        if key==homeKey {return homeRows}
        let titleKey=key.replacingOccurrences(of:" ",with:"")
        var exact=[SongLine](),prefix=[SongLine](),part=[SongLine](),other=[SongLine]()
        for row in lines(.local,query:text) {
            let title=TrackMatch.key(row.title)
            if title==titleKey {exact.append(row)}
            else if title.hasPrefix(titleKey) {prefix.append(row)}
            else if title.contains(titleKey) {part.append(row)}
            // Library search also indexes filenames and formats (e.g. FLAC).
            // In the quick picker a single letter should only match music metadata.
            else if query.matches(title+" "+TrackMatch.key(row.artist),phonetic:spelling[row.id]) {
                other.append(row)
            }
        }
        homeKey=key
        homeRows=exact+prefix+part+other
        return homeRows
    }
    private var lastKey:String?
    private var lastLines=[SongLine]()
    init(_ data:RoomState,media:URL) {
        shelf=data.collection
        tracks=data.library
        let hidden=Set(shelf.hidden)
        let originals=Dictionary(uniqueKeysWithValues:(data.customMusic ?? []).map{($0.id.uuidString,$0)})
        for (i,track) in tracks.enumerated() {
            offsets[track.id]=i
            // Keep legacy offsets stable without listing a track we do not ship.
            guard !hidden.contains(track.id),
                  track.localID != nil || track.audioURL(in:media) != nil else {continue}
            let status:SongStatus = track.localID == nil ? .system : (track.audioURL(in:media)==nil ? .missing:.local)
            let album=track.album.isEmpty ? (track.localID == nil ? "听屿音乐":""):track.album
            let original=originals[track.id]?.originalName ?? ""
            let mv=AudioImport.otherTypes.contains((original as NSString).pathExtension.lowercased())
            let term=TrackMatch.key(track.title+" "+track.artist+" "+album+" "+track.fileType+" "+original+(mv ? " MV音轨":""))
            rows[track.id]=SongLine(id:track.id,title:track.title,artist:track.artist,album:album,seconds:track.seconds,status:status,
                format:track.fileType.uppercased(),search:term,added:originals[track.id]?.added,fromMovie:mv)
            if status == .missing {pending.append(track.id)} else {local.append(track.id)}
        }
        let downloads=Set(shelf.cloud.contains(where:{$0.protectedName != nil}) ?
            ((try? FileManager.default.contentsOfDirectory(atPath:CloudCatalog.musicFolder.path)) ?? []):[])
        for song in shelf.cloud {
            catalog[song.id]=song
            if shelf.suppress.contains(song.token) {continue}
            let target=shelf.resolve(song.token)
            if var existing=rows[target] {
                if existing.cloudID==nil {existing.cloudID=song.id}
                if existing.album.isEmpty {existing.album=song.album}
                if existing.artist=="本地唱片" && !song.artist.isEmpty {existing.artist=song.artist}
                existing.search+=" "+TrackMatch.key(song.artist+song.album+song.title)
                rows[target]=existing
                continue
            }
            let name=song.title.isEmpty ? "曲目信息待补 · "+song.id:song.title
            let state:SongStatus = song.protectedName.map(downloads.contains) == true ? .protected:.listed
            rows[song.token]=SongLine(id:song.token,title:name,artist:song.artist,album:song.album,seconds:song.seconds,status:state,
                format:state == .protected ? "NCM":"",search:TrackMatch.key(name+" "+song.artist+" "+song.album),cloudID:song.id)
            if state == .protected {external.append(song.token)} else {pending.append(song.token)}
        }
        for file in shelf.deleted {
            if file.id.hasPrefix("wy-"),let row=catalog[String(file.id.dropFirst(3))] {
                let name=row.title.isEmpty ? "曲目信息待补 · "+row.id:row.title
                bins[file.id]=SongLine(id:file.id,title:name,artist:row.artist,album:row.album,seconds:row.seconds,status:.trash,
                    format:"",search:TrackMatch.key(name+row.artist+row.album),cloudID:row.id)
                continue
            }
            guard let t=file.file?.tune ?? Mix.builtins.first(where:{$0.id==file.id}) else {continue}
            bins[file.id]=SongLine(id:file.id,title:t.title,artist:t.artist,album:t.album,seconds:t.seconds,status:.trash,
                format:t.fileType.uppercased(),search:TrackMatch.key(t.title+t.artist+t.album))
        }
        updateMembership()
    }
    // Recent songs, a liked track or a queue change should not re-index
    // hundreds of titles and thousands of characters of metadata.
    func refreshMembership(_ replacement:MusicShelf)->Bool {
        guard shelf.cloud==replacement.cloud,shelf.suppress==replacement.suppress,shelf.links==replacement.links,
              shelf.hidden==replacement.hidden,shelf.deleted==replacement.deleted else {return false}
        let before=shelf
        shelf=replacement
        if before.lists != replacement.lists {updateMembership();return true}
        if before.likes != shelf.likes {
            let ids=resolved(shelf.likes)
            liked=Set(ids)
            changeMembers("likes",ids)
        }
        if before.recent != shelf.recent {changeMembers("recent",resolved(shelf.recent))}
        if before.queue != shelf.queue || before.shuffle != shelf.shuffle || before.shuffled != shelf.shuffled {
            changeMembers("queue",shelf.queue.isEmpty ? local:resolved(shelf.shuffle ? shelf.shuffled:shelf.queue))
        }
        return true
    }
    private func changeMembers(_ key:String,_ ids:[String]) {
        members[key]=ids
        var ready=0,linked=0
        for id in ids {
            if rows[id]?.canPlay==true {ready+=1}
            else if rows[id]?.status == .protected {linked+=1}
        }
        playableCount[key]=ready;cloudCount[key]=linked
        lastKey=nil
    }
    private func updateMembership() {
        lists=[:];members=[:];playableCount=[:];cloudCount=[:];lastKey=nil
        for list in shelf.lists {
            lists[list.id]=list
            members[list.id]=resolved(list.ids)
        }
        members["local"]=local
        members["likes"]=resolved(shelf.likes)
        members["recent"]=resolved(shelf.recent)
        members["queue"]=shelf.queue.isEmpty ? local:resolved(shelf.shuffle ? shelf.shuffled:shelf.queue)
        members["catalog"]=local+external+pending
        members["trash"]=shelf.deleted.map(\.id)
        liked=Set(members["likes"] ?? [])
        for (key,ids) in members {
            var canPlay=0,links=0
            for id in ids {
                if rows[id]?.canPlay==true {canPlay+=1}
                else if rows[id]?.status == .protected {links+=1}
            }
            playableCount[key]=canPlay
            cloudCount[key]=links
        }
    }
    func count(_ page:ListenSection,_ scope:SongScope)->Int {
        let key=page.key
        let all=members[key]?.count ?? 0
        let local=playableCount[key] ?? 0
        let other=cloudCount[key] ?? 0
        switch scope {
        case .all:return all
        case .room:return local
        case .client:return other
        case .missing:return max(0,all-local-other)
        }
    }
    func resolve(_ raw:String)->String {
        let v=shelf.resolve(raw)
        return rows[v] != nil ? v:raw
    }
    func resolved(_ raw:[String])->[String] {
        raw.map(resolve).filter{rows[$0] != nil}.unique
    }
    func idList(_ section:ListenSection)->[String] {members[section.key] ?? []}
    func name(_ section:ListenSection)->String {lists[section.key]?.name ?? section.standardTitle}
    func lines(_ section:ListenSection,query:String="",order:SongOrder = .manual,reverse:Bool=false,scope:SongScope = .all)->[SongLine] {
        let q=SongQuery(query)
        let key=section.key+"|"+order.rawValue+"|"+(reverse ? "r":"n")+scope.rawValue+"|"+q.key
        if lastKey==key {return lastLines}
        let source=section == .trash ? bins:rows
        var list=idList(section).compactMap{source[$0]}
        if scope != .all {list.removeAll{$0.scope != scope}}
        if !q.key.isEmpty {list.removeAll{!q.matches($0,phonetic:spelling[$0.id])}}
        if order != .manual {
            list.sort{ a,b in
                switch order {
                case .length: return a.seconds<b.seconds
                case .latest: return (a.added ?? .distantPast)>(b.added ?? .distantPast)
                default:
                    func sortKey(_ x:SongLine)->String {
                        switch order {
                        case .artist:return x.artist
                        case .album:return x.album
                        default:return x.title
                        }
                    }
                    let x=sortKey(a),y=sortKey(b)
                    return x==y ? a.title.localizedStandardCompare(b.title) == .orderedAscending:x.localizedStandardCompare(y) == .orderedAscending
                }
            }
        }
        if reverse {list.reverse()}
        lastKey=key;lastLines=list
        return list
    }
}
