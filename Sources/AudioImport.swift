import Foundation
import AVFoundation
import CryptoKit
import UniformTypeIdentifiers

struct TrackSource {
    let title:String
    let artist:String
    let album:String
    let name:String
    let length:Double
}

struct AudioImport {
    static let audioTypes:Set<String> = ["mp3","m4a","flac","wav","aif","aiff","aac","caf"]
    static let otherTypes:Set<String> = ["mp4","mov","m4v","mkv","webm","mpg","mpeg","3gp","m4b","aifc"]
    static let listTypes:Set<String> = ["m3u","m3u8","aflist"]
    static func accepts(_ url:URL)->Bool {
        let ext=url.pathExtension.lowercased()
        if audioTypes.contains(ext) || otherTypes.contains(ext) || listTypes.contains(ext) || ext=="ncm" {return true}
        guard let type=UTType(filenameExtension:ext) else {return false}
        return type.conforms(to:.movie) || type.conforms(to:.audio)
    }
    static func parts(_ raw:String)->(title:String,artist:String) {
        let split=raw.components(separatedBy:" - ")
        if split.count<2 {return (raw,"")}
        return (split.dropFirst().joined(separator:" - "),split[0])
    }
    static func digest(_ url:URL)throws->String {
        var hash=SHA256()
        let input=try FileHandle(forReadingFrom:url)
        defer {try? input.close()}
        while true {
            try Task.checkCancellation()
            let count=try autoreleasepool { () throws -> Int in
                guard let data=try input.read(upToCount:1_048_576),!data.isEmpty else {return 0}
                hash.update(data:data)
                return data.count
            }
            if count==0 {break}
        }
        return hash.finalize().map{String(format:"%02x",$0)}.joined()
    }
    private static func tags(_ file:AVAsset,name:String,seconds:Double) async -> TrackSource {
        var title="",artist="",album=""
        let tags=(try? await file.load(.commonMetadata)) ?? []
        for tag in tags {
            guard let key=tag.commonKey,[AVMetadataKey.commonKeyTitle,.commonKeyArtist,.commonKeyAlbumName].contains(key) else {continue}
            let value=(try? await tag.load(.stringValue))?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            if value.isEmpty {continue}
            if key == .commonKeyTitle {title=value}
            if key == .commonKeyArtist {artist=value}
            if key == .commonKeyAlbumName {album=value}
        }
        if let url=(file as? AVURLAsset)?.url,let native=FLACMetadata.read(url) {
            if title.isEmpty || title==name {title=native.title}
            if artist.isEmpty {artist=native.artist}
            if album.isEmpty {album=native.album}
        }
        let f=parts(name)
        if title.isEmpty || title==name {title=f.title}
        if artist.isEmpty {artist=f.artist}
        return TrackSource(title:String((title.isEmpty ? "未命名唱片":title).prefix(240)),artist:String(artist.prefix(220)),album:String(album.prefix(240)),name:name,length:seconds)
    }
    static func duplicate(_ source:TrackSource,_ all:[Tune],digest:String?=nil)->Tune? {
        if let digest=digest,let exact=all.first(where:{$0.fingerprint==digest}) {return exact}
        let filename=TrackMatch.key(source.name)
        let artist=TrackMatch.key(source.artist)
        return all.first{record in
            if record.localID == nil && !FileManager.default.fileExists(atPath:asset(record.id+".m4a").path) {return false}
            guard abs(record.seconds-source.length)<0.42,TrackMatch.albumsAgree(source.album,record.album) else {return false}
            let who=TrackMatch.key(record.artist)
            if !filename.isEmpty,filename==TrackMatch.key(record.artist+" - "+record.title),!TrackMatch.key(record.title).isEmpty {return true}
            return TrackMatch.sameTitle(source.title,record.title) &&
                (who==artist || artist.isEmpty || record.artist=="本地唱片")
        }
    }
    static func make(_ url:URL,folder:URL,known:[Tune],forcedID:UUID?=nil) async throws -> LocalRecord {
        guard url.isFileURL,accepts(url) else {throw AudioImportIssue.invalidSource}
        let ext=url.pathExtension.lowercased()
        if ext=="ncm" {throw AudioImportIssue.protected}
        let granted=url.startAccessingSecurityScopedResource()
        defer {if granted {url.stopAccessingSecurityScopedResource()}}
        let fm=FileManager.default
        let traits:Set<URLResourceKey>=[.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]
        let before=try url.resourceValues(forKeys:traits)
        guard before.isRegularFile==true,(before.fileSize ?? 0)>0 else {throw AudioImportIssue.unready}
        // Large lossless files can take seconds to probe through AVFoundation
        // on Ventura. A known, byte-identical local copy needs no second probe.
        var checkedHash:String?
        if ["flac","mp3"].contains(ext),known.contains(where:{$0.fingerprint != nil}) {
            let hash=try digest(url)
            checkedHash=hash
            if let existing=known.first(where:{$0.fingerprint==hash}),
               existing.localID==nil || existing.audioURL(in:folder) != nil {
                throw AudioImportIssue.duplicate(existing.id)
            }
        }
        let input=AVURLAsset(url:url)
        let protectedContent=try? await input.load(.hasProtectedContent)
        if protectedContent==true {throw AudioImportIssue.lockedMedia}
        let name=url.deletingPathExtension().lastPathComponent.trimmingCharacters(in:.whitespacesAndNewlines)
        let audio=try? await input.loadTracks(withMediaType:.audio)
        let video=try? await input.loadTracks(withMediaType:.video)
        let first=audio?.first
        let range=try? await first?.load(.timeRange)
        let direct=audioTypes.contains(ext) && (video ?? []).isEmpty &&
            ((audio?.count==1 && video != nil) || (first==nil && ["flac","mp3","wav","aif","aiff"].contains(ext)))
        let testPlayer=direct ? try? AVAudioPlayer(contentsOf:url):nil
        let copyOriginal=direct && testPlayer != nil
        guard let seconds=testPlayer?.duration ?? range?.duration.seconds else {throw AudioImportIssue.noAudio}
        guard seconds.isFinite,seconds>0,seconds<Double(Int32.max) else {throw AudioImportIssue.invalidLength}
        let source=await tags(input,name:name,seconds:seconds)
        try Task.checkCancellation()
        let hash=try checkedHash ?? digest(url)
        try Task.checkCancellation()
        let prior=duplicate(source,known,digest:hash)
        if let prior=prior,prior.localID==nil || prior.audioURL(in:folder) != nil {throw AudioImportIssue.duplicate(prior.id)}
        let id=forcedID ?? prior?.localID ?? UUID()
        let fileType=copyOriginal ? ext:"m4a"
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let tmp=folder.appendingPathComponent(".partial-"+UUID().uuidString+"."+fileType)
        let final=folder.appendingPathComponent(id.uuidString+"."+fileType)
        defer {if fm.fileExists(atPath:tmp.path) {try? fm.removeItem(at:tmp)}}
        if copyOriginal {
            do {try fm.copyItem(at:url,to:tmp)}
            catch {throw AudioImportIssue.copying}
        } else {
            guard let first=first,let range=range else {throw AudioImportIssue.noAudio}
            let untrimmed=audio?.count==1 && protectedContent==false && range.start==CMTime.zero
            try await extract(first,range:range,source:untrimmed ? url:nil,to:tmp)
        }
        try Task.checkCancellation()
        let after=try url.resourceValues(forKeys:traits)
        guard before.fileSize==after.fileSize,
              before.contentModificationDate==after.contentModificationDate else {throw AudioImportIssue.unready}
        if !copyOriginal || fileType=="m4a" {
            let tracks=try await AVURLAsset(url:tmp).load(.tracks)
            guard tracks.count==1,tracks.first?.mediaType == .audio else {throw AudioImportIssue.damaged}
        }
        guard let player=try? AVAudioPlayer(contentsOf:tmp),player.duration>0,player.prepareToPlay(),
              abs(player.duration-seconds)<max(1.0,seconds*0.005) else {throw AudioImportIssue.damaged}
        do {try fm.moveItem(at:tmp,to:final)} catch {throw AudioImportIssue.copying}
        return LocalRecord(id:id,title:source.title,duration:player.duration,
                           artist:source.artist.isEmpty ? nil:source.artist,album:source.album.isEmpty ? nil:source.album,
                           fileType:fileType,originalName:String(url.lastPathComponent.prefix(380)),fingerprint:hash,added:Date())
    }
    // Keep only the first soundtrack. The composition has no video track.
    private static func extract(_ first:AVAssetTrack,range:CMTimeRange,source:URL?,to tmp:URL) async throws {
        // A composition export can drop the leading AAC priming packets on
        // Ventura. Keep the full compressed stream for a plain, single-track
        // source. Edited, multi-track or unsupported movies use AVFoundation.
        if let file=source,["mov","m4v","mp4"].contains(file.pathExtension.lowercased()) {
            do {
                try AACPassthrough.copy(file,duration:range.duration.seconds,to:tmp)
                let parts=try await AVURLAsset(url:tmp).load(.tracks)
                let probe=try AVAudioPlayer(contentsOf:tmp)
                guard parts.count==1,parts.first?.mediaType == .audio,
                      abs(probe.duration-range.duration.seconds)<0.08,probe.prepareToPlay() else {throw AudioImportIssue.damaged}
                return
            } catch is CancellationError {throw CancellationError()}
            catch {
                if FileManager.default.fileExists(atPath:tmp.path) {try FileManager.default.removeItem(at:tmp)}
                try Task.checkCancellation()
            }
        }
        let composition=AVMutableComposition()
        guard let dest=composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else {throw AudioImportIssue.exportFailed}
        try dest.insertTimeRange(range,of:first,at:.zero)
        let descriptions=try await first.load(.formatDescriptions)
        let canCopy=descriptions.contains {description in
            let type=CMFormatDescriptionGetMediaSubType(description)
            return type==kAudioFormatMPEG4AAC || type==kAudioFormatAppleLossless
        }
        let choices=canCopy ? [AVAssetExportPresetPassthrough,AVAssetExportPresetAppleM4A]:[AVAssetExportPresetAppleM4A]
        for preset in choices {
            try Task.checkCancellation()
            guard let session=AVAssetExportSession(asset:composition,presetName:preset),session.supportedFileTypes.contains(.m4a) else {continue}
            session.outputURL=tmp;session.outputFileType = .m4a;session.metadata=[]
            await session.export()
            if session.status == .completed {return}
            if FileManager.default.fileExists(atPath:tmp.path) {try FileManager.default.removeItem(at:tmp)}
        }
        throw AudioImportIssue.exportFailed
    }
}
