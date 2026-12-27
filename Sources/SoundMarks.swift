import Foundation
import AVFoundation

// Points and excerpts are references to a local recording. No copy of the
// audio or lyric text is embedded in the save, the playlist, or a backup.
struct SoundMark: Codable, Equatable, Identifiable {
    let id:UUID
    let track:String
    let start:Double
    let end:Double?
    var name:String

    static func valid(_ values:[SoundMark]?)->Bool {
        guard let values=values else {return true}
        guard values.count<=4096,Set(values.map(\.id)).count==values.count else {return false}
        return values.allSatisfy { item in
            guard item.start.isFinite,(0...1_000_000).contains(item.start),
                  item.name.count<=72,item.name.utf8.count<=576,
                  !item.name.unicodeScalars.contains(where:{$0.value<32}),
                  UUID(uuidString:item.track) != nil || Mix.retiredIDs.contains(item.track) || Mix.builtins.contains(where:{$0.id==item.track}) else {return false}
            return item.end.map{$0.isFinite && $0<=1_000_000 && $0-item.start>=SongPhrase.minimum-0.0001} ?? true
        }
    }
    func matches(_ song:String,_ a:Double,_ b:Double?)->Bool {
        guard song==track,abs(start-a)<0.12 else {return false}
        if let left=end,let right=b {return abs(left-right)<0.12}
        return end==nil && b==nil
    }
    var times:String {
        CueClock.stamp(start)+(end.map{" – "+CueClock.stamp($0)} ?? "")
    }
    var title:String {name.isEmpty ? (end==nil ? "时间标记":"循环片段"):name}
    static func clean(_ text:String)->String {
        let line=String(text.prefix(72)).components(separatedBy:.controlCharacters).joined(separator:" ")
        var result=String(line.prefix(72)).trimmingCharacters(in:.whitespacesAndNewlines)
        while result.utf8.count>576 {result.removeLast()}
        return result
    }
}
enum CueClock {
    static func stamp(_ seconds:Double)->String {
        let t=Int((max(0,min(1_000_000,seconds.isFinite ? seconds:0))*10).rounded())
        return String(format:"%02d:%02d.%d",t/600,(t/10)%60,t%10)
    }
    static func speed(_ rate:Double)->String {
        if rate==1 {return "1×"}
        return String(rate)+"×"
    }
}

struct SongPhrase:Equatable {
    static let minimum=0.75
    let track:String
    let start:Double
    let end:Double?
    func contains(_ time:Double)->Bool {
        start-0.0001<=time && time<(end ?? .infinity)
    }
    static func bounds(track:String,_ a:Double,_ b:Double,duration:Double)->SongPhrase? {
        guard a.isFinite,b.isFinite,duration.isFinite,duration>0 else {return nil}
        let start=max(0,min(a,b)),end=min(duration,max(a,b))
        guard end-start>=minimum-0.0001 else {return nil}
        return SongPhrase(track:track,start:start,end:end)
    }
}
enum StudioPage:String, CaseIterable {
    case meter="声谱台", saved="我的片段", words="搜歌词", history="听歌记录"
    var symbol:String {
        switch self {
        case .meter:return "as.meter"
        case .saved:return "as.clips"
        case .words:return "as.words"
        case .history:return "as.history"
        }
    }
}

extension Home {
    static let speeds:[Double]=[0.5,0.75,0.9,1,1.1,1.25,1.5,1.75,2]
    var soundDuration:Double {
        let raw=(mix.selected==currentTrack.id ? mix.output?.duration:nil) ?? currentTrack.seconds
        return raw.isFinite && raw>0 ? raw:0
    }
    var soundPosition:Double {
        let raw=(mix.selected==currentTrack.id ? mix.output?.currentTime:nil) ?? data.savedSeconds ?? 0
        return min(soundDuration,max(0,raw.isFinite ? raw:0))
    }
    var activePhrase:SongPhrase? {
        guard let range=phrase,range.track==currentTrack.id,range.end != nil else {return nil}
        return range
    }
    func setSpeed(_ speed:Double) {
        guard Home.speeds.contains(speed) else {return}
        playbackRate=speed
        mix.speed=Float(speed)
        mix.output?.rate=Float(speed)
        scheduleFade()
        schedulePhrase()
        systemTransport.sync(self)
    }
    func clearPhrase() {
        guard phrase != nil || phraseDeadline != nil else {return}
        phraseDeadline?.cancel();phraseDeadline=nil
        phrase=nil
        if playing {planNextSong()}
    }
    func stepPhrase() {
        if activePhrase != nil {clearPhrase();toast("已关闭片段循环");return}
        if let anchor=phrase {
            if !selectPhrase(anchor.start,soundPosition) {toast("两点至少间隔 0.75 秒")}
        } else {
            setA(soundPosition)
        }
    }
    func setA(_ time:Double) {
        guard time.isFinite,soundDuration>=SongPhrase.minimum else {return}
        clearPhrase()
        let start=max(0,min(time,soundDuration-SongPhrase.minimum))
        phrase=SongPhrase(track:currentTrack.id,start:start,end:nil)
        if !listening.studio {toast("已标记 A 点  ·  再按 ⇧⌘B 设置终点")}
    }
    @discardableResult func selectPhrase(_ a:Double,_ b:Double)->Bool {
        guard let span=SongPhrase.bounds(track:currentTrack.id,a,b,duration:soundDuration) else {return false}
        phrase=span
        if !opening {mix.nextSong.clear()}
        seek(span.start)
        return true
    }
    // Only a live loop owns a deadline. Normal playback, paused playback,
    // and a lone A marker never keep a timer running in the background.
    func schedulePhrase() {
        phraseDeadline?.cancel();phraseDeadline=nil
        guard let selection=activePhrase,let end=selection.end,playing,!opening,
              let song=mix.output,mix.selected==selection.track else {return}
        // At EOF AVAudioPlayer can roll its position back to zero before
        // delivering its delegate callback. Leave a small output-buffer
        // margin only at that edge. Other B points keep their exact target.
        let rate=max(0.5,playbackRate)
        let target=min(end,song.duration-min(0.075,0.045*rate))
        let remaining=(target-song.currentTime)/rate
        let task=DispatchWorkItem { [weak self,weak song] in
            guard let self=self,let p=song,p===self.mix.output,
                  self.playing,self.activePhrase==selection else {return}
            // The output device may have paused, the system may have slept,
            // or a hardware seek may have moved the clock after scheduling.
            if !p.isPlaying {return}
            let t=p.currentTime
            if t>=selection.start-0.06 && t+0.008<target {self.schedulePhrase();return}
            self.seek(selection.start)
        }
        phraseDeadline=task
        DispatchQueue.main.asyncAfter(deadline:.now()+max(0.016,remaining),execute:task)
    }
    func restartPhraseAtEnd()->Bool {
        guard let span=activePhrase else {return false}
        if let player=mix.output,!player.isPlaying {player.stop()}
        seek(span.start)
        return true
    }
    // A calibrated lyric is a natural pair of A/B points. Ignore duplicate
    // or split timestamps that would produce an unusably short loop.
    func lyricSpan(_ sheet:LyricSheet,_ cue:LyricCue)->SongPhrase? {
        let delay=lyricDelay,start=max(0,cue.time+delay)
        let next=sheet.cues.dropFirst(max(0,min(sheet.cues.count,cue.id+1)))
            .first(where:{$0.time+delay-start >= SongPhrase.minimum})
        let stop=min(soundDuration,next.map{$0.time+delay} ?? soundDuration)
        guard stop>start else {return nil}
        return SongPhrase.bounds(track:currentTrack.id,start,stop,duration:soundDuration)
    }
    func loopLine(_ sheet:LyricSheet,_ cue:LyricCue) {
        guard let span=lyricSpan(sheet,cue),let stop=span.end else {toast("这句歌词没有足够的时间标记");return}
        if activePhrase==span {clearPhrase();return}
        if selectPhrase(span.start,stop),!playing && !opening {togglePlay()}
    }
    func saveLine(_ sheet:LyricSheet,_ cue:LyricCue) {
        guard let span=lyricSpan(sheet,cue) else {toast("这句歌词没有足够的时间标记");return}
        _=saveExcerpt(span.start,end:span.end,name:"第 \(cue.id+1) 句")
    }
    var visibleMarks:[SoundMark] {
        let index=library
        return (data.passages ?? []).filter {index.rows[$0.track]?.canPlay==true}
    }
    func saveMoment() {
        _=saveExcerpt(activePhrase?.start ?? soundPosition,end:activePhrase?.end)
    }
    @discardableResult func saveExcerpt(_ start:Double,end:Double?,name:String="")->SoundMark? {
        let key=currentTrack.id
        guard start.isFinite,end?.isFinite != false,soundDuration>0,library.rows[key]?.canPlay==true else {return nil}
        let a=min(max(0,start),max(0,soundDuration-0.05))
        let b=end.map{min(soundDuration,$0)}
        if let b=b, b-a<SongPhrase.minimum-0.0001 {return nil}
        var entries=data.passages ?? []
        if let prior=entries.first(where:{$0.matches(key,a,b)}) {
            toast("已经在我的片段里了");return prior
        }
        let new=SoundMark(id:UUID(),track:key,start:a,end:b,name:SoundMark.clean(name))
        guard entries.count<4096,SoundMark.valid([new]) else {toast("请先整理已有的片段");return nil}
        entries.insert(new,at:0)
        data.passages=entries
        toast((b==nil ? "已收藏此刻  ·  ":"已收藏片段  ·  ")+new.times,seconds:1.7)
        return new
    }
    func renameMark(_ id:UUID,_ name:String) {
        guard var marks=data.passages,let i=marks.firstIndex(where:{$0.id==id}) else {return}
        marks[i].name=SoundMark.clean(name);data.passages=marks
    }
    func removeMark(_ id:UUID) {
        guard var marks=data.passages,let index=marks.firstIndex(where:{$0.id==id}) else {return}
        removedMark=(marks.remove(at:index),index)
        data.passages=marks.isEmpty ? nil:marks
    }
    func undoRemoveMark() {
        guard let (mark,i)=removedMark else {return}
        removedMark=nil
        var marks=data.passages ?? []
        guard marks.count<4096,!marks.contains(where:{$0.id==mark.id || $0.matches(mark.track,mark.start,mark.end)}),library.rows[mark.track]?.canPlay==true else {return}
        marks.insert(mark,at:min(i,marks.count));data.passages=marks
    }
    func playMark(_ mark:SoundMark) {
        guard library.rows[mark.track]?.canPlay==true else {toast("这首歌已不在本地音乐库");return}
        clearPhrase()
        playID(mark.track,start:mark.start)
        if let end=mark.end,mark.track==currentTrack.id,(playing || opening),
           let span=SongPhrase.bounds(track:mark.track,mark.start,end,duration:soundDuration) {
            phrase=span
            if !opening {mix.nextSong.clear()}
            schedulePhrase()
        }
        guard playing || opening else {return}
        if listening.studio {listening.studioPage = .meter}
        else {showStudio()}
    }
    func playLyric(_ key:String,_ time:Double?) {
        guard library.rows[key]?.canPlay==true else {toast("这首歌无法在本地播放");return}
        clearPhrase()
        playID(key,start:max(0,time ?? 0))
        listening.songDetails=false
        showPlayer(true)
    }
}
