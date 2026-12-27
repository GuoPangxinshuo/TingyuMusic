import Foundation

// Anonymous metadata only. Restrict both initial requests and redirects to
// these public text endpoints and the artwork CDN. Never request a stream.
private final class SongHTTP:NSObject,URLSessionDownloadDelegate {
    private let limit:Int
    init(limit:Int) {self.limit=limit}
    static func allowed(_ url:URL,picture:Bool)->Bool {
        guard url.scheme=="https",let host=url.host?.lowercased(),
              url.user==nil,url.password==nil,url.port==nil,url.fragment==nil else {return false}
        if picture {
            let parts=host.split(separator:".")
            return parts.count==4 && parts[0].first=="p" && plainDigits(String(parts[0].dropFirst())) &&
                host.hasSuffix(".music.126.net") && ["png","jpg","jpeg"].contains(url.pathExtension.lowercased())
        }
        if ArtistCatalog.allowed(url) {return true}
        return host=="music.163.com" && ["/api/search/get/web","/api/song/detail","/api/song/lyric/v1","/api/song/lyric"].contains(url.path)
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        guard let original=task.originalRequest?.url,let url=request.url,
              Self.allowed(url,picture:original.host != "music.163.com") else {completionHandler(nil);return}
        completionHandler(request)
    }
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didWriteData bytesWritten:Int64,
                    totalBytesWritten:Int64,totalBytesExpectedToWrite:Int64) {
        if totalBytesWritten>limit || totalBytesExpectedToWrite>limit {downloadTask.cancel()}
    }
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didFinishDownloadingTo location:URL) {}
    private static let session:URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil;config.httpCookieStorage=nil;config.urlCredentialStorage=nil
        config.httpShouldSetCookies=false;config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=9;config.timeoutIntervalForResource=16
        config.httpMaximumConnectionsPerHost=2
        return URLSession(configuration:config)
    }()
    static func get(_ url:URL,_ limit:Int) async throws->Data {
        try Task.checkCancellation()
        guard allowed(url,picture:url.host != "music.163.com") else {throw LookupIssue.invalid}
        let (file,response)=try await session.download(for:URLRequest(url:url),delegate:SongHTTP(limit:limit))
        defer {try? FileManager.default.removeItem(at:file)}
        try Task.checkCancellation()
        guard let http=response as? HTTPURLResponse else {throw LookupIssue.invalid}
        if http.statusCode==429 || http.statusCode==403 {throw LookupIssue.busy}
        guard http.statusCode==200,response.expectedContentLength<=limit,
              SongNotes.regular(file,limit) else {throw LookupIssue.invalid}
        return try Data(contentsOf:file)
    }
}

enum LookupIssue:Error {
    case noMatch,ambiguous,busy,invalid,unavailable,conflictingLyrics
    static func note(_ error:Error)->String {
        if error is CancellationError {return "已停止匹配"}
        if let issue=error as? Self {
            switch issue {
            case .noMatch:return "没有找到对应版本"
            case .ambiguous:return "找到多个相近版本"
            case .conflictingLyrics:return "歌词标注与歌曲不符，已跳过"
            case .busy:return "网易云暂时限制访问，稍后再试"
            case .invalid:return "暂时读不到网易云的资料"
            case .unavailable:return "该版本暂无可用的封面或歌词"
            }
        }
        if let network=error as? URLError {
            if network.code == .notConnectedToInternet {return "当前离线，稍后可重新匹配"}
            if network.code == .timedOut {return "网易云响应超时，稍后再试"}
        }
        return "暂时无法连接网易云"
    }
}

struct OnlineSong:Identifiable,Equatable {
    let id:String,title:String,artist:String,album:String
    let seconds:Double
    var image:URL?
    // The result order varies by region and by day. A similar title alone,
    // including a remix of the same recording, is never a sufficient match.
    func agrees(_ track:LocalRecord)->Bool {
        guard seconds>0,abs(seconds-track.duration)<=3,
              TrackMatch.sameTitle(track.title,title) else {return false}
        if let who=track.artist,!TrackMatch.key(who).isEmpty {
            return TrackMatch.equal(title,artist,track.title,who) || TrackMatch.key(artist)==TrackMatch.key(who)
        }
        return abs(seconds-track.duration)<=1.2
    }
    static func select(_ list:[OnlineSong],for local:LocalRecord,hint:String?)throws->OnlineSong {
        var matches=list.filter{$0.agrees(local)}
        if let hint=hint,let exact=matches.first(where:{$0.id==hint}) {return exact}
        if let album=local.album,!album.isEmpty {
            let editions=matches.filter{TrackMatch.sameTitle($0.album,album)}
            if !editions.isEmpty {matches=editions}
        }
        guard !matches.isEmpty else {throw LookupIssue.noMatch}
        guard matches.count==1 else {throw LookupIssue.ambiguous}
        return matches[0]
    }
}

struct OnlineMaterials {
    var cover:Data?
    var lyrics:Data?
    var warning:String?
}

struct OnlineCatalog {
    typealias Object=[String:Any]
    typealias Get=@Sendable (URL,Int) async throws->Data
    var fetch:Get={url,limit in try await SongHTTP.get(url,limit)}
    static func picture(_ raw:String)->URL? {
        guard var parts=URLComponents(string:raw),["http","https"].contains(parts.scheme ?? "") else {return nil}
        parts.scheme="https";parts.queryItems=[URLQueryItem(name:"param",value:"1000y1000")]
        guard let url=parts.url,SongHTTP.allowed(url,picture:true) else {return nil}
        return url
    }
    private static func endpoint(_ path:String,_ fields:[(String,String)])throws->URL {
        var c=URLComponents()
        c.scheme="https";c.host="music.163.com";c.path="/api/"+path
        c.queryItems=fields.map{URLQueryItem(name:$0.0,value:$0.1)}
        c.percentEncodedQuery=c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        guard let url=c.url,SongHTTP.allowed(url,picture:false) else {throw LookupIssue.invalid}
        return url
    }
    private func json(_ path:String,_ fields:[(String,String)]) async throws->Object {
        let url=try Self.endpoint(path,fields)
        let data=try await fetch(url,3*1024*1024)
        try Task.checkCancellation()
        guard data.count<=3*1024*1024,let raw=try? JSONSerialization.jsonObject(with:data) as? Object else {throw LookupIssue.invalid}
        let code=(raw["code"] as? NSNumber)?.intValue
        if code==429 || code==403 {throw LookupIssue.busy}
        guard code==200 else {throw LookupIssue.invalid}
        return raw
    }
    static func parse(_ row:Object)->OnlineSong? {
        let id=(row["id"] as? NSNumber)?.stringValue ?? row["id"] as? String ?? ""
        guard plainDigits(id),let title=row["name"] as? String,!title.isEmpty else {return nil}
        let artists=(row["artists"] ?? row["ar"]) as? [Object] ?? []
        let artist=artists.prefix(20).compactMap{$0["name"] as? String}.joined(separator:" / ")
        let album=(row["album"] ?? row["al"]) as? Object ?? [:]
        let ms=((row["duration"] ?? row["dt"]) as? NSNumber)?.doubleValue ?? 0
        guard ms>0 && ms<864000000 else {return nil}
        return OnlineSong(id:id,title:String(title.prefix(240)),artist:String(artist.prefix(220)),
                          album:String(((album["name"] as? String) ?? "").prefix(240)),seconds:ms/1000,
                          image:picture(album["picUrl"] as? String ?? ""))
    }
    static func keywords(_ song:LocalRecord)->String {
        let artist=song.artist ?? ""
        return String((song.title+" "+artist).trimmingCharacters(in:.whitespacesAndNewlines).prefix(190))
    }
    func search(_ text:String) async throws->[OnlineSong] {
        let query=String(text.prefix(190)).trimmingCharacters(in:.whitespacesAndNewlines)
        guard !query.isEmpty else {throw LookupIssue.noMatch}
        let response=try await json("search/get/web",[("s",query),("type","1"),("limit","18"),("offset","0")])
        let results=response["result"] as? Object
        let rows=results?["songs"] as? [Object] ?? []
        var seen=Set<String>()
        return rows.prefix(30).compactMap(Self.parse).filter{seen.insert($0.id).inserted}
    }
    private func detail(_ id:String) async throws->OnlineSong {
        guard plainDigits(id) else {throw LookupIssue.invalid}
        let response=try await json("song/detail",[("ids","["+id+"]")])
        guard let row=(response["songs"] as? [Object])?.first,let song=Self.parse(row),song.id==id else {throw LookupIssue.noMatch}
        return song
    }
    func identify(_ record:LocalRecord,hint:String?) async throws->OnlineSong {
        if let id=hint,plainDigits(id) {
            do {
                let candidate=try await detail(id)
                let numbered=record.title.lowercased()=="track-"+id || record.title==id
                if candidate.agrees(record) || (numbered && record.artist==nil && abs(candidate.seconds-record.duration)<=1.2) {return candidate}
            } catch LookupIssue.noMatch {} catch LookupIssue.invalid {}
        }
        try Task.checkCancellation()
        var found=try await search(Self.keywords(record))
        // A combined search can fail for collaborations. A shorter search
        // still has to pass exactly the same local singer and version checks.
        if found.isEmpty,let who=record.artist,!TrackMatch.key(who).isEmpty {
            try Task.checkCancellation()
            found=try await search(record.title)
        }
        return try OnlineSong.select(found,for:record,hint:hint)
    }
    private func timedText(_ song:OnlineSong) async throws->Data? {
        let fields=[("id",song.id),("lv","-1"),("kv","-1"),("tv","-1"),("yv","-1"),("rv","-1"),("ytv","-1")]
        let response:Object
        do {response=try await json("song/lyric/v1",fields)}
        catch LookupIssue.invalid {response=try await json("song/lyric",Array(fields.prefix(4)))}
        var conflicting=false
        for key in ["yrc","lrc"] {
            guard let raw=(response[key] as? Object)?["lyric"] as? String,
                  !raw.isEmpty,raw.utf8.count<=LyricSheet.limit else {continue}
            let data=Data(raw.utf8)
            let sheet=LyricSheet.read(data)
            if key=="yrc" && !sheet.cues.contains(where:{!$0.beats.isEmpty}) {continue}
            if !LyricLabels(data).agrees(with:song) {conflicting=true;continue}
            if sheet.hasText {return data}
        }
        if conflicting {throw LookupIssue.conflictingLyrics}
        return nil
    }
    func materials(_ song:OnlineSong,cover:Bool,lyrics:Bool) async throws->OnlineMaterials {
        guard plainDigits(song.id) else {throw LookupIssue.invalid}
        var result=OnlineMaterials(),failure:Error?
        if cover {
            do {
                var picture=song.image
                if picture==nil {picture=try await detail(song.id).image}
                if let url=picture,SongHTTP.allowed(url,picture:true) {
                    let data=try await fetch(url,SongNotes.pictureLimit)
                    if SongNotes.validPicture(data) {result.cover=data}
                }
            } catch {failure=error}
        }
        try Task.checkCancellation()
        if lyrics {
            do {result.lyrics=try await timedText(song)} catch {failure=error}
        }
        try Task.checkCancellation()
        if result.cover==nil && result.lyrics==nil {throw failure ?? LookupIssue.unavailable}
        if let issue=failure {result.warning=LookupIssue.note(issue)}
        return result
    }
}
