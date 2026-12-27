import AppKit
import AVFoundation
import MediaPlayer

// A value snapshot keeps the command center independent of the player and
// the library. No URLs, original filenames or other app data are exported.
struct TransportItem:Equatable {
    let id:String, title:String, artist:String, album:String
    let cloudID:String?
    let duration:Double, rate:Double, defaultRate:Double
    let index:Int?, count:Int

    static func accepts(_ id:String,selected:String,playing:Bool,opening:Bool,activeID:String?)->Bool {
        !opening && !id.isEmpty && selected==id && (playing || activeID==id)
    }
    init?(_ song:SongLine,order:[String],duration:Double,speed:Double,playing:Bool) {
        guard song.canPlay,duration.isFinite,duration>0,speed.isFinite,speed>0 else {return nil}
        id=song.id;title=song.title;artist=song.artist;album=song.album;cloudID=song.cloudID
        self.duration=duration;defaultRate=speed;rate=playing ? speed:0
        index=order.firstIndex(of:song.id);count=order.count
    }
    func followsClock(_ position:Double,from elapsed:Double,after interval:Double)->Bool {
        abs(position-(elapsed+interval*rate)) < 0.03
    }
    func info(at time:Double)->[String:Any] {
        var info:[String:Any]=[
            MPMediaItemPropertyTitle:title,
            MPMediaItemPropertyArtist:artist,
            MPMediaItemPropertyPlaybackDuration:duration,
            MPNowPlayingInfoPropertyExternalContentIdentifier:id,
            MPNowPlayingInfoPropertyMediaType:MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime:time.isFinite ? min(duration,max(0,time)):0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate:defaultRate,
            MPNowPlayingInfoPropertyPlaybackRate:rate
        ]
        if !album.isEmpty {info[MPMediaItemPropertyAlbumTitle]=album}
        if let index=index {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex]=index
            info[MPNowPlayingInfoPropertyPlaybackQueueCount]=count
        }
        return info
    }
}

final class SystemTransport {
    // Even a test build started without --check must leave media keys alone.
    static let enabled:Bool = {
        #if TEST_ROOM
        return false
        #else
        let env=ProcessInfo.processInfo.environment
        return Bundle.main.bundleIdentifier=="studio.afterclass.seaside" &&
            !CommandLine.arguments.contains("--check") && env["ROOM_QA"]==nil &&
            env["ROOM_TEST_ROOT"]==nil && env["CFFIXED_USER_HOME"]==nil
        #endif
    }()
    private var targets=[(MPRemoteCommand,Any)]()
    private var last:TransportItem?
    private var elapsed=0.0, publishedAt=0.0
    private var artworkVersion=0
    private var picture:MPMediaItemArtwork?
    private var loading:Task<Void,Never>?
    private var pending=false,terminated=false

    // Coalesce track, player, and queue mutations in a single main-loop turn.
    // A restored position or an unopened FLAC cannot start a session.
    func sync(_ home:Home) {
        guard Self.enabled,!terminated,!pending,home.playing || last != nil else {return}
        pending=true
        DispatchQueue.main.async { [weak self,weak home] in
            guard let self=self,let home=home,!self.terminated else {return}
            self.pending=false
            self.update(home)
        }
    }
    private func update(_ home:Home,artChanged:Bool=false) {
        let id=home.mix.selected
        guard let player=home.mix.output,
              TransportItem.accepts(id,selected:home.currentTrack.id,playing:home.playing,
                                    opening:home.opening,activeID:last?.id),
              let row=home.library.rows[id],
              let item=TransportItem(row,order:home.navigationOrder,duration:player.duration,
                                     speed:player.enableRate ? Double(player.rate):home.playbackRate,
                                     playing:home.playing)
        else {clear();return}
        let time=player.currentTime,now=ProcessInfo.processInfo.systemUptime
        // macOS extrapolates between these events. A repeat or a seek in the
        // same track still needs a new anchor even with identical metadata.
        let version=home.artworkVersions[id] ?? 0
        if !artChanged,version==artworkVersion,last==item,item.followsClock(time,from:elapsed,after:now-publishedAt) {return}
        if last==nil {connect(home)}
        if last?.id != id || last?.cloudID != item.cloudID || version != artworkVersion {
            artworkVersion=version;loadArt(home,id:id)
        }
        var info=item.info(at:time)
        info[MPMediaItemPropertyArtwork]=picture
        let center=MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo=info
        if last==nil || (last?.rate==0) != (item.rate==0) {
            center.playbackState=item.rate>0 ? .playing:.paused
        }
        last=item;elapsed=time;publishedAt=now
    }

    private static func artwork(_ source:CGImage)->MPMediaItemArtwork {
        let side=min(source.width,source.height)
        let rect=CGRect(x:(source.width-side)/2,y:(source.height-side)/2,width:side,height:side)
        let image=source.cropping(to:rect) ?? source
        let size=CGSize(width:side,height:side)
        return MPMediaItemArtwork(boundsSize:size){ requested in
            NSImage(cgImage:image,size:requested.width>0 && requested.height>0 ? requested:size)
        }
    }
    private func loadArt(_ home:Home,id:String) {
        loading?.cancel()
        picture=Self.artwork(RecordArt.sleeves[RecordArt.number(id)])
        let notes=home.notesFor(id)
        loading=Task(priority:.utility) { @MainActor [weak self,weak home] in
            // Let rapid track changes settle before reading embedded art.
            try? await Task.sleep(nanoseconds:180_000_000)
            guard !Task.isCancelled,let image=await notes.cover(side:120),
                  !Task.isCancelled,let self=self,let home=home,
                  self.last?.id==id,home.mix.selected==id,!home.opening,
                  let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil) else {return}
            self.picture=Self.artwork(cg)
            self.update(home,artChanged:true)
        }
    }

    // MediaPlayer owns routing. Retain only our own opaque target tokens.
    // A queued command from an ended session cannot affect a later one.
    private final class Session {}
    private var session:Session?
    private func connect(_ home:Home) {
        let center=MPRemoteCommandCenter.shared()
        let token=Session()
        session=token
        func handle(_ command:MPRemoteCommand,action:@escaping (Home,Double?)->Void) {
            let target=command.addTarget { [weak self,weak home,weak token] event in
                let position=(event as? MPChangePlaybackPositionCommandEvent)?.positionTime
                guard token != nil,home != nil else {return .noActionableNowPlayingItem}
                if event.command is MPChangePlaybackPositionCommand,position?.isFinite != true {return .commandFailed}
                DispatchQueue.main.async { [weak self,weak home,weak token] in
                    guard let self=self,let home=home,let token=token,self.session===token,
                          !home.opening,home.mix.output != nil,home.mix.selected==self.last?.id,
                          home.currentTrack.id==home.mix.selected else {return}
                    action(home,position)
                }
                return .success
            }
            command.isEnabled=true
            targets.append((command,target))
        }
        handle(center.playCommand){m,_ in if !m.playing {m.togglePlay()}}
        handle(center.pauseCommand){m,_ in if m.playing {m.togglePlay()}}
        handle(center.togglePlayPauseCommand){m,_ in m.togglePlay()}
        handle(center.previousTrackCommand){m,_ in m.skip(-1)}
        handle(center.nextTrackCommand){m,_ in m.skip(1)}
        handle(center.changePlaybackPositionCommand){m,time in if let time=time {m.seek(time)}}
        handle(center.stopCommand){ [weak self] m,_ in
            if m.playing {m.togglePlay()}
            self?.clear()
        }
    }
    private func clear() {
        session=nil
        loading?.cancel();loading=nil;picture=nil
        guard last != nil else {return}
        last=nil
        for (command,target) in targets {command.removeTarget(target)}
        targets.removeAll()
        let center=MPNowPlayingInfoCenter.default()
        center.playbackState = .stopped
        center.nowPlayingInfo=nil
    }
    func stop() {
        terminated=true
        clear()
    }
}
