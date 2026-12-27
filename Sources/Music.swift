import Foundation
import AppKit
import AVFoundation
import UniformTypeIdentifiers

struct LocalRecord: Codable, Equatable, Identifiable {
    let id: UUID
    var title: String
    let duration: Double
    var artist:String?
    var album:String?
    var fileType:String?
    var originalName:String?
    var fingerprint:String?
    var added:Date?
    var tune: Tune {
        Tune(id:id.uuidString,title:title,artist:artist ?? "本地唱片",seconds:duration,localID:id,
             album:album ?? "",fileType:fileType ?? "m4a",fingerprint:fingerprint)
    }
}
struct Tune: Identifiable {
    let id:String
    let title:String
    let artist:String
    let seconds:Double
    var localID:UUID?
    var album = ""
    var fileType = "m4a"
    var fingerprint:String?
    func url(in dir:URL)->URL {
        if let uuid = localID { return dir.appendingPathComponent(uuid.uuidString+"."+(AudioImport.audioTypes.contains(fileType) ? fileType:"m4a")) }
        return asset(id+".m4a")
    }
    func archived(in dir:URL)->URL {
        url(in:dir.appendingPathComponent("已移除",isDirectory:true))
    }
    // A previous autosave can still refer to a track moved out of the library.
    // Check only the matching UUID in this app's own archive.
    func audioURL(in dir:URL)->URL? {
        let normal = url(in:dir)
        let fm = FileManager.default
        if fm.fileExists(atPath:normal.path) {return normal}
        guard localID != nil else {return nil}
        let removed = archived(in:dir)
        return fm.fileExists(atPath:removed.path) ? removed:nil
    }
}
final class Mix: NSObject, AVAudioPlayerDelegate {
    static let builtins = [
        Tune(id:"Alone",title:"Alone",artist:"Marshmello",seconds:199.43473922902496,localID:nil)
    ]
    let media:URL
    let nextSong=NextSong()
    private(set) var music: AVAudioPlayer?
    private var tone: TonePlayer?
    private let fader = SongFader()
    var blending: Bool { fader.blending }
    var output: SongOutput? {
        if let tone = tone { return tone }
        return music
    }
    var speed:Float=1 { didSet {if speed != oldValue {latestSeek=nil}} }
    private var openedStamp:NextSong.Stamp?
    var selected = ""
    private var latestSeek:(at:TimeInterval,target:TimeInterval)?
    private(set) var muted = false
    var advance:(()->Void)?
    var failed:(()->Void)?
    var replaced:(()->Void)?
    init(folder:URL) {media = folder.appendingPathComponent("Records",isDirectory:true)}
    func loadURL(_ url:URL) -> AVAudioPlayer? {
        guard let player = try? AVAudioPlayer(contentsOf:url) else {return nil}
        if runQA {player.volume = 0}
        return player
    }
    func preloadIfNeeded(_ data:RoomState) {
        guard let pos=data.savedSeconds,pos>0,data.record.fileType.lowercased() != "flac" else {return}
        _ = prepare(data)
    }
    func prepare(_ data:RoomState)->Bool {
        let record = data.record
        if music == nil || selected != record.id {
            reset()
            guard openDeck(data, overlap: 0) else { return false }
            if let audio = output, let offset = data.savedSeconds, offset > 0, offset < audio.duration - 0.02 {
                audio.currentTime = offset
            }
        }
        fader.update(data)
        return output != nil
    }

    private func graph(_ file: AVAudioFile, profile: SoundProfile) -> TonePlayer? {
        guard let player = TonePlayer(file, bands: profile.bands) else { return nil }
        player.rate = speed
        player.completed = { [weak self, weak player] success in
            guard let self = self, let player = player, player === self.tone else { return }
            if success { self.advance?() }
            else if !self.usePlain(resume: true) { self.failed?() }
            else { self.replaced?() }
        }
        return player
    }
    // Only commit an overlap after the incoming decoder starts silently.
    // Failure leaves the original deck and its end callback intact.
    func openDeck(_ data: RoomState, overlap: TimeInterval) -> Bool {
        let record = data.record
        let settings = data.extras.sound
        guard let file = record.audioURL(in: media) else { return false }
        let decoded = nextSong.decoded
        let measured = nextSong.gain
        let prepared = nextSong.take(record.id, file: file)
        guard let plain = prepared ?? (overlap > 0 ? nil : loadURL(file)) else { return false }
        if !plain.enableRate { plain.enableRate = true }
        plain.rate = speed
        plain.volume = 0
        var eq: TonePlayer?
        if settings.enabled, let audio = (prepared != nil ? decoded : nil) ?? (try? AVAudioFile(forReading:file)) {
            eq = graph(audio, profile: settings)
        }
        if overlap > 0 {
            if let graph = eq, !graph.play() { eq = nil }
            if eq == nil && !plain.play() { return false }
        }
        music?.delegate = nil
        latestSeek = nil
        let outgoing = output
        music = plain
        tone = eq
        if eq == nil { plain.delegate = self }
        selected = record.id
        openedStamp = NextSong.Stamp(file)
        withExtendedLifetime(outgoing) {
            if let active = output {
                fader.attach(active, data:data, overlap:overlap, measured:prepared == nil ? nil : measured)
            }
        }
        return true
    }

    private func usePlain(resume: Bool) -> Bool {
        guard let plain = music, let eq = tone else { return false }
        let time = eq.currentTime
        eq.stop()
        tone = nil
        plain.rate = speed
        plain.currentTime = min(time, max(0, plain.duration - 0.05))
        plain.delegate = self
        fader.replace(plain)
        return !resume || plain.play()
    }

    func changeSound(_ data: RoomState) -> Bool {
        let settings = data.extras.sound
        guard let plain = music else { return true }
        if settings.fade == 0 { fader.finishBlend() }
        nextSong.prepareLevel(settings.leveling)
        fader.update(data)
        if let eq = tone {
            if settings.enabled { eq.update(settings.bands) }
            else { return usePlain(resume: eq.isPlaying) }
        } else if settings.enabled, let url = plain.url,
                  let file = try? AVAudioFile(forReading: url), let eq = graph(file, profile: settings) {
            latestSeek = nil
            let resume = plain.isPlaying
            plain.delegate = nil
            plain.pause()
            eq.currentTime = plain.currentTime
            tone = eq
            fader.replace(eq)
            if resume && !eq.play() { return usePlain(resume: true) }
        }
        return true
    }
    // Called only when restoring a confirmed backup. An unavailable archive
    // cannot prevent restoring other tracks. Never overwrite a file.
    func recoverRecords(_ records:[LocalRecord])->Int {
        let fm = FileManager.default
        var missing = 0
        for local in records {
            let tune = local.tune
            let dest = tune.url(in:media)
            if fm.fileExists(atPath:dest.path) {continue}
            let previous = tune.archived(in:media)
            if fm.fileExists(atPath:previous.path) {
                try? fm.moveItem(at:previous,to:dest)
            }
            if tune.audioURL(in:media) == nil {missing += 1}
        }
        return missing
    }
    // A restart is a rewind when the exact file is still open. Reopening
    // a large FLAC here repeats its expensive indexing for no benefit.
    func canRewind(_ record:Tune)->Bool {
        guard selected==record.id,let music=music,let file=record.audioURL(in:media),
              file.path==music.url?.path,let openedStamp=openedStamp else {return false}
        return openedStamp==NextSong.Stamp(file)
    }
    func reset(){
        openedStamp=nil
        latestSeek=nil
        fader.clear()
        tone?.stop()
        tone = nil
        music?.delegate = nil
        music?.stop()
        selected = ""
        music = nil
    }
    func pause() {
        latestSeek=nil
        fader.finishBlend()
        output?.pause()
    }
    func position(_ time:TimeInterval,resume:Bool)->Bool {
        guard let player=output,time.isFinite else {return false}
        fader.finishBlend()
        latestSeek=nil
        let target=max(0,min(time,player.duration-0.05))
        if resume {player.pause()}
        player.currentTime=target
        guard resume else {return true}
        if tone == nil { latestSeek=(ProcessInfo.processInfo.systemUptime,target) }
        if player.play() {return true}
        latestSeek = nil
        return usePlain(resume: true)
    }
    func play(_ data:RoomState)->Bool {
        guard prepare(data) else {return false}
        if output?.play() == true { return true }
        return usePlain(resume: true)
    }
    func updateMusicVolume(_ data:RoomState) {fader.update(data)}
    func refresh(_ data:RoomState) {
        muted = data.isMuted
        fader.update(data)
    }
    func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool){
        guard player === music, tone == nil else {return}
        #if TEST_ROOM
        if runQA && ProcessInfo.processInfo.environment["TRACE_AUDIO"] != nil {
            print("end event",flag,"position",player.currentTime,"duration",player.duration,"playing",player.isPlaying,"time",Date())
        }
        #endif
        // A seek can end a previous buffer just as a new one starts. Do not
        // skip the song when that callback arrives well before its real end.
        let seek=latestSeek
        latestSeek=nil
        if flag,let seek=seek,
           ProcessInfo.processInfo.systemUptime-seek.at < min(3,(player.duration-seek.target)/max(0.5,Double(speed))-0.9) {
            guard !player.isPlaying else {return}
            guard let url=player.url,let resumed=loadURL(url) else {failed?();return}
            player.delegate=nil
            resumed.enableRate=true;resumed.rate=speed
            resumed.volume=player.volume
            resumed.currentTime=seek.target
            resumed.delegate=self
            music=resumed
            fader.replace(resumed)
            if resumed.play() {replaced?()} else {failed?()}
            return
        }
        if flag {advance?()} else {failed?()}
    }
    func audioPlayerDecodeErrorDidOccur(_ player:AVAudioPlayer,error:Error?) {
        if player === music && tone == nil { failed?() }
    }
}

enum AudioImportIssue:LocalizedError {
    case noAudio, invalidLength, invalidSource, duplicate(String), exportFailed, damaged, protected, lockedMedia, copying, unready
    var errorDescription:String? {
        switch self {
        case .noAudio:return "文件里没有可用的音轨"
        case .invalidLength:return "音轨时长无效"
        case .invalidSource:return "请选择本地的音乐或视频文件"
        case .duplicate:return "这首已在歌单里"
        case .exportFailed:return "这个文件暂时无法转成音频"
        case .damaged:return "无法播放，请检查文件是否完整"
        case .protected:return "需要用网易云打开"
        case .lockedMedia:return "受保护的文件需通过原应用打开"
        case .copying:return "无法复制，请检查磁盘空间和权限"
        case .unready:return "文件还在写入，下载完再试"
        }
    }
}

extension Home {
    func setMuted(_ value:Bool){
        guard value != data.isMuted else {return}
        data.masterMuted = value
        mix.refresh(data)
        mediaSync()
        toast(value ? "已静音 · 按 M 恢复声音":"已恢复声音",seconds:1.6)
    }
    func toggleMute(){setMuted(!data.isMuted)}
    var resumePosition:Double? {
        guard let player = mix.output,mix.selected == currentTrack.id else {return data.savedSeconds}
        let pos = player.currentTime
        return pos > 1 && pos < player.duration-1 ? pos:nil
    }
    func capturePosition(){
        let next = resumePosition
        if data.savedSeconds != next {data.savedSeconds = next}
    }
    func seek(_ seconds:Double) {
        guard seconds.isFinite else {return}
        defer {seekRevision &+= 1}
        if let p=activePhrase, !p.contains(seconds) {clearPhrase()}
        if opening || (!playing && currentTrack.fileType.lowercased()=="flac" && mix.output==nil) {
            data.savedSeconds=min(max(0,currentTrack.seconds-0.05),max(0,seconds))
            return
        }
        guard mix.prepare(data),mix.output != nil else {return}
        #if TEST_ROOM
        if runQA && ProcessInfo.processInfo.environment["TRACE_AUDIO"] != nil,let player=mix.output {
            print("seek requested",seconds,"from",player.currentTime,"playing",player.isPlaying,"duration",player.duration)
        }
        #endif
        guard mix.position(seconds,resume:playing) else {musicFailed();return}
        if !playing {capturePosition()}
        listeningClock.sync(self);schedulePhrase();scheduleFade();systemTransport.sync(self)
    }
}
