import AppKit
import AVFoundation

extension RoomTests {
    static func islandExtrasChecks(_ app:Desk) async {
        let m=app.m,d=app.desktopPlayer
        guard runQA,let root=ProcessInfo.processInfo.environment["ROOM_QA"],
              FileManager.default.homeDirectoryForCurrentUser.path==root+"/home",
              m.savedFile.path==root+"/test-profile/Room.json",
              m.mix.media.resolvingSymlinksInPath().path==root+"/test-profile/Records",
              !m.onlinePermitted,app.win.ignoresMouseEvents,!m.playing,!m.opening else {
            check(false,"isolated idle island fixture required");done();return
        }
        defer {
            m.cancelOpening()
            if m.playing {m.togglePlay()}
            d.focusForCheck(active:true)
            done()
        }
        d.focusForCheck(active:true)
        m.data.masterMuted=true
        m.data.volume=0.46
        m.mix.refresh(m.data)
        m.configure{$0.island=true;$0.captions=false;$0.sound.enabled=false}
        // Three silent records distinguish next and previous even at wrap.
        // No user audio, system events or player library are required.
        let tracks=["海岸","晨雾","海风"].map {
            LocalRecord(id:UUID(),title:$0,duration:8,artist:"离屏检查",fileType:"caf")
        }
        let ids=tracks.map{$0.id.uuidString}
        let words=Data("[00:00.00]第一行\n[00:02.00]第二行\n[00:02.00]译文".utf8)
        let sheet=LyricSheet.read(words)
        check(IslandDetails.line(in:sheet,position:2.1,delay:0.2)=="第一行" &&
              IslandDetails.line(in:sheet,position:2.3,delay:0.2)=="第二行" &&
              IslandDetails.line(in:sheet,position:0.1,delay:0.2)==nil,"line honours offset and first language")
        do {
            let dir=m.mix.media.appendingPathComponent("Notes",isDirectory:true)
            guard dir.resolvingSymlinksInPath().path==root+"/test-profile/Records/Notes",
                  let format=AVAudioFormat(standardFormatWithSampleRate:16000,channels:1),
                  let silence=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:128000),
                  let samples=silence.floatChannelData else {throw SaveProblem.invalid}
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            silence.frameLength=silence.frameCapacity
            samples[0].initialize(repeating:0,count:Int(silence.frameLength))
            for track in tracks {
                let file=try AVAudioFile(forWriting:track.tune.url(in:m.mix.media),settings:format.settings)
                try file.write(from:silence)
                try words.write(to:dir.appendingPathComponent(track.id.uuidString+".lrc"),options:.withoutOverwriting)
            }
        } catch {check(false,"silent fixture "+String(describing:error));return}
        m.data.customMusic=tracks
        m.data.track=Mix.builtins.count
        m.data.savedSeconds=3
        m.data.collection.queue=ids
        m.data.collection.shuffle=false
        m.data.repeatOne=false
        d.focusForCheck(active:false)
        await wait(0.30)
        guard let panel=d.islandPanel,panel.ignoresMouseEvents,!panel.isVisible else {
            check(false,"offscreen island mounted");return
        }
        d.hoverForCheck(true)
        await wait(0.58)
        check(d.detailsForCheck==nil && panel.frame.size==IslandShape.openSize,"first tier size and timing")
        let transport=musicBox(panel,"island.play")
        await wait(0.81)
        guard let detail=d.detailsForCheck,!detail.isVisible,detail.ignoresMouseEvents else {
            check(false,"offscreen second tier mounted");return
        }
        check(abs(panel.frame.midX-detail.frame.midX)<1 && detail.frame.maxY<panel.frame.minY &&
              !detail.canBecomeKey && transport==musicBox(panel,"island.play"),"anchored below fixed controls")
        check(musicBox(detail,"island.detail.lyric") != nil &&
              (musicBox(detail,"island.detail.progress")?.width ?? 0)>160,"local line and elapsed progress")
        await snap(detail,"island-details",delay:0)
        d.hoverForCheck(false)
        d.detailHoverForCheck(true)
        await wait(0.21)
        check(d.detailsForCheck===detail && d.islandExpanded,"moving onto lower row keeps it open")
        d.swipeForCheck(-5,3,.began)
        d.swipeForCheck(-13,14,.changed)
        d.swipeForCheck(0,0,.ended)
        check(m.currentTrack.id==ids[0] && m.data.volume==0.46,"ignore ambiguous diagonal")
        d.swipeForCheck(2,23,.began)
        d.swipeForCheck(-99,0,.changed)
        d.swipeForCheck(0,0,.ended)
        d.swipeForCheck(0,90,.changed,.changed)
        await wait(0.1)
        check(m.data.volume==0.50 && m.data.isMuted && m.currentTrack.id==ids[0] &&
              musicBox(panel,"island.volume") != nil,"up changes app volume only and shows feedback")
        d.swipeForCheck(0,-20,.began)
        d.swipeForCheck(0,0,.ended)
        check(m.data.volume==0.46,"down lowers volume")
        d.swipeForCheck(-18,2,.began)
        d.swipeForCheck(-27,2,.changed)
        d.swipeForCheck(-90,1,.changed)
        d.swipeForCheck(0,0,.ended)
        d.swipeForCheck(-60,0,.changed,.changed)
        await wait(0.4)
        check(m.currentTrack.id==ids[1] && m.data.isMuted,"one next per gesture, including momentum")
        check(d.edgeForCheck != nil,"album edge tint during skip")
        await snap(panel,"island-tint",delay:0)
        d.swipeForCheck(50,0,.began)
        d.swipeForCheck(0,0,.ended)
        check(m.currentTrack.id==ids[0],"right returns to previous")
        if m.playing {m.togglePlay()}
        await wait(1.16)
        check(d.edgeForCheck==nil && !d.islandMoving && !m.playing,"edge and slide settle in silence")
        d.hoverForCheck(true)
        d.detailHoverForCheck(false)
        d.searchForCheck()
        check(d.detailsForCheck==nil && d.searchPanel != nil,"search owns the lower space")
        d.swipeForCheck(0,-40,.began)
        check(m.data.volume==0.46,"search suppresses gestures")
        d.focusForCheck(active:true)
        check(d.islandPanel==nil && d.detailsForCheck==nil && d.searchPanel==nil,"foreground clears all tiers")
    }
}
