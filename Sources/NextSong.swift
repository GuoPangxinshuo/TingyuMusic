import Foundation
import AVFoundation

// Some FLAC streams are indexed on open, others only when the audio queue
// is primed. Do both on the serial worker. One muted, stopped player is
// handed to the main thread. Pausing or changing the queue releases it.
final class NextSong {
    struct Stamp:Equatable {
        let size:UInt64
        let node:UInt64
        let modified:Date
        init?(_ file:URL) {
            guard file.isFileURL,
                  let a=try? FileManager.default.attributesOfItem(atPath:file.path),
                  a[.type] as? FileAttributeType == .typeRegular,
                  let size=a[.size] as? NSNumber,size.uint64Value>0,
                  let inode=a[.systemFileNumber] as? NSNumber,
                  let date=a[.modificationDate] as? Date else {return nil}
            self.size=size.uint64Value;node=inode.uint64Value;modified=date
        }
    }
    private let queue=DispatchQueue(label:"studio.afterclass.next-track",qos:.userInitiated)
    private var request:DispatchWorkItem?
    private var deferred:DispatchWorkItem?
    // The worker holds a weak token so cancelled reads can drop the player
    // before reserving any decoder buffers, even during a long open.
    private final class Read {}
    private var read:Read?
    private var stamp:Stamp?
    private var url:URL?
    private var player:AVAudioPlayer?
    private var needsEQ = false
    private(set) var decoded: AVAudioFile?
    private var primed: (() -> Void)?
    private var measurement: SongBalance.Request?
    private(set) var gain: Float?
    private var completion:((Bool)->Void)?
    private(set) var key:String?
    #if TEST_ROOM
    private var readyToPlay=false
    var primedSilently:Bool {readyToPlay && player?.isPlaying==false && player?.volume==0}
    private(set) var handoffs=0
    var prepared:Bool {player != nil}
    var waitingToStart:Bool {deferred != nil}
    #endif
    deinit {deferred?.cancel();request?.cancel()}

    func clear(){
        deferred?.cancel();deferred=nil
        request?.cancel();request=nil
        read=nil
        #if TEST_ROOM
        readyToPlay=false
        #endif
        key=nil;url=nil;player=nil;stamp=nil;completion=nil
        decoded=nil;primed=nil
        measurement=nil;gain=nil
    }
    func prepareLevel(_ enabled: Bool) {
        guard enabled else {
            measurement = nil
            gain = nil
            return
        }
        guard let file = url, player != nil, measurement == nil else { return }
        let request = SongBalance.Request()
        measurement = request
        SongBalance.measure(file, for: request) { [weak self] in self?.gain = $0 }
    }
    func available(_ track:Tune,in media:URL)->Bool {
        guard key==track.id,let file=track.audioURL(in:media),file==url,
              player != nil,let stamp=stamp else {return false}
        return stamp==Stamp(file)
    }
    func load(_ track:Tune,in media:URL, equalize:Bool = false,
              onPrimed:(() -> Void)? = nil, onReady:((Bool)->Void)?=nil) {
        guard let file=track.audioURL(in:media),AudioImport.audioTypes.contains(file.pathExtension.lowercased()) else {
            clear();onReady?(false);return
        }
        if key==track.id && url==file && needsEQ == equalize {
            if available(track,in:media) {
                onReady?(true)
                onPrimed?()
                return
            }
            if onPrimed != nil { primed = onPrimed }
            if request != nil && onReady==nil {return}
            if let work=request,completion==nil && onReady != nil {
                // A tap or an early track end promotes the delayed read.
                // A read already in flight only needs a new completion.
                completion=onReady
                if let delay=deferred {
                    delay.cancel();deferred=nil
                    queue.async(execute:work)
                }
                return
            }
        }
        clear()
        key=track.id;url=file;completion=onReady
        needsEQ=equalize;primed=onPrimed
        let ticket=Read()
        read=ticket
        let work=DispatchWorkItem { [weak self,weak ticket] in
            let result:(Stamp,AVAudioPlayer,Bool,AVAudioFile?)? = autoreleasepool {
                guard ticket != nil,let before=Stamp(file),
                      let next=try? AVAudioPlayer(contentsOf:file),
                      ticket != nil,next.duration>0 else {return nil}
                next.enableRate=true
                next.volume=0
                // prepareToPlay does not start playback. If no output is
                // ready, keep the valid file so play() can retry at handoff.
                let warm=next.prepareToPlay()
                guard ticket != nil else { return nil }
                let decoded = equalize ? (try? AVAudioFile(forReading:file)) : nil
                guard ticket != nil,before==Stamp(file) else {return nil}
                return (before,next,warm,decoded)
            }
            DispatchQueue.main.async { [weak self,weak ticket] in
                guard let self=self,let ticket=ticket,self.read===ticket else {return}
                self.read=nil
                self.stamp=result?.0;self.player=result?.1;self.request=nil
                self.decoded = result?.3
                #if TEST_ROOM
                self.readyToPlay=result?.2==true
                #endif
                let done=self.completion
                let onPrimed = self.primed
                self.completion=nil
                self.primed=nil
                if result==nil {self.clear()}
                if let done=done { done(result != nil) }
                else if result != nil { onPrimed?() }
            }
        }
        request=work
        // Coalesce rapid skips but start a direct request immediately.
        if onReady != nil {queue.async(execute:work);return}
        let delay=DispatchWorkItem { [weak self,weak ticket] in
            guard let self=self,let ticket=ticket,self.read===ticket,
                  self.deferred != nil,let job=self.request else {return}
            self.deferred=nil
            self.queue.async(execute:job)
        }
        deferred=delay
        DispatchQueue.main.asyncAfter(deadline:.now()+0.68,execute:delay)
    }
    func take(_ id:String,file:URL)->AVAudioPlayer? {
        defer {clear()}
        guard key==id,file==url,let player=player,let stamp=stamp,stamp==Stamp(file) else {return nil}
        #if TEST_ROOM
        handoffs+=1
        if runQA && ProcessInfo.processInfo.environment["TRACE_AUDIO"] != nil {print("used prefetched",file.pathExtension)}
        #endif
        return player
    }
}

extension Home {
    var navigationOrder:[String] {
        let order=playOrder
        if !data.collection.queue.isEmpty && !order.contains(currentTrack.id) {return library.local}
        return order
    }
    // Defer until the current action has finished changing the queue, so
    // selecting a song can consume a ready player before its successor changes.
    func planNextSong() {
        fadeDeadline?.cancel()
        fadeDeadline = nil
        guard openingSong==nil else {return}
        guard playing,!data.repeatOne,activePhrase==nil else {mix.nextSong.clear();return}
        guard !preparationPending else {return}
        preparationPending=true
        DispatchQueue.main.async { [weak self] in
            guard let self=self else {return}
            self.preparationPending=false
            guard self.openingSong==nil else {return}
            guard self.playing,!self.data.repeatOne,self.activePhrase==nil else {self.mix.nextSong.clear();return}
            self.extendStationIfNeeded()
            let order=self.navigationOrder
            let tunes=self.data.library
            guard order.count>1,let pos=order.firstIndex(of:self.currentTrack.id),
                  let index=self.library.offsets[order[(pos+1)%order.count]],tunes.indices.contains(index) else {
                self.mix.nextSong.clear();return
            }
            self.mix.nextSong.load(tunes[index], in:self.mix.media,
                                   equalize:self.data.extras.sound.enabled,
                                   onPrimed:{ [weak self] in
                guard let self = self else { return }
                self.mix.nextSong.prepareLevel(self.data.extras.sound.leveling)
                self.scheduleFade()
            })
        }
    }
}

extension Home {
    var opening:Bool {openingSong != nil}
    var playSymbol:String {opening ? "stop.fill":(playing ? "pause.fill":"play.fill")}
    var playAction:String {opening ? "取消读取":(playing ? "暂停":"播放")}
    func cancelOpening() {
        guard opening else {return}
        openingSong=nil
        mix.nextSong.clear()
        mediaSync()
    }
    // Explicit FLAC selection also uses the single worker. Changing songs
    // updates the selected row immediately, then waits without blocking the
    // window. A second request supersedes the first using a per-read token.
    func requestOpen(_ id:String,restart:Bool=false,onFailure:(()->Void)?=nil)->Bool {
        guard let i=library.offsets[id],library.rows[id]?.canPlay==true else {return false}
        let record=data.library[i]
        guard record.fileType.lowercased()=="flac",record.audioURL(in:mix.media) != nil,
              !mix.canRewind(record),
              !mix.nextSong.available(record,in:mix.media) else {return false}
        openingSong=id
        if playing {mix.pause();playing=false}
        mix.reset()
        if i != data.track || restart {
            var next=data;next.track=i;next.savedSeconds=nil;data=next
        }
        mediaSync()
        mix.nextSong.load(record,in:mix.media,equalize:data.extras.sound.enabled,onReady:{ [weak self] ready in
            guard let self=self,self.openingSong==id else {return}
            self.openingSong=nil
            guard self.currentTrack.id==id,self.library.rows[id]?.canPlay==true else {
                self.mix.nextSong.clear();return
            }
            if !ready || !self.mix.nextSong.available(self.currentTrack,in:self.mix.media) || !self.beginPlayback(id) {
                self.mix.nextSong.clear()
                if let onFailure=onFailure {onFailure()} else {self.musicFailed()}
            }
        })
        return true
    }
}
