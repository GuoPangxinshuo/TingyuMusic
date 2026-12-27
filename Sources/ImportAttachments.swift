import Foundation
import AVFoundation

// A folder and all the songs in it are considered together. In particular,
// selecting one file in Finder does not imply it is the only song there.
private struct AttachmentFolder {
    static let pictures:Set<String>=["jpeg","jpg","png"]
    static let extras:Set<String>=["meta","lyrics","lyric","lrc","yrc","歌词","covers","artwork"]
    var songs=[String:URL]()
    private var owners=[String:Set<String>]()
    private var sizes=[Int:Set<String>]()
    private var labeled:[String:[URL]]?
    var covers=[String:[URL]](),lyrics=[String:[URL]]()
    var numbered=Set<String>()
    var remaining:[String:String]=[:]
    static func trackNumber(_ stem:String)->String? {
        guard stem.hasPrefix("track-") else {return nil}
        let id=String(stem.dropFirst(6))
        return plainDigits(id) ? id:nil
    }
    static func key(_ url:URL)->String {
        url.deletingLastPathComponent().standardizedFileURL.path+"/"+TrackMatch.stem(url.lastPathComponent)
    }
    static func audio(_ url:URL)->Bool {
        let ext=url.pathExtension.lowercased()
        return !AudioImport.listTypes.contains(ext) && AudioImport.accepts(url)
    }
    init(_ folder:URL) {
        let fm=FileManager.default
        let keys:Set<URLResourceKey>=[.isRegularFileKey,.isSymbolicLinkKey,.isDirectoryKey,.fileSizeKey]
        var pending=[folder]
        while !pending.isEmpty && !Task.isCancelled {
            let dir=pending.removeFirst()
            guard let files=try? fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles) else {continue}
            var children=[URL]()
            for file in files {
                if Task.isCancelled {return}
                guard let attr=try? file.resourceValues(forKeys:keys),attr.isSymbolicLink==false else {continue}
                if attr.isDirectory==true {
                    if dir==folder,Self.extras.contains(file.lastPathComponent.lowercased()) {children.append(file)}
                    continue
                }
                guard attr.isRegularFile==true else {continue}
                let ext=file.pathExtension.lowercased(),stem=TrackMatch.stem(file.lastPathComponent)
                if Self.pictures.contains(ext) {covers[stem,default:[]].append(file)}
                else if ext=="lrc" || ext=="yrc" {lyrics[stem,default:[]].append(file)}
                else if dir==folder,Self.audio(file) {
                    addSong(file);continue
                } else {continue}
                if let id=Self.trackNumber(stem) {
                    numbered.insert(id)
                    if Self.pictures.contains(ext),let size=attr.fileSize {sizes[size,default:[]].insert(id)}
                }
            }
            pending.append(contentsOf:children.sorted{$0.path<$1.path})
        }
    }
    mutating func addSong(_ url:URL) {
        let key=Self.key(url)
        if songs[key]==nil {
            let title=AudioImport.parts(url.deletingPathExtension().lastPathComponent).title
            owners[TrackMatch.key(title),default:[]].insert(key)
        }
        if songs[key]==nil || url.pathExtension.lowercased() != "ncm" {songs[key]=url}
    }
    func uniqueTitle(_ title:String,for file:URL)->Bool {
        let other=owners[TrackMatch.key(title)] ?? []
        return other.isEmpty || (other.count==1 && other.contains(Self.key(file)))
    }
    // Only look inside otherwise unmatched files when both artist and title
    // are known. Read small headers once per directory, never match by order.
    mutating func labeledLyrics(for song:LocalRecord)->URL? {
        guard let artist=song.artist,!TrackMatch.key(artist).isEmpty,!TrackMatch.key(song.title).isEmpty else {return nil}
        if labeled==nil {
            var index=[String:[URL]]()
            for candidates in lyrics.values {
                if Task.isCancelled {return nil}
                for file in candidates {
                    guard Self.trackNumber(TrackMatch.stem(file.lastPathComponent))==nil,
                          SongNotes.regular(file,LyricSheet.limit),let reader=try? FileHandle(forReadingFrom:file) else {continue}
                    defer {try? reader.close()}
                    guard let data=try? reader.read(upToCount:8192) else {continue}
                    let header=LyricLabels(data)
                    guard !header.title.isEmpty,!header.artist.isEmpty else {continue}
                    let filename=AudioImport.parts(file.deletingPathExtension().lastPathComponent)
                    if !filename.artist.isEmpty && !TrackMatch.equal(filename.title,filename.artist,header.title,header.artist) {continue}
                    index[TrackMatch.pair(header.title,header.artist),default:[]].append(file)
                }
            }
            labeled=index
        }
        guard let matches=labeled?[TrackMatch.pair(song.title,artist)],matches.count==1 else {return nil}
        return matches.first
    }
    // A previous import may already own one of the numbered covers. Compare
    // exact bytes, not dates, directory order, file sizes alone, or colours.
    func previousCover(_ dest:URL,possible:Set<String>)->String? {
        guard SongNotes.regular(dest,SongNotes.pictureLimit),
              let size=try? dest.resourceValues(forKeys:[.fileSizeKey]).fileSize else {return nil}
        var found=Set<String>(),stored:Data?
        for id in (sizes[size] ?? []).intersection(possible) {
            guard let files=covers["track-"+id] else {continue}
            for file in files where (try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize)==size {
                guard SongNotes.regular(file,SongNotes.pictureLimit) else {continue}
                if stored==nil {stored=try? Data(contentsOf:dest)}
                if let content=stored,content==(try? Data(contentsOf:file)) {found.insert(id)}
            }
        }
        return found.count==1 ? found.first:nil
    }
}

struct LyricLabels {
    var title="",artist="",album=""
    init(_ data:Data) {
        guard let text=LyricSheet.decoded(data) else {return}
        for line in text.prefix(8192).components(separatedBy:.newlines).prefix(48) {
            let tag=line.trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{feff}")))
            guard tag.hasPrefix("["),tag.hasSuffix("]"),let divider=tag.firstIndex(of:":") else {continue}
            let value=tag[tag.index(after:divider)...].dropLast().trimmingCharacters(in:.whitespacesAndNewlines)
            guard !value.isEmpty,!value.contains("["),value.count<=240 else {continue}
            switch tag[..<divider].lowercased() {
            case "[ti":title=value
            case "[ar":artist=value
            case "[al":album=value
            default:break
            }
        }
    }
    func agrees(with song:OnlineSong)->Bool {
        if !title.isEmpty && !TrackMatch.sameTitle(title,song.title) {return false}
        guard !artist.isEmpty,!song.artist.isEmpty else {return true}
        return TrackMatch.key(artist)==TrackMatch.key(song.artist) ||
            !Set(TrackMatch.artists(artist)).isDisjoint(with:TrackMatch.artists(song.artist))
    }
    func agrees(with song:LocalRecord,source:URL)->Bool {
        let name=source.deletingPathExtension().lastPathComponent
        let parts=AudioImport.parts(name)
        let generic=AttachmentFolder.trackNumber(name.lowercased()) != nil || plainDigits(name)
        if !title.isEmpty && !TrackMatch.sameTitle(title,song.title) && !TrackMatch.sameTitle(title,parts.title) &&
            !(generic && song.title==name) {return false}
        if let who=song.artist,!artist.isEmpty,!who.isEmpty {
            let common=Set(TrackMatch.artists(who)).intersection(TrackMatch.artists(artist))
            if common.isEmpty && TrackMatch.key(who) != TrackMatch.key(artist) {return false}
        }
        return true
    }
}

struct AttachmentBatch {
    struct Request {
        let file:URL
        let id:String
        var fresh=false
    }
    struct Issue:Identifiable {
        enum Kind {case cover,lyrics}
        // Separate the list row from the recording. One file can have two
        // warnings, and the import detail rows use integer positions.
        let id=UUID()
        let recordID:String,kind:Kind,message:String
    }
    struct Outcome {
        var covers=Set<String>(),lyrics=Set<String>()
        var improved=[String:LocalRecord]()
        var issues=[Issue](),details=[String]()
        var knownCovers=Set<String>(),knownLyrics=Set<String>()
        var hints=[String:String](),detailIDs=[String]()
        mutating func issue(_ source:Request,_ kind:Issue.Kind,_ text:String) {
            if issues.count<500 {
                issues.append(Issue(recordID:source.id,kind:kind,message:source.file.lastPathComponent+" · "+text))
            }
        }
    }
    private struct Entry {
        var request:Request
        var song:LocalRecord
        var folders:[String]
        var token:String?
        var ambiguous=false
        var hasArt=false
        var embedded:Data?
    }
    private typealias Folder=AttachmentFolder
    private static func parents(_ file:URL,inside roots:Set<String>)->[String] {
        var dir=file.deletingLastPathComponent().standardizedFileURL
        var result=[dir.path]
        while dir.path != "/" && !roots.contains(dir.path) {
            let next=dir.deletingLastPathComponent()
            if next.path==dir.path || !roots.contains(where:{next.path==$0 || next.path.hasPrefix($0+"/")}) {break}
            dir=next;result.append(dir.path)
        }
        return result
    }
    private static func matches(_ item:CatalogSong,_ name:String,_ song:LocalRecord)->Bool {
        if item.seconds>0 && abs(item.seconds-song.duration)>2.25 {return false}
        let stem=TrackMatch.stem(name)
        if [item.fileName,item.protectedName].compactMap({$0}).contains(where:{TrackMatch.stem($0)==stem}) {return true}
        return TrackMatch.nameMatches(name,item) || TrackMatch.equal(song.title,song.artist ?? "",item.title,item.artist)
    }
    private static func metadata(_ file:URL,needLyrics:Bool) async ->(String?,Data?,Bool) {
        if file.pathExtension.lowercased()=="flac" {
            let native=FLACMetadata.read(file,attachments:true)
            return (native?.netEaseID,needLyrics ? native?.lyrics:nil,native?.containsPicture ?? false)
        }
        guard AudioImport.audioTypes.contains(file.pathExtension.lowercased()) || AudioImport.otherTypes.contains(file.pathExtension.lowercased()) else {return (nil,nil,false)}
        let asset=AVURLAsset(url:file)
        let common=(try? await asset.load(.commonMetadata)) ?? []
        let hasArt=common.contains{$0.commonKey == .commonKeyArtwork}
        if needLyrics,let words=try? await asset.load(.lyrics),!words.isEmpty,words.utf8.count<=LyricSheet.limit {
            return (nil,Data(words.utf8),hasArt)
        }
        return (nil,nil,hasArt)
    }
    private static func preferredID(_ item:LocalRecord,_ url:URL,_ explicit:String?,_ possible:Set<String>,
                                    _ linked:[String],_ catalog:[String:CatalogSong])->(String?,Bool) {
        if let id=explicit {return (id,false)}
        let stem=TrackMatch.stem(url.lastPathComponent)
        if let id=Folder.trackNumber(stem) {return (id,false)}
        if plainDigits(stem) && possible.contains(stem) {return (stem,false)}
        let found=possible.filter{id in
            guard let info=catalog[id] else {return false}
            return matches(info,url.lastPathComponent,item)
        }
        let direct=Set(linked).intersection(possible)
        if direct.count==1 {return (direct.first,false)}
        if found.count==1 {return (found.first,false)}
        if found.count>1 || direct.count>1 {return (nil,true)}
        if linked.count>1 {return (nil,true)}
        if let only=linked.first {return (only,false)}
        return (nil,false)
    }
    private static func names(_ e:Entry,_ folder:Folder)->[String] {
        let song=e.song,url=e.request.file
        var names=[TrackMatch.stem(url.lastPathComponent)]
        if let original=song.originalName {names.append(TrackMatch.stem(original))}
        let title=song.title.precomposedStringWithCanonicalMapping.lowercased()
        if let artist=song.artist,!artist.isEmpty {
            let who=artist.precomposedStringWithCanonicalMapping.lowercased()
            names.append(who+" - "+title)
            names.append(title+" - "+who)
        }
        if let id=e.token {names.append("track-"+id)}
        if folder.uniqueTitle(title,for:url) {names.append(title)}
        return names.filter{!$0.isEmpty}.unique
    }

    // Elimination is allowed only after every other numbered image was
    // positively identified. An unknown batch of two songs stays unresolved.
    private static func pairRemaining(_ folder:inout Folder,_ items:[Entry],_ records:[String:[LocalRecord]],
                                      _ media:URL,_ catalog:[String:CatalogSong]) {
        guard !folder.numbered.isEmpty else {return}
        var available=folder.numbered,owners=Set(folder.songs.keys)
        let jobs=Dictionary(items.map{(Folder.key($0.request.file),$0)},uniquingKeysWith:{x,_ in x})
        for (key,url) in folder.songs {
            if Task.isCancelled {return}
            let job=jobs[key]
            if let job=job,let id=job.token,available.contains(id) {
                if !job.ambiguous {available.remove(id)}
                owners.remove(key);continue
            }
            var song=job?.song
            if job==nil,let old=records[url.lastPathComponent],old.count==1,
               let first=old.first,let local=first.tune.audioURL(in:media),
               let size=try? local.resourceValues(forKeys:[.fileSizeKey]).fileSize,
               (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize)==size {song=first}
            if let song=song,let file=SongNotes(id:song.id.uuidString,cloudID:nil,source:nil,media:media).attachedCover,
               let id=folder.previousCover(file,possible:folder.numbered) {
                owners.remove(key);available.remove(id);folder.remaining[key]=id
            }
        }
        guard owners.count==1,available.count==1,let key=owners.first,let id=available.first,
              let job=jobs[key],!job.ambiguous,!job.hasArt,
              folder.covers["track-"+id]?.count==1 else {return}
        if let known=catalog[id],!known.title.isEmpty || known.fileName != nil || known.protectedName != nil {
            guard matches(known,job.request.file.lastPathComponent,job.song) else {return}
        }
        // If another, non-numbered picture is plausible, require a name
        // match or let the listener choose instead of guessing.
        if folder.covers.keys.contains(where:{Folder.trackNumber($0)==nil}) {return}
        folder.remaining[key]=id
    }
    private static func readLyrics(_ file:URL,song:LocalRecord,source:URL)->Data? {
        guard SongNotes.regular(file,LyricSheet.limit),let data=try? Data(contentsOf:file),
              LyricSheet.read(data).hasText,LyricLabels(data).agrees(with:song,source:source) else {return nil}
        return data
    }
    private static func improve(_ e:Entry,labels:LyricLabels?,info:CatalogSong?)->LocalRecord {
        var song=e.song
        let stem=e.request.file.deletingPathExtension().lastPathComponent
        if song.title==stem && (Folder.trackNumber(stem.lowercased()) != nil || plainDigits(stem)) {
            if let title=info?.title,!title.isEmpty {song.title=title}
            else if let title=labels?.title,!title.isEmpty {song.title=title}
        }
        if song.artist?.isEmpty != false {
            if let artist=info?.artist,!artist.isEmpty {song.artist=artist}
            else if let artist=labels?.artist,!artist.isEmpty {song.artist=String(artist.prefix(220))}
        }
        if song.album?.isEmpty != false {
            if let album=info?.album,!album.isEmpty {song.album=album}
            else if let album=labels?.album,!album.isEmpty {song.album=album}
        }
        return song
    }
    static func install(_ requests:[Request],roots:[URL],scanned:[URL],media:URL,
                        records:[LocalRecord],shelf:MusicShelf,database:URL=CloudCatalog.database) async ->Outcome {
        var result=Outcome()
        guard !requests.isEmpty,!Task.isCancelled else {return result}
        let files=Dictionary(uniqueKeysWithValues:records.map{($0.id.uuidString,$0)})
        let original=Dictionary(grouping:records,by:{$0.originalName ?? ""})
        let links=Dictionary(grouping:shelf.links.keys.filter(plainDigits),by:{shelf.links[$0] ?? ""})
        let selected=Set(roots.compactMap{url ->String? in
            guard (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory)==true else {return nil}
            return url.standardizedFileURL.path
        })
        var sources=[String:Folder](),entries=[Entry](),ids=Set<String>()
        for request in requests {
            if Task.isCancelled {return result}
            guard let record=files[request.id] else {continue}
            let dirs=parents(request.file,inside:selected)
            for path in dirs where sources[path]==nil {
                let dir=Folder(URL(fileURLWithPath:path,isDirectory:true))
                sources[path]=dir;ids.formUnion(dir.numbered)
            }
            let notes=SongNotes(id:request.id,cloudID:nil,source:nil,media:media)
            let needLyrics=notes.attached.map{!FileManager.default.fileExists(atPath:$0.path)} ?? false
            let needsArt=notes.attachedCover.map{!FileManager.default.fileExists(atPath:$0.path)} ?? false
            let (explicit,words,art):(String?,Data?,Bool)=(needLyrics || needsArt) ? await metadata(request.file,needLyrics:needLyrics):(nil,nil,false)
            if let id=explicit {ids.insert(id)}
            entries.append(Entry(request:request,song:record,folders:dirs,token:explicit,hasArt:art,embedded:words))
        }
        for file in scanned where Folder.audio(file) {
            for path in parents(file,inside:selected) {sources[path]?.addSong(file)}
        }
        var catalog=Dictionary(shelf.cloud.map{($0.id,$0)},uniquingKeysWith:{a,_ in a})
        for item in CloudCatalog.attachmentTracks(ids,from:database) {
            if var current=catalog[item.id],!current.title.isEmpty {
                current.fileName=current.fileName ?? item.fileName
                current.protectedName=current.protectedName ?? item.protectedName
                catalog[item.id]=current
            } else {catalog[item.id]=item}
        }
        for i in entries.indices {
            let entry=entries[i]
            let possible=entry.folders.reduce(into:Set<String>()){$0.formUnion(sources[$1]?.numbered ?? [])}
            let pair=preferredID(entry.song,entry.request.file,entry.token,possible,links[entry.request.id] ?? [],catalog)
            entries[i].token=pair.0;entries[i].ambiguous=pair.1
        }
        for path in Array(sources.keys) where sources[path]?.numbered.isEmpty==false {
            pairRemaining(&sources[path]!,entries,original,media,catalog)
        }
        for var entry in entries {
            if Task.isCancelled {break}
            let url=entry.request.file,id=entry.request.id
            let folders=entry.folders.compactMap{sources[$0]}
            if entry.token==nil && !entry.ambiguous {
                entry.token=folders.compactMap{$0.remaining[Folder.key(url)]}.first
            }
            let info=entry.token.flatMap{catalog[$0]}
            let notes=SongNotes(id:id,cloudID:entry.token,source:info?.fileName ?? info?.protectedName,media:media)
            guard let dest=notes.attached,let picture=notes.attachedCover else {continue}
            var art=[URL](),words=[URL]()
            for folder in folders {
                for name in names(entry,folder) {
                    art+=folder.covers[name] ?? [];words+=folder.lyrics[name] ?? []
                }
                if folder.songs.count==1 {
                    for generic in ["cover","folder","front"] {art+=folder.covers[generic] ?? []}
                }
            }
            if let record=info,links[id]?.contains(record.id)==true && matches(record,url.lastPathComponent,entry.song) {
                if let local=notes.cloudCover,SongNotes.regular(local,SongNotes.pictureLimit),!art.contains(local) {art.append(local)}
                if let local=notes.cloudLRC,SongNotes.regular(local,LyricSheet.limit),!words.contains(local) {words.append(local)}
            }
            let fm=FileManager.default
            var labels:LyricLabels?
            if !fm.fileExists(atPath:dest.path) {
                var bytes:Data?
                for candidate in words {
                    if let data=readLyrics(candidate,song:entry.song,source:url) {bytes=data;break}
                }
                if bytes==nil {
                    for path in entry.folders {
                        guard let candidate=sources[path]?.labeledLyrics(for:entry.song) else {continue}
                        if let data=readLyrics(candidate,song:entry.song,source:url) {bytes=data;break}
                    }
                }
                if bytes==nil,let data=entry.embedded,LyricSheet.read(data).hasText {bytes=data}
                if let data=bytes {
                    do {
                        if try SongNotes.store(data,at:dest) {
                            result.lyrics.insert(id);labels=LyricLabels(data)
                        }
                    } catch {result.issue(entry.request,.lyrics,"歌词未能保存，请检查存储空间")}
                } else if !words.isEmpty {
                    result.issue(entry.request,.lyrics,"歌词内容无效，或歌名、歌手不一致。可在播放页选择歌词。")
                }
            }
            if !fm.fileExists(atPath:picture.path) {
                var saved=false
                for candidate in art {
                    if (try? await notes.installCover(candidate))==true {result.covers.insert(id);saved=true;break}
                }
                if !saved && !art.isEmpty {
                    result.issue(entry.request,.cover,"无法读取封面，请检查 JPG 或 PNG 文件")
                } else if !saved && !entry.hasArt && (entry.token==nil || entry.ambiguous) &&
                            folders.contains(where:{$0.covers.keys.contains{Folder.trackNumber($0) != nil}}) {
                    result.issue(entry.request,.cover,"无法确定封面编号。右键播放页大封面，点「选择歌曲封面」。")
                }
            }
            let hasCover=result.covers.contains(id) || fm.fileExists(atPath:picture.path)
            let hasLyrics=result.lyrics.contains(id) || fm.fileExists(atPath:dest.path)
            if hasCover || entry.hasArt {result.knownCovers.insert(id)}
            if hasLyrics {result.knownLyrics.insert(id)}
            if let hint=entry.token,!entry.ambiguous {result.hints[id]=hint}
            if result.details.count<500 {
                result.detailIDs.append(id)
                let artStatus=result.covers.contains(id) ? "已导入封面":(hasCover ? "已有封面":(entry.hasArt ? "内嵌封面":"未找到封面"))
                let textStatus=result.lyrics.contains(id) ? "已导入歌词":(hasLyrics ? "已有歌词":"未找到歌词")
                result.details.append(entry.song.title+" · "+artStatus+" · "+textStatus)
            }
            if entry.request.fresh {
                let revised=improve(entry,labels:labels,info:info)
                if revised != entry.song {result.improved[id]=revised}
            }
        }
        return result
    }
}
