import AppKit
import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct LyricCue:Equatable,Identifiable {
    let id:Int
    let time:TimeInterval
    let text:String
    var beats=[LyricBeat]()
}
struct LyricSheet:Equatable {
    var cues:[LyricCue]=[]
    var staticLines:[String]=[]
    var hasText:Bool {!cues.isEmpty || !staticLines.isEmpty}
    static let limit=2*1024*1024
    private static let tag=try! NSRegularExpression(pattern:#"\[(\d{1,4}):([0-5]?\d)(?:[\.:](\d{1,3}))?\]"#)
    private static let shift=try! NSRegularExpression(pattern:#"(?i)\[offset:\s*([+-]?\d{1,6})\s*\]"#)
    static func decoded(_ bytes:Data)->String? {
        if bytes.starts(with:[0xff,0xfe]) || bytes.starts(with:[0xfe,0xff]) {return String(data:bytes,encoding:.utf16)}
        if let text=String(data:bytes,encoding:.utf8) {return text}
        let gb=CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data:bytes,encoding:String.Encoding(rawValue:gb))
    }
    static func read(_ bytes:Data)->LyricSheet {
        guard bytes.count<=limit,let rawText=decoded(bytes),!rawText.contains("\u{0}") else {return LyricSheet()}
        let text=LyricTiming.normalize(rawText)
        var beats=[Int:[LyricBeat]]()
        var words=[Int:[String]](),times=[Int](),offset=0
        let full=text as NSString
        if let match=shift.firstMatch(in:text,range:NSRange(location:0,length:full.length)) {
            offset=Int(full.substring(with:match.range(at:1))) ?? 0
        }
        for line in text.components(separatedBy:.newlines) where line.contains("[") {
            if times.count>=8_000 {break}
            let raw=line as NSString
            if raw.length>4_096 {continue}
            let matches=tag.matches(in:line,range:NSRange(location:0,length:raw.length))
            guard let last=matches.last else {continue}
            let value=raw.substring(from:NSMaxRange(last.range)).trimmingCharacters(in:.whitespacesAndNewlines)
            guard !value.isEmpty else {continue}
            for match in matches.prefix(64) {
                guard let minute=Int(raw.substring(with:match.range(at:1))),
                      let second=Int(raw.substring(with:match.range(at:2))) else {continue}
                let field=match.range(at:3)
                let fraction=field.location==NSNotFound ? "":raw.substring(with:field)
                let ms=(minute*60+second)*1000+(Int((fraction+"000").prefix(3)) ?? 0)-offset
                let phrase=LyricTiming.parse(value,origin:ms+offset)
                let clean=String(phrase.text.prefix(360))
                guard !clean.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {continue}
                if words[ms]==nil {
                    times.append(ms)
                    if !phrase.beats.isEmpty {beats[ms]=phrase.beats}
                }
                if (words[ms]?.count ?? 0)<3 && words[ms]?.contains(clean) != true {words[ms,default:[]].append(clean)}
            }
        }
        let cues=times.sorted().enumerated().map{index,ms in
            LyricCue(id:index,time:Double(ms)/1000,text:(words[ms] ?? []).joined(separator:"\n"),beats:beats[ms] ?? [])
        }
        if !cues.isEmpty {return LyricSheet(cues:cues)}
        // Some local LRC files contain untimed lines and/or credits.
        // Retain actual text, never turn credits into synthetic time cues.
        var lines=[String]()
        for raw in text.components(separatedBy:.newlines) {
            if lines.count>=8_000 {break}
            var value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            if value.first=="\u{feff}" {value.removeFirst()}
            guard !value.isEmpty,value.utf8.count<=16_384 else {continue}
            if value.first=="{" {
                guard let tags=try? JSONSerialization.jsonObject(with:Data(value.utf8)) as? [String:Any],
                      let fragments=tags["c"] as? [[String:Any]] else {continue}
                value=fragments.prefix(120).compactMap{$0["tx"] as? String}.joined().trimmingCharacters(in:.whitespacesAndNewlines)
            } else if value.first=="[" {
                // Drop metadata, empty time stamps and malformed cue lines.
                if let end=value.firstIndex(of:"]"),value[..<end].contains(":") {continue}
                if value.last=="]" {continue}
            }
            guard !value.isEmpty,!value.unicodeScalars.contains(where:{$0.value<0x20 && $0.value != 9}) else {continue}
            lines.append(String(value.prefix(4096)))
        }
        return LyricSheet(staticLines:lines)
    }
    func active(at position:Double,delay:Double=0)->Int? {
        var lo=0,hi=cues.count
        while lo<hi {
            let mid=(lo+hi)/2
            if cues[mid].time+delay<=position {lo=mid+1} else {hi=mid}
        }
        return lo>0 ? lo-1:nil
    }
}
struct SongNotes {
    let id:String
    let cloudID:String?
    let source:String?
    let media:URL
    var root=CloudCatalog.musicFolder
    var localAudio:URL?
    var artworkVersion=0
    var artKey:String {id+"|"+(cloudID ?? "")+"|"+String(artworkVersion)}
    private var localName:String? {
        if let uuid=UUID(uuidString:id) {return uuid.uuidString}
        return Mix.builtins.contains(where:{$0.id==id}) ? id:nil
    }
    var attached:URL? {
        localName.map{media.appendingPathComponent("Notes",isDirectory:true).appendingPathComponent($0+".lrc")}
    }
    var attachedCover:URL? {
        localName.map{media.appendingPathComponent("Notes",isDirectory:true).appendingPathComponent($0+".jpg")}
    }
    var cloudLRC:URL? {
        guard let file=source,file==(file as NSString).lastPathComponent,!file.contains("\\"),!file.contains("/") else {return nil}
        let stem=(file as NSString).deletingPathExtension
        guard !stem.isEmpty,stem != ".",stem != ".." else {return nil}
        return root.appendingPathComponent(stem+".lrc")
    }
    var cloudCover:URL? {
        guard let token=cloudID,plainDigits(token) else {return nil}
        return root.appendingPathComponent("meta",isDirectory:true).appendingPathComponent("track-"+token+".jpg")
    }
    static func regular(_ file:URL,_ limit:Int)->Bool {
        guard file.isFileURL,FileManager.default.fileExists(atPath:file.path),let info=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isSymbolicLink != true,info.isRegularFile==true,let bytes=info.fileSize else {return false}
        return (1...limit).contains(bytes)
    }
    static func loadLRC(_ file:URL)->LyricSheet {
        guard ["lrc","yrc"].contains(file.pathExtension.lowercased()),regular(file,LyricSheet.limit),let data=try? Data(contentsOf:file) else {return LyricSheet()}
        return LyricSheet.read(data)
    }
    func lyrics() async ->LyricSheet {
        for file in [attached,cloudLRC].compactMap({$0}) {
            let sheet=Self.loadLRC(file)
            if sheet.hasText {return sheet}
        }
        return LyricSheet()
    }
    func install(_ file:URL,replace:Bool) throws {
        guard let dest=attached,["lrc","yrc"].contains(file.pathExtension.lowercased()),
              Self.regular(file,LyricSheet.limit) else {throw SaveProblem.invalid}
        let data=try Data(contentsOf:file)
        guard LyricSheet.read(data).hasText else {throw SaveProblem.invalid}
        _=try Self.store(data,at:dest,replace:replace)
    }
    // Publish a complete file with exclusive creation. A manual change made
    // during an import must win even when the importer already read the source.
    static func store(_ data:Data,at file:URL,replace:Bool=false)throws->Bool {
        let fm=FileManager.default,folder=file.deletingLastPathComponent()
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let info=try folder.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard info.isDirectory==true,info.isSymbolicLink==false else {throw SaveProblem.invalid}
        if replace {try data.write(to:file,options:.atomic);return true}
        guard !fm.fileExists(atPath:file.path) else {return false}
        let temp=folder.appendingPathComponent(".import-"+UUID().uuidString)
        try data.write(to:temp,options:.withoutOverwriting)
        defer {try? fm.removeItem(at:temp)}
        do {try fm.linkItem(at:temp,to:file);return true}
        catch {if fm.fileExists(atPath:file.path) {return false};throw error}
    }
    static let pictureLimit=24*1024*1024
    static func validPicture(_ bytes:Data)->Bool {
        guard (1...pictureLimit).contains(bytes.count),
              let asset=CGImageSourceCreateWithData(bytes as CFData,nil),
              let type=CGImageSourceGetType(asset) as String?,
              type==UTType.jpeg.identifier || type==UTType.png.identifier,
              CGImageSourceGetStatus(asset) == .statusComplete,
              let properties=CGImageSourceCopyPropertiesAtIndex(asset,0,nil) as? [CFString:Any],
              let w=properties[kCGImagePropertyPixelWidth] as? Int,
              let h=properties[kCGImagePropertyPixelHeight] as? Int,
              (1...20000).contains(w),(1...20000).contains(h),w*h<=80000000 else {return false}
        let opts:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
                                  kCGImageSourceThumbnailMaxPixelSize:48,kCGImageSourceShouldCacheImmediately:true]
        return CGImageSourceCreateThumbnailAtIndex(asset,0,opts as CFDictionary) != nil
    }
    func installCover(_ url:URL,replace:Bool=false) async throws->Bool {
        guard let file=attachedCover,Self.regular(url,Self.pictureLimit) else {throw SaveProblem.invalid}
        let bytes=try Data(contentsOf:url)
        guard Self.validPicture(bytes) else {throw SaveProblem.invalid}
        return try Self.store(bytes,at:file,replace:replace)
    }
    private static let cache:NSCache<NSString,NSImage> = {
        let cache=NSCache<NSString,NSImage>()
        cache.countLimit=300;cache.totalCostLimit=14*1024*1024
        return cache
    }()
    // Keep a compact copy for transitions from the wall / record to the table.
    // The UI can use it synchronously, without checking files while scrolling.
    private static let rowArt:NSCache<NSString,NSImage> = {
        let c=NSCache<NSString,NSImage>()
        c.countLimit=192;c.totalCostLimit=4*1024*1024;return c
    }()
    private var rowKey:NSString {(media.path+"|"+artKey) as NSString}
    var cachedRowArt:NSImage? {Self.rowArt.object(forKey:rowKey)}
    private func rememberSmall(_ cg:CGImage) {
        let key=rowKey
        guard Self.rowArt.object(forKey:key)==nil else {return}
        let dimension=CGFloat(max(cg.width,cg.height))
        guard dimension>0 else {return}
        let ratio=min(1,72/dimension)
        let w=max(1,Int((CGFloat(cg.width)*ratio).rounded()))
        let h=max(1,Int((CGFloat(cg.height)*ratio).rounded()))
        let thumb:CGImage
        if ratio>=1 {thumb=cg}
        else {
            guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                    space:pixelSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return}
            ctx.interpolationQuality = .medium
            ctx.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
            guard let result=ctx.makeImage() else {return}
            thumb=result
        }
        Self.rowArt.setObject(NSImage(cgImage:thumb,size:NSSize(width:w,height:h)),forKey:key,cost:thumb.bytesPerRow*h)
    }
    func cover(side:CGFloat) async ->NSImage? {
        let sidecar=[attachedCover,cloudCover].compactMap{$0}.first{Self.regular($0,24*1024*1024)}
        guard let url=sidecar ?? localAudio else {return nil}
        let pixels:Int
        switch side {
        case ...32:pixels=72
        case ...80:pixels=160
        case ...120:pixels=256
        case ...150:pixels=352
        case ...205:pixels=496
        default:pixels=640
        }
        let key=(url.path+"|"+String(pixels)+"|"+String(artworkVersion)) as NSString
        if let saved=Self.cache.object(forKey:key) {return saved}
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:pixels,
                                    kCGImageSourceShouldCacheImmediately:true,kCGImageSourceCreateThumbnailWithTransform:true]
        var source:CGImageSource?
        if sidecar != nil {
            source=CGImageSourceCreateWithURL(url as CFURL,nil)
        } else if url.isFileURL,AudioImport.audioTypes.contains(url.pathExtension.lowercased()),Self.regular(url,Int.max) {
            if let bytes=FLACMetadata.read(url,artwork:true)?.picture {
                source=CGImageSourceCreateWithData(bytes as CFData,nil)
            } else {
                let metadata=(try? await AVURLAsset(url:url).load(.commonMetadata)) ?? []
                if let tag=metadata.first(where:{$0.commonKey == .commonKeyArtwork}),
                   let bytes=try? await tag.load(.dataValue),bytes.count<24*1024*1024 {
                    source=CGImageSourceCreateWithData(bytes as CFData,nil)
                }
            }
        }
        guard !Task.isCancelled,let asset=source,let cg=CGImageSourceCreateThumbnailAtIndex(asset,0,options as CFDictionary) else {return nil}
        let image=NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))
        rememberSmall(cg)
        Self.cache.setObject(image,forKey:key,cost:cg.bytesPerRow*cg.height)
        return image
    }
}
extension Home {
    func notesFor(_ id:String)->SongNotes {
        let catalogID=library.rows[id]?.cloudID ?? library.bins[id]?.cloudID
        let entry=catalogID.flatMap {library.catalog[$0]}
        let file=library.offsets[id].flatMap{offset -> URL? in
            let tune=library.tracks[offset]
            return tune.localID==nil ? nil:tune.url(in:mix.media)
        }
        return SongNotes(id:id,cloudID:catalogID,source:entry?.fileName ?? entry?.protectedName,media:mix.media,localAudio:file,artworkVersion:artworkVersions[id] ?? 0)
    }
    var lyricDelay:TimeInterval {data.collection.delays?[currentTrack.id] ?? 0}
    func setLyricDelay(_ delay:TimeInterval) {
        guard delay.isFinite else {return}
        var shelf=data.collection
        var offsets=shelf.delays ?? [:]
        let key=currentTrack.id
        if abs(delay)<0.01 {offsets.removeValue(forKey:key)}
        else {offsets[key]=min(600,max(-600,delay))}
        shelf.delays=offsets.isEmpty ? nil:offsets
        data.collection=shelf
    }
    func refreshCovers(_ ids:Set<String>) {
        guard !ids.isEmpty else {return}
        var next=artworkVersions
        for id in ids {next[id,default:0] &+= 1}
        artworkVersions=next
        if ids.contains(currentTrack.id) {mediaSync()}
    }
    func pickSongCover(_ id:String) {
        guard let window=scene?.window,let row=library.rows[id],row.status == .local else {return}
        let notes=notesFor(id)
        let panel=NSOpenPanel()
        panel.title="为「"+row.title+"」选择封面"
        panel.message="选择 JPG 或 PNG 图片。只更换这首歌在应用里的封面。"
        panel.prompt="用作封面";panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        panel.allowedContentTypes=[.jpeg,.png]
        panel.beginSheetModal(for:window){[weak self] response in
            guard response == .OK,let file=panel.url else {return}
            Task { @MainActor [weak self] in
                guard let self=self,self.library.rows[id]?.status == .local else {return}
                do {
                    _=try await notes.installCover(file,replace:true)
                    self.refreshCovers([id])
                    self.toast("已更新歌曲封面")
                } catch {self.toast("无法读取封面，请选择 24 MB 以内的 JPG 或 PNG")}
            }
        }
    }
    func pickLyrics() {
        guard let window=scene?.window,library.rows[currentTrack.id]?.canPlay==true else {return}
        let notes=notesFor(currentTrack.id)
        let panel=NSOpenPanel()
        panel.title="为「"+currentTrack.title+"」选择本地歌词"
        panel.message="请选择 LRC 或 YRC 歌词。带逐字时间的歌词会跟随演唱点亮。只更换应用内副本。"
        panel.prompt="使用歌词";panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        panel.allowedContentTypes=["lrc","yrc"].compactMap{UTType(filenameExtension:$0)}
        panel.beginSheetModal(for:window){[weak self] response in
            guard let self=self,response == .OK,let file=panel.url else {return}
            do {
                try notes.install(file,replace:true)
                if self.currentTrack.id==notes.id {self.setLyricDelay(0);self.listening.songDetails=false}
                self.listening.notesRevision &+= 1
                self.toast("已关联本地歌词")
            } catch {self.toast("无法读取歌词，请选含有文字的 LRC 或 YRC 文件")}
        }
    }
}
