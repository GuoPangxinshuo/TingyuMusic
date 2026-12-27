import AppKit
import Foundation
import AVFoundation

// The clock measures wall time spent playing. Seeking never supplies a
// number of listened seconds and rate does not multiply listened time.
// Like the rest of Home this class is used only on the main thread.
final class ListeningClock {
    private struct Slice {
        let key:String
        let seconds:Double
        let date:Date
        func apply(to log:inout ListeningLog) {
            log.credit(key,seconds:seconds,ending:date)
        }
    }
    private struct Anchor {
        let key:String
        let began:TimeInterval
        func elapsed(_ now:TimeInterval,_ date:Date)->Slice? {
            let delta=now-began
            return delta>0 && delta.isFinite ? Slice(key:key,seconds:delta,date:date):nil
        }
    }
    private var current:Anchor?
    private var uncommitted=[Slice]()
    private var checkpoint:DispatchWorkItem?
    private var enqueued=false
    private(set) var asleep=false
    var counting:Bool {current != nil}
    deinit {checkpoint?.cancel()}

    private func active(_ m:Home)->String? {
        guard m.recordListening,!asleep,!m.data.isMuted,m.data.volume>0,
              m.playing,!m.opening,m.mix.selected==m.currentTrack.id,
              let audio=m.mix.output,audio.isPlaying else {return nil}
        return m.mix.selected
    }

    private func move(_ next:String?,at now:TimeInterval,ending date:Date) {
        if let span=current?.elapsed(now,date) {uncommitted.append(span)}
        current=next.map{Anchor(key:$0,began:now)}
    }
    private func watch(_ m:Home) {
        if current==nil {checkpoint?.cancel();checkpoint=nil;return}
        guard checkpoint==nil else {return}
        // Persist periodically even with the main window hidden. No
        // per-second disk traffic and no idle playback monitor.
        let check=DispatchWorkItem { [weak self,weak m] in
            guard let self=self,let m=m else {return}
            self.checkpoint=nil
            self.persist(m)
        }
        checkpoint=check
        DispatchQueue.main.asyncAfter(deadline:.now()+20,execute:check)
    }
    func sync(_ m:Home) {
        let key=active(m)
        guard key != current?.key else {return}
        move(key,at:ProcessInfo.processInfo.systemUptime,ending:Date())
        watch(m)
        // State changes can originate within a data.didSet (mute, volume,
        // or a track handoff). Never re-enter that property in the setter.
        if !uncommitted.isEmpty && !enqueued {
            enqueued=true
            DispatchQueue.main.async { [weak self,weak m] in
                guard let self=self,let m=m else {return}
                self.enqueued=false
                self.drain(m)
            }
        }
    }
    private func drain(_ m:Home) {
        guard !uncommitted.isEmpty else {return}
        var log=m.data.listeningLog ?? ListeningLog()
        for slice in uncommitted {slice.apply(to:&log)}
        uncommitted.removeAll(keepingCapacity:true)
        if log.totalSeconds>0 {m.data.listeningLog=log}
    }
    func persist(_ m:Home) {
        move(active(m),at:ProcessInfo.processInfo.systemUptime,ending:Date())
        watch(m)
        drain(m)
    }
    func snapshot(_ saved:ListeningLog?)->ListeningLog? {
        guard !uncommitted.isEmpty || current != nil else {return saved}
        var copy=saved ?? ListeningLog()
        for slice in uncommitted {slice.apply(to:&copy)}
        current?.elapsed(ProcessInfo.processInfo.systemUptime,Date())?.apply(to:&copy)
        return copy.totalSeconds>0 ? copy:nil
    }
    func sleep(_ m:Home) {
        asleep=true
        persist(m)
    }
    func wake(_ m:Home) {
        asleep=false
        sync(m)
    }
    func reset() {
        checkpoint?.cancel();checkpoint=nil
        uncommitted.removeAll();current=nil
    }
}

extension Home {
    var recordListening:Bool {data.doNotTrack != true}
    func setRecording(_ enabled:Bool) {
        guard recordListening != enabled else {return}
        data.doNotTrack=enabled ? nil:true
        listeningClock.persist(self)
        toast(enabled ? "已继续记录听歌时长":"已暂停记录，原有时长保留")
    }
    func listeningReport(_ period:ListeningPeriod,at date:Date=Date())->ListeningSummary {
        let log=listeningClock.snapshot(data.listeningLog) ?? ListeningLog()
        return log.summary(period,now:date)
    }
    func clearListeningReport() {
        listeningClock.reset()
        data.listeningLog=nil
        listeningClock.sync(self)
        toast("听歌时长已清空")
    }
    func playHistory(_ key:String) {
        guard library.rows[key]?.canPlay==true else {return}
        if currentTrack.id==key {togglePlay()} else {playID(key)}
    }
}
