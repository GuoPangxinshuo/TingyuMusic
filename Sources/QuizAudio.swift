import AVFoundation
import Combine
import Foundation

enum QuizLevel:String, CaseIterable {
    case ten="10", five="5", two="2", half="0.5"
    var seconds:Double { Double(rawValue)! }
    var label:String { rawValue+" 秒" }
}

// Decode only one short region of a local file, off the main thread. Replays
// use exactly the same samples. No export and no second library playback clock.
private final class QuizAudio {
    static let worker=DispatchQueue(label:"studio.afterclass.quiz",qos:.userInitiated)
    static func read(_ url:URL,level:QuizLevel)->AVAudioPCMBuffer? {
        guard url.isFileURL,let file=try? AVAudioFile(forReading:url) else {return nil}
        let format=file.processingFormat,rate=format.sampleRate
        guard (8_000...192_000).contains(rate),(1...2).contains(format.channelCount) else {return nil}
        let count=AVAudioFrameCount((rate*level.seconds).rounded())
        let room=file.length-AVAudioFramePosition(count)
        guard room>=0,let clip=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:count) else {return nil}
        file.framePosition=AVAudioFramePosition(Double(room)*Double.random(in:0.15...0.76))
        // A seek may leave the first read short by part of a decoder packet.
        // Complete it from the same cursor, keeping the exact requested duration.
        do {try file.read(into:clip,frameCount:count)} catch {return nil}
        guard let samples=clip.floatChannelData else {return nil}
        var filled=clip.frameLength
        if filled<count {
            guard let tail=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:count-filled) else {return nil}
            while filled<count {
                do {try file.read(into:tail,frameCount:count-filled)} catch {return nil}
                guard tail.frameLength>0,let next=tail.floatChannelData else {return nil}
                for channel in 0..<Int(format.channelCount) {
                    samples[channel].advanced(by:Int(filled)).update(from:next[channel],count:Int(tail.frameLength))
                }
                filled+=tail.frameLength
            }
            clip.frameLength=filled
        }
        // A tiny ramp on both cuts prevents a click, even for the half-second round.
        let edge=Int(rate*0.009)
        for channel in 0..<Int(format.channelCount) {
            for i in 0..<edge {
                let gain=Float(i)/Float(edge)
                samples[channel][i] *= gain
                samples[channel][Int(count)-1-i] *= gain
            }
        }
        return clip
    }

    private let engine=AVAudioEngine()
    private let source=AVAudioPlayerNode()
    private var observer:NSObjectProtocol?
    init(_ clip:AVAudioPCMBuffer) {
        engine.attach(source)
        engine.connect(source,to:engine.mainMixerNode,format:clip.format)
        engine.mainMixerNode.outputVolume=0
    }
    func volume(_ state:RoomState) {
        engine.mainMixerNode.outputVolume=runQA || state.isMuted ? 0 : Float(min(1,max(0,state.volume)))
    }
    func play(_ clip:AVAudioPCMBuffer,finished:@escaping ()->Void)->Bool {
        guard engine.outputNode.outputFormat(forBus:0).channelCount>0 else {return false}
        do {try engine.start()} catch {return false}
        observer=NotificationCenter.default.addObserver(forName:.AVAudioEngineConfigurationChange,
            object:engine,queue:.main) { _ in finished() }
        source.scheduleBuffer(clip,completionCallbackType:.dataPlayedBack) { _ in
            DispatchQueue.main.async {finished()}
        }
        source.play()
        return true
    }
    deinit {
        if let observer=observer {NotificationCenter.default.removeObserver(observer)}
        source.stop()
        engine.stop()
    }
}

struct QuizRound {
    let song:Tune
    let options:[Tune]
    let clip:AVAudioPCMBuffer
    let player:Int
    var picked:String?
    var correct:Bool {picked==song.id}
}

final class SongQuiz:ObservableObject {
    @Published private(set) var level=QuizLevel.five
    @Published private(set) var doubles=false
    @Published private(set) var round:QuizRound?
    @Published private(set) var loading=false
    @Published private(set) var audible=false
    @Published private(set) var message=""
    @Published private(set) var streak=[0,0]
    @Published private(set) var scores=[0,0]
    @Published private(set) var answered=0
    private var used=Set<String>()
    private var unavailable=Set<String>()
    private var audio:QuizAudio?
    private var resumeID:String?
    private var deadline:Date?
    private var serial=0
    private var turn:Int {doubles ? answered%2 : 0}
    var active:Bool {loading || round != nil || answered>0}

    func choose(_ next:QuizLevel,doubles:Bool) {
        guard !active else {return}
        level=next
        self.doubles=doubles
        message=""
    }
    func best(_ m:Home)->Int {m.data.quizBests?[level.rawValue] ?? 0}

    static func pool(_ index:MusicIndex,level:QuizLevel,excluding:Set<String> = [])->[Tune] {
        var names=Set<String>()
        return index.tracks.filter { song in
            guard index.rows[song.id]?.canPlay==true,!excluding.contains(song.id),
                  song.seconds.isFinite,song.seconds>=level.seconds else {return false}
            let name=TrackMatch.key(song.title)
            return !name.isEmpty && names.insert(name).inserted
        }
    }

    func next(_ m:Home) {
        guard !loading,(round==nil || round?.picked != nil),!m.opening else {return}
        let pool=Self.pool(m.library,level:level,excluding:unavailable)
        guard pool.count>=4 else {
            finish(m)
            message="需要 4 首歌名不同、时长至少 \(level.label) 的本地歌曲。"
            return
        }
        stop()
        let last=round.map {TrackMatch.key($0.song.title)}
        var fresh=pool.filter {!used.contains(TrackMatch.key($0.title))}
        if fresh.isEmpty {
            used.removeAll()
            fresh=pool.filter {TrackMatch.key($0.title) != last}
        }
        guard let song=fresh.randomElement() else {return}
        let options=(Array(pool.filter {$0.id != song.id}.shuffled().prefix(3))+[song]).shuffled()
        pauseMain(m)
        loading=true
        message=""
        let key=serial,level=self.level,media=m.mix.media
        QuizAudio.worker.async { [weak self,weak m] in
            let clip=song.audioURL(in:media).flatMap {QuizAudio.read($0,level:level)}
            DispatchQueue.main.async { [weak self,weak m] in
                guard let self=self,let m=m,self.serial==key else {return}
                self.loading=false
                guard !m.playing,!m.opening else {self.interrupt();return}
                guard let clip=clip,m.library.rows[song.id]?.canPlay==true else {
                    self.unavailable.insert(song.id)
                    self.message="这段音频读不出来，请换一首。"
                    self.restore(m)
                    return
                }
                self.round=QuizRound(song:song,options:options,clip:clip,player:self.turn)
                self.used.insert(TrackMatch.key(song.title))
                self.replay(m)
            }
        }
    }
    func replay(_ m:Home) {
        guard let question=round,!loading,!m.opening else {return}
        stop()
        pauseMain(m)
        message=""
        let output=QuizAudio(question.clip)
        output.volume(m.data)
        let key=serial
        audio=output
        audible=output.play(question.clip) { [weak self] in
            guard let self=self,self.serial==key else {return}
            self.stop()
        }
        if !audible {
            audio=nil
            message="请检查声音输出设备后重听。"
        }
    }
    func updateVolume(_ m:Home) {audio?.volume(m.data)}
    func answer(_ id:String,in m:Home) {
        guard var question=round,!loading,question.picked==nil,
              question.options.contains(where:{$0.id==id}) else {return}
        stop()
        message=""
        question.picked=id
        let player=question.player
        if question.correct {
            scores[player]+=1
            streak[player]+=1
            if streak[player]>best(m) {
                var records=m.data.quizBests ?? [:]
                records[level.rawValue]=streak[player]
                m.data.quizBests=records
            }
        } else {streak[player]=0}
        answered+=1
        round=question
    }
    func stop() {
        serial &+= 1
        audio=nil
        audible=false
        loading=false
    }
    // The main transport has priority. Never restart an older track after a
    // manual skip, an elapsed sleep timer or a newly started playback session.
    func interrupt() {
        stop()
        resumeID=nil
        deadline=nil
    }
    private func pauseMain(_ m:Home) {
        guard m.playing else {return}
        resumeID=m.currentTrack.id
        deadline=m.musicDeadline
        m.togglePlay()
    }
    func updateDeadline(_ next:Date?) {
        if next==nil,let old=deadline,old<=Date() {interrupt()}
        deadline=next
    }
    private func restore(_ m:Home) {
        defer {resumeID=nil;deadline=nil}
        guard let id=resumeID,m.currentTrack.id==id,m.mix.selected==id,
              !m.playing,!m.opening,m.library.rows[id]?.canPlay==true,
              deadline.map({$0>Date()}) ?? true else {return}
        m.playing=m.mix.play(m.data)
        m.mediaSync()
    }
    func finish(_ m:Home) {
        stop()
        restore(m)
        round=nil
        message=""
        answered=0
        streak=[0,0]
        scores=[0,0]
        used.removeAll()
        unavailable.removeAll()
    }
}
