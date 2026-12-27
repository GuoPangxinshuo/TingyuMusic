import Foundation

struct ArtistHit: Identifiable, Hashable {
    let id: Int
    let name: String
    let image: URL?
    var aliases: [String] = []
    var songCount = 0
    var albumCount = 0
    var url: URL {ArtistCatalog.link("artist",id)}
}

struct ArtistTrack: Identifiable, Hashable {
    let id: Int
    let title: String
    let album: String
    let image: URL?
    var url: URL {ArtistCatalog.link("song",id)}
}

struct ArtistAlbum: Identifiable, Hashable {
    let id: Int
    let title: String
    let year: String
    let image: URL?
    var url: URL {ArtistCatalog.link("album",id)}
}

struct ArtistProfile {
    let artist: ArtistHit
    let bio: String
    let songs: [ArtistTrack]
    let albums: [ArtistAlbum]
    let alternatives: [ArtistHit]
    var partial = false
}

// Anonymous public metadata only. Use the same ephemeral, size-limited
// transport as online artwork, and send only the single chosen artist name.
actor ArtistCatalog {
    static let shared=ArtistCatalog()
    typealias Object=[String:Any]
    struct ChoiceRequired: LocalizedError {
        let candidates:[ArtistHit]
        var errorDescription:String? {"有多个可能的歌手，请选择"}
    }
    struct Failure: LocalizedError {
        let note:String
        var errorDescription:String? {note}
    }

    private let fetch:OnlineCatalog.Get
    init(fetch:@escaping OnlineCatalog.Get = OnlineCatalog().fetch) {self.fetch=fetch}
    private var names=[String:(expires:Date,hits:[ArtistHit])]()
    private var profiles=[Int:(expires:Date,profile:ArtistProfile)]()

    static func allowed(_ url:URL)->Bool {
        guard url.scheme=="https",url.host?.lowercased()=="music.163.com",
              url.user==nil,url.password==nil,url.port==nil,url.fragment==nil else {return false}
        if ["/api/artist/top/song","/api/artist/introduction"].contains(url.path) {return true}
        let prefix="/api/artist/albums/"
        guard url.path.hasPrefix(prefix),let id=Int(url.path.dropFirst(prefix.count)),id>0 else {return false}
        return url.path==prefix+String(id)
    }
    fileprivate static func link(_ type:String,_ id:Int)->URL {
        URL(string:"https://music.163.com/#/\(type)?id=\(id)")!
    }
    private static func encoded(_ items:[(String,String)])->String {
        var parts=URLComponents()
        parts.queryItems=items.map{URLQueryItem(name:$0.0,value:$0.1)}
        return (parts.percentEncodedQuery ?? "").replacingOccurrences(of:"+",with:"%2B")
    }
    static func searchURL(_ name:String)->URL {
        let query=encoded([("s",String(name.prefix(128))),("type","100")])
        return URL(string:"https://music.163.com/#/search/m/?"+query) ?? URL(string:"https://music.163.com/")!
    }

    private static func clean(_ any:Any?,limit:Int=150)->String {
        guard let value=any as? String else {return ""}
        return value.prefix(limit).split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
    }
    private static func number(_ any:Any?)->Int {
        if let n=any as? NSNumber {return max(0,Int(n.stringValue) ?? 0)}
        if let s=any as? String {return max(0,Int(s) ?? 0)}
        return 0
    }
    private static func image(_ row:Object)->URL? {
        for field in ["picUrl","img1v1Url"] {
            if let raw=row[field] as? String,let photo=OnlineCatalog.picture(raw) {return photo}
        }
        return nil
    }
    private static func json(_ data:Data)throws->Object {
        guard data.count<=2*1024*1024,let row=try? JSONSerialization.jsonObject(with:data) as? Object else {
            throw LookupIssue.invalid
        }
        let code=number(row["code"])
        if code==403 || code==429 {throw LookupIssue.busy}
        guard code==200 else {throw LookupIssue.invalid}
        return row
    }
    static func hits(_ data:Data)throws->[ArtistHit] {
        let root=try json(data)
        let result=root["result"] as? Object
        let items=result?["artists"] as? [Object] ?? []
        var seen=Set<Int>()
        return items.prefix(12).compactMap {row in
            let id=number(row["id"]),name=clean(row["name"])
            guard id>0,!name.isEmpty,seen.insert(id).inserted else {return nil}
            var aliases=(row["alias"] as? [String] ?? [])+(row["alia"] as? [String] ?? [])
            if let trans=row["trans"] as? String {aliases.append(trans)}
            return ArtistHit(id:id,name:name,image:image(row),aliases:aliases.prefix(20).map{clean($0)},
                songCount:number(row["musicSize"]),albumCount:number(row["albumSize"]))
        }
    }

    static func shortlist(_ hits:[ArtistHit],name:String)->[ArtistHit] {
        let exact=hits.filter{$0.name.caseInsensitiveCompare(name) == .orderedSame}
        if !exact.isEmpty {return exact}
        let key=TrackMatch.key(name)
        guard !key.isEmpty else {return []}
        return hits.filter {hit in
            TrackMatch.key(hit.name)==key || hit.aliases.contains{TrackMatch.key($0)==key}
        }
    }

    static func select(_ hits:[ArtistHit],name:String,id:Int?)throws->ArtistHit {
        guard !hits.isEmpty else {throw Failure(note:"网易云没有找到这位歌手")}
        if let id=id {
            if let hit=hits.first(where:{$0.id==id}) {return hit}
            throw ChoiceRequired(candidates:hits)
        }
        let close=shortlist(hits,name:name)
        if close.count==1 {return close[0]}
        // Do not silently substitute the first popular search result.
        throw ChoiceRequired(candidates:close.isEmpty ? hits:close)
    }

    static func assemble(_ artist:ArtistHit,hits:[ArtistHit],songs:Data?,albums:Data?,intro:Data?)throws->ArtistProfile {
        let trackRoot=songs.flatMap{try? json($0)}
        let albumRoot=albums.flatMap{try? json($0)}
        let bioRoot=intro.flatMap{try? json($0)}
        let owner=albumRoot?["artist"] as? Object
        let sameArtist=owner == nil || number(owner?["id"])==artist.id
        let trackRows=trackRoot?["songs"] as? [Object]
        let albumRows=sameArtist ? albumRoot?["hotAlbums"] as? [Object]:nil
        guard trackRows != nil || albumRows != nil || bioRoot != nil else {throw LookupIssue.invalid}
        var seen=Set<Int>()
        let tracks:[ArtistTrack]=(trackRows ?? []).prefix(50).compactMap {row in
            let singers=(row["ar"] ?? row["artists"]) as? [Object] ?? []
            let id=number(row["id"]),title=clean(row["name"])
            guard id>0,!title.isEmpty,singers.contains(where:{number($0["id"])==artist.id}),
                  seen.insert(id).inserted else {return nil}
            let album=(row["al"] ?? row["album"]) as? Object ?? [:]
            return ArtistTrack(id:id,title:title,album:clean(album["name"]),image:image(album))
        }
        seen.removeAll()
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=TimeZone(secondsFromGMT:8*3600)!
        let releases:[ArtistAlbum]=(albumRows ?? []).prefix(20).compactMap {row in
            let id=number(row["id"]),title=clean(row["name"])
            guard id>0,!title.isEmpty,seen.insert(id).inserted else {return nil}
            let stamp=number(row["publishTime"])
            let date=Date(timeIntervalSince1970:Double(stamp)/1000)
            let year=stamp>0 && stamp<32_503_680_000_000 ? String(calendar.component(.year,from:date)):""
            return ArtistAlbum(id:id,title:title,year:year,image:image(row))
        }
        var bio=clean(bioRoot?["briefDesc"],limit:1200)
        if bio.isEmpty,sameArtist {bio=clean(owner?["briefDesc"],limit:1200)}
        return ArtistProfile(artist:artist,bio:bio,songs:tracks,albums:releases,
            alternatives:hits.filter{$0.id != artist.id},
            partial:trackRows==nil || albumRows==nil || bioRoot==nil)
    }

    private func request(_ endpoint:String,_ items:[(String,String)]) async throws->Data {
        try Task.checkCancellation()
        let address="https://music.163.com/api/"+endpoint+"?"+Self.encoded(items)
        guard let url=URL(string:address) else {throw LookupIssue.invalid}
        let data=try await fetch(url,2*1024*1024)
        try Task.checkCancellation()
        return data
    }

    func profile(name:String,id:Int?=nil) async throws->ArtistProfile {
        do {
            try Task.checkCancellation()
            let query=Self.clean(name,limit:128)
            guard !query.isEmpty else {throw Failure(note:"缺少歌手名称")}
            let key=query.lowercased()
            let hits:[ArtistHit]
            if let match=names[key],match.expires>Date() {hits=match.hits}
            else {
                let data=try await request("search/get/web",[("s",query),("type","100"),("limit","10"),("offset","0")])
                hits=try Self.hits(data)
                if names.count>=72,let oldest=names.min(by:{$0.value.expires<$1.value.expires}) {
                    names.removeValue(forKey:oldest.key)
                }
                names[key]=(Date().addingTimeInterval(hits.isEmpty ? 30:3600),hits)
            }
            let artist=try Self.select(hits,name:query,id:id)
            let close=Self.shortlist(hits,name:query)
            let choices=close.contains(artist) ? close:hits
            if let cached=profiles[artist.id],cached.expires>Date() {
                let saved=cached.profile
                return ArtistProfile(artist:artist,bio:saved.bio,songs:saved.songs,albums:saved.albums,
                    alternatives:choices.filter{$0.id != artist.id})
            }
            let artistID=String(artist.id)
            async let songs=try? request("artist/top/song",[("id",artistID)])
            async let albums=try? request("artist/albums/"+artistID,[("limit","12"),("offset","0")])
            async let intro=try? request("artist/introduction",[("id",artistID)])
            let bundle=await (songs,albums,intro)
            try Task.checkCancellation()
            let profile=try Self.assemble(artist,hits:choices,songs:bundle.0,albums:bundle.1,intro:bundle.2)
            if !profile.partial {
                if profiles.count>=36,let oldest=profiles.min(by:{$0.value.expires<$1.value.expires}) {
                    profiles.removeValue(forKey:oldest.key)
                }
                profiles[artist.id]=(Date().addingTimeInterval(3600),profile)
            }
            return profile
        } catch let issue as ChoiceRequired {throw issue}
        catch let issue as Failure {throw issue}
        catch {
            if Task.isCancelled || error is CancellationError {throw CancellationError()}
            throw Failure(note:LookupIssue.note(error))
        }
    }
}
