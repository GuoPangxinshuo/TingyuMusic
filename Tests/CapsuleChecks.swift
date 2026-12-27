import AppKit

extension RoomTests {
    static func capsuleChecks(_ app:Desk) async {
        let m=app.m,w=app.win!
        guard runQA,let root=ProcessInfo.processInfo.environment["ROOM_QA"],
              m.savedFile.path==root+"/test-profile/Room.json",
              FileManager.default.homeDirectoryForCurrentUser.path==root+"/home",
              !m.onlinePermitted,w.ignoresMouseEvents,!m.playing else {
            check(false,"isolated capsule fixture required");done();return
        }
        defer {if m.playing {m.togglePlay()};done()}
        check(m.letters.isEmpty && m.data.quizBests==nil && !m.library.local.isEmpty,"2.4.6 opens with empty new fields")
        m.data.masterMuted=true
        m.data.volume=0
        m.mix.refresh(m.data)
        m.data.track=0
        let track=m.currentTrack,draft=m.capsuleDraft
        let prior=m.data.collection
        m.directoryVisible=true
        w.setContentSize(NSSize(width:1160,height:725))
        m.visit(.map)
        await wait(0.7)
        w.contentView?.layoutSubtreeIfNeeded()
        await snap(w,"lounge-map",delay:0.65)
        check(m.currentDirectoryItem == .map && musicBox(w,"map.locate") != nil,"map via sidebar")
        m.visit(.quiz)
        await snap(w,"lounge-quiz",delay:0.32)
        check(m.currentDirectoryItem == .quiz && musicBox(w,"lounge.back") != nil,"quiz via sidebar")
        m.visit(.capsule)
        await wait(0.4)
        check(m.currentDirectoryItem == .capsule && musicBox(w,"capsule.text") != nil,"capsule via sidebar")
        draft.write("    ",for:track)
        check(!m.sealCapsule(),"reject empty letters")
        let today=Date(),past=Calendar.current.date(byAdding:.year,value:-2,to:today)!
        draft.write("  听歌时的留言 🌊\n第二行  ",for:track)
        draft.custom=true;draft.delivery=past
        check(!m.sealCapsule(),"reject past delivery date")
        draft.custom=false
        if let second=m.data.customMusic?.first {
            m.data.track=Mix.builtins.count
            draft.write("听歌时的留言 🌊\n第二行",for:second.tune)
            check(draft.song?.id==track.id,"draft stays with original song on autoplay")
        }
        m.visit(.map);await wait(0.2);m.visit(.capsule);await wait(0.2)
        check(!draft.text.isEmpty && draft.song?.id==track.id,"draft survives page change")
        check(m.sealCapsule() && draft.text.isEmpty && m.letters.count==1,"seal and clear draft")
        guard let future=m.letters.first else {return}
        check(future.track==track.id && future.delivery==SongCapsule.anniversary(of:today),"default delivery in one calendar year")
        m.readCapsule(future.id)
        check(m.capsuleReading==nil && m.letters.first?.opened==nil,"future letter stays sealed")
        draft.write("以前的信",for:track)
        draft.custom=true;draft.delivery=Calendar.current.date(byAdding:.day,value:1,to:past)!
        check(m.sealCapsule(now:past),"custom date and elapsed delivery")
        guard let due=m.letters.first else {return}
        m.flush()
        let recovered=try? RoomState.read(Data(contentsOf:m.savedFile))
        check(recovered?.songCapsules==m.letters && recovered?.collection==prior,"saved letters round trip separately from playlists")
        await snap(w,"lounge-capsule",delay:0.25)
        m.checkSongCapsules()
        check(m.capsuleReminder==nil,"selection without playback does not trigger a reminder")
        m.closeLounge()
        m.data.track=0
        m.togglePlay()
        await waitForTrack(m)
        await wait(0.18)
        check(m.playing && m.data.isMuted && m.capsuleReminder==due.id,"successful muted replay prompts only for the due song")
        if m.playing {m.togglePlay()}
        m.dismissCapsule(due.id)
        m.togglePlay()
        await waitForTrack(m)
        check(m.playing && m.capsuleReminder==nil && m.letters.first?.opened==nil,"dismissal prevents repeat reminders without marking read")
        if m.playing {m.togglePlay()}
        m.readCapsule(due.id)
        await wait(0.35)
        check(m.capsuleReading==due.id && m.lounge == .capsule && musicBox(w,"capsule.message") != nil,"open reminder shows letter")
        m.removeCapsule(due.id)
        check(m.capsuleReading==nil && m.letters==[future],"removal affects only selected letter")
        m.directoryVisible=false
        w.setContentSize(NSSize(width:840,height:525))
        draft.custom=true
        await wait(0.65)
        w.contentView?.layoutSubtreeIfNeeded()
        await snap(w,"capsule-small",delay:0.5)
        if let box=musicBox(w,"capsule.seal") {
            check(w.contentView!.convert(w.contentView!.bounds,to:nil).contains(box),"seal visible at minimum size")
        }
        m.removeCapsule(future.id)
        m.flush()
        check(m.data.songCapsules==nil,"last removal leaves no letter data")
        // Exercise the native buttons separately from the date simulation.
        func hasFlight()->Bool {
            let marker:MusicProbe.Marker?=musicView(w.contentView!,matching:{$0.name=="capsule.flight"})
            return marker != nil
        }
        draft.reset()
        draft.write("离屏检查",for:track)
        await wait(0.22)
        await clickMusic(w,"capsule.seal")
        check(m.letters.first?.track==track.id && m.letters.count==1,"seal button writes once")
        if !m.quietGraphics && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            check(hasFlight(),"paper plane linked to seal and inbox anchors")
        }
        await wait(0.7)
        check(!hasFlight(),"flight removed after arrival")
        m.data.low=true
        draft.write("离屏检查二",for:track)
        await wait(0.22)
        await clickMusic(w,"capsule.seal")
        check(!hasFlight() && m.letters.count==2,"low power seals without flight")
        m.data.low=false
        m.open(nil)
        await wait(0.7)
        let before=m.library.liked.contains(track.id)
        await clickMusic(w,"coast.like")
        check(m.library.liked.contains(track.id) != before,"heart updates like")
        await clickMusic(w,"coast.like")
        check(m.library.liked.contains(track.id)==before,"heart restores membership")
        await sendKey(w,"",126)
        check(m.data.isMuted && m.data.volume==0.05 && musicBox(w,"volume.hud") != nil,"volume string preserves mute and correct level")
    }
}

