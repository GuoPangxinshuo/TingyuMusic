import Foundation
import SQLite3

// This module only reads ordinary local music metadata. No credentials,
// audio cache, lyrics, artwork URLs, service calls or authentication.
struct CatalogSong:Codable,Equatable,Identifiable {
    var id:String
    var title:String
    var artist:String
    var album:String
    var seconds:Double
    var protectedName:String?
    var fileName:String?
    var token:String { "wy-" + id }
}
struct AlbumList:Codable,Equatable,Identifiable {
    var id:String = UUID().uuidString
    var name:String
    var ids:[String]
    var source:String? = nil
    var expected:Int? = nil
    var edited:Bool = false
    // Deleting a title locally does not mean the source playlist was incomplete.
    var fetched:Int?
    var downloadedCount:Int {fetched ?? ids.count}
    var partial:Bool {!edited && (expected ?? 0)>downloadedCount}
}
struct LocalCatalog:Codable,Equatable {
    var favorites:AlbumList
    var lists:[AlbumList]
    var items:[CatalogSong]
    var localTrackIDs:[String:String]
}
func plainDigits(_ text:String)->Bool {
    (1...20).contains(text.utf8.count) && text.utf8.allSatisfy { $0>=48 && $0<=57 }
}
extension Array where Element == String {
    var unique:[String] {
        var seen = Set<String>()
        return filter{seen.insert($0).inserted}
    }
}
enum CatalogFailure:Error {
    case unavailable, notMatched, notFound, interrupted
}

private final class LocalMusicDB {
    var db:OpaquePointer?
    init(_ file:URL)throws {
        guard file.isFileURL,FileManager.default.fileExists(atPath:file.path) else {throw CatalogFailure.unavailable}
        guard sqlite3_open_v2(file.path,&db,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX,nil)==SQLITE_OK else {
            sqlite3_close(db);db=nil;throw CatalogFailure.unavailable
        }
        sqlite3_busy_timeout(db,750)
        sqlite3_exec(db,"PRAGMA query_only=ON",nil,nil,nil)
        sqlite3_exec(db,"PRAGMA trusted_schema=OFF",nil,nil,nil)
    }
    deinit {sqlite3_close(db)}
    func read(_ sql:String,bind:[String]=[],each:([String])->Void)throws {
        var stmt:OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK else {throw CatalogFailure.unavailable}
        defer {sqlite3_finalize(stmt)}
        for (n,str) in bind.enumerated() {
            guard sqlite3_bind_text(stmt,Int32(n+1),str,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK else {throw CatalogFailure.unavailable}
        }
        while true {
            if Task.isCancelled {throw CatalogFailure.interrupted}
            let result = sqlite3_step(stmt)
            if result==SQLITE_DONE {return}
            guard result==SQLITE_ROW else {throw CatalogFailure.unavailable}
            var fields=[String]()
            for col in 0..<sqlite3_column_count(stmt) {
                fields.append(sqlite3_column_text(stmt,col).map {String(cString:$0)} ?? "")
            }
            each(fields)
        }
    }
}

enum CloudCatalog {
    typealias Object = [String:Any]
    static var musicFolder:URL {FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/网易云音乐",isDirectory:true)}
    static var database:URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers/com.netease.163music/Data/Documents/storage/sqlite_storage.sqlite3")
    }
    private static func value(_ object:Any?)->String {
        if let num=object as? NSNumber {return num.stringValue}
        return object as? String ?? ""
    }
    private static func dict(_ raw:String)->Object {
        (try? JSONSerialization.jsonObject(with:Data(raw.utf8))) as? Object ?? [:]
    }
    private static func tracks(_ raw:Object)->[String] {
        let list = (raw["trackIds"] as? [Any]) ?? []
        return list.map{ value(($0 as? Object)?["id"] ?? $0) }.filter(plainDigits).unique
    }
    private static func song(_ raw:Object)->CatalogSong? {
        let id=value(raw["id"])
        let title=value(raw["name"])
        guard plainDigits(id), !title.isEmpty else {return nil}
        let people=(raw["artists"] ?? raw["ar"]) as? [Object] ?? []
        let album=(raw["album"] ?? raw["al"]) as? Object ?? [:]
        let ms=(raw["duration"] ?? raw["dt"]) as? NSNumber
        let artist=people.map {value($0["name"])}.filter{!$0.isEmpty}.joined(separator:" / ")
        return CatalogSong(id:id,title:String(title.prefix(240)),artist:String(artist.prefix(220)),album:String(value(album["name"]).prefix(240)),seconds:min(864000,max(0,(ms?.doubleValue ?? 0)/1000)))
    }
    // Resolve only the track numbers actually seen in the chosen folder.
    // This works without importing playlists or making a network request.
    static func attachmentTracks(_ numbers:Set<String>,from file:URL=database)->[CatalogSong] {
        let ids=numbers.filter(plainDigits).sorted()
        guard !ids.isEmpty,let db=try? LocalMusicDB(file) else {return []}
        var tracks=[String:CatalogSong]()
        for start in stride(from:0,to:ids.count,by:300) {
            let page=Array(ids[start..<min(ids.count,start+300)])
            let slots=Array(repeating:"?",count:page.count).joined(separator:",")
            try? db.read("SELECT jsonStr FROM dbTrack WHERE id IN ("+slots+")",bind:page) {row in
                if let item=song(dict(row[0])),numbers.contains(item.id) {tracks[item.id]=item}
            }
            if Task.isCancelled {return []}
        }
        try? db.read("SELECT json_extract(jsonStr,'$.trackId'), newRelativePath FROM offlineTrack WHERE type='track' AND json_valid(jsonStr) AND newRelativePath IS NOT NULL") {row in
            let id=row[0],name=(row[1] as NSString).lastPathComponent
            guard numbers.contains(id),!name.isEmpty else {return}
            var entry=tracks[id] ?? CatalogSong(id:id,title:"",artist:"",album:"",seconds:0)
            if (name as NSString).pathExtension.lowercased()=="ncm" {entry.protectedName=name}
            else {entry.fileName=name}
            tracks[id]=entry
        }
        return Array(tracks.values)
    }
    static func read(from file:URL = database,preferred:String? = nil)throws->LocalCatalog {
        let db=try LocalMusicDB(file)
        var indexes=[String:[String]]()
        try db.read("SELECT id, jsonStr FROM playlistTrackIds") {row in
            if plainDigits(row[0]) {indexes[row[0]]=tracks(dict(row[1]))}
        }
        var downloaded=[String:String]()
        var localTrackIDs=[String:String]()
        var favorites=Set<String>()
        try db.read("SELECT json_extract(jsonStr,'$.trackId'), newRelativePath, state FROM offlineTrack WHERE type='track' AND json_valid(jsonStr)") { row in
            let id=row[0]
            guard plainDigits(id) else {return}
            favorites.insert(id)
            if row[2]=="4" && !row[1].isEmpty {
                let file=(row[1] as NSString).lastPathComponent
                if !file.isEmpty && !file.hasSuffix(".tmp") {
                    downloaded[id]=file;localTrackIDs[file]=id
                }
            }
        }
        // Require a strong overlap with the offline list. Never treat other
        // people's visited playlists as the user's own collection.
        let likely=indexes.map{($0.key,Set($0.value).intersection(favorites).count)}.sorted{$0.1>$1.1}
        let first:String
        if let chosen=preferred,plainDigits(chosen),indexes[chosen] != nil {first=chosen}
        else if let best=likely.first,best.1>=3,best.1>(likely.dropFirst().first?.1 ?? 0) {first=best.0}
        else {throw CatalogFailure.notMatched}
        var active=[Object]()
        let summary="""
        SELECT json_extract(jsonStr,'$.cache') FROM requestCache
        WHERE id LIKE '%user/playlist%' AND instr(jsonStr,?)>0 AND json_valid(jsonStr)
        ORDER BY rowid DESC LIMIT 12
        """
        try db.read(summary,bind:[first]) {row in
            guard active.isEmpty,let list=dict(row[0])["playlist"] as? [Object],let top=list.first,
                  value(top["id"])==first,(top["specialType"] as? Int)==5 else {return}
            active=list
        }
        guard !active.isEmpty else {throw CatalogFailure.notFound}
        var sheets=[AlbumList](), order=[String](), known=[String:CatalogSong]()
        let needed=active.compactMap {row->String? in
            let id=value(row["id"])
            guard plainDigits(id) else {return nil}
            let count=(row["trackCount"] as? Int) ?? 0
            return (indexes[id]?.count ?? 0) < count ? id:nil
        }
        // A subscribed playlist may only have a cached summary and track IDs.
        // Only consider summaries for the current user's listed playlists.
        if !needed.isEmpty {
            let terms=Array(repeating:"instr(jsonStr,?)>0",count:min(128,needed.count)).joined(separator:" OR ")
            let details="SELECT json_extract(jsonStr,'$.cache') FROM requestCache WHERE id LIKE '%playlist%detail%' AND ("+terms+") AND json_valid(jsonStr) ORDER BY rowid DESC"
            var covered=Set<String>()
            try db.read(details,bind:Array(needed.prefix(128))) {row in
                guard let entity=dict(row[0])["playlist"] as? Object else {return}
                let id=value(entity["id"])
                guard needed.contains(id),covered.insert(id).inserted else {return}
                let ids=tracks(entity)
                if indexes[id]==nil || ids.count>(indexes[id]?.count ?? 0) {indexes[id]=ids}
                for data in entity["tracks"] as? [Object] ?? [] {
                    if let item=song(data) {known[item.id]=item}
                }
            }
        }
        var listIDs=Set<String>()
        for row in active {
            let id=value(row["id"])
            guard plainDigits(id),listIDs.insert(id).inserted else {continue}
            let keys=indexes[id] ?? []
            let title=(id==first ? "我喜欢的音乐":String(value(row["name"]).prefix(140)))
            guard !title.isEmpty else {continue}
            let count=max(keys.count,(row["trackCount"] as? Int) ?? 0)
            sheets.append(AlbumList(id:"list-"+id,name:title,ids:keys.map{"wy-"+$0},source:id,expected:count))
            order.append(contentsOf:keys)
        }
        guard !sheets.isEmpty,sheets[0].source==first else {throw CatalogFailure.notMatched}
        order=order.unique
        for offset in stride(from:0,to:order.count,by:300) {
            let slice=Array(order[offset..<min(order.count,offset+300)])
            let slots=Array(repeating:"?",count:slice.count).joined(separator:",")
            try db.read("SELECT jsonStr FROM dbTrack WHERE id IN ("+slots+")",bind:slice) { row in
                if let item=song(dict(row[0])) {known[item.id]=item}
            }
        }
        var entries=[CatalogSong]()
        for id in order {
            var item=known[id] ?? CatalogSong(id:id,title:"",artist:"",album:"",seconds:0)
            if let raw=downloaded[id] {
                if (raw as NSString).pathExtension.lowercased()=="ncm" {item.protectedName=raw}
                else {item.fileName=raw}
            }
            entries.append(item)
        }
        let liked=sheets.removeFirst()
        return LocalCatalog(favorites:liked,lists:sheets,items:entries,localTrackIDs:localTrackIDs)
    }
}
