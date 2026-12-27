import AppKit
import AVFoundation

extension RoomTests {
    static func searchMotionChecks(_ app:Desk) async {
        let m=app.m,d=app.desktopPlayer
        guard runQA,let root=ProcessInfo.processInfo.environment["ROOM_QA"],
              FileManager.default.homeDirectoryForCurrentUser.path==root+"/home",
              m.savedFile.path==root+"/test-profile/Room.json",!m.onlinePermitted,
              app.win.ignoresMouseEvents,!m.playing,!m.opening else {
            check(false,"isolated silent island test required");done();return
        }
        let reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        m.data.masterMuted=true
        m.data.low=false
        m.mix.refresh(m.data)
        m.configure{$0.island=true;$0.sound.enabled=false}
        d.focusForCheck(active:false)
        defer {
            if m.playing {m.togglePlay()}
            d.focusForCheck(active:true)
            done()
        }
        await wait(0.32)
        guard let island=d.islandPanel,island.ignoresMouseEvents,!island.isVisible else {
            check(false,"isolated island");return
        }
        func meter()->IslandBarView? {
            island.contentView?.layoutSubtreeIfNeeded()
            return musicView(island.contentView!,matching:{_ in true})
        }
        func esc(_ panel:NSPanel) {
            let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,
                context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53)!
            panel.sendEvent(event)
        }
        var envelope=IslandEnvelope()
        _=envelope.targets(-10,dt:0.08)
        let peak=envelope.targets(-9.4,dt:0.08)
        let dip=envelope.targets(-10.6,dt:0.08)
        check(peak[1]-dip[1]>12 && peak[1]>peak[0] && peak[2]>peak[3],
              "compressed audio still drives a distinct, centered accent")
        let rise=IslandStroke(from:IslandStroke(5),to:20,at:1)
        let turn=rise.state(at:1.08)
        let fall=IslandStroke(from:rise,to:5,at:1.08)
        let join=fall.state(at:1.08)
        check(abs(turn.height-join.height)<0.001 && abs(turn.velocity-join.velocity)<0.001,
              "meter reversal preserves height and velocity")
        let release=IslandStroke(from:IslandStroke(20),to:5,at:1)
        check(turn.height-5 > 20-release.state(at:1.08).height,"faster attack than release")
        for _ in 0..<10 {_=envelope.targets(-100,dt:0.08)}
        check(envelope.targets(-100,dt:0.08).allSatisfy{$0<2.51},"silence settles to four dots")
        let closing=IslandStroke(folding:IslandStroke(19),at:3)
        let mid=closing.state(at:3.21)
        let reopen=IslandStroke(from:closing,to:16,at:3.21,waking:true)
        let resumed=reopen.state(at:3.21)
        check(mid.height>2.5 && mid.height<19 && mid.velocity<0 &&
              abs(resumed.height-mid.height)<0.001 && abs(resumed.velocity-mid.velocity)<0.001,
              "resume in mid-fold continues from visible height and velocity")
        check(closing.state(at:3.5).height==2.5 && closing.state(at:3.5).velocity==0,
              "pause finishes at dot diameter")
        check(meter()?.dotsForTest==true,"idle island starts with four dots")
        guard let song=Mix.builtins.first,m.beginPlayback(song.id,start:55),m.mix.muted else {
            check(false,"silent local test track");return
        }
        await wait(0.56)
        guard let bars=meter() else {check(false,"compact playing island has four lines");return}
        let short:IslandTitleView?=musicView(island.contentView!,matching:{$0.titleForTest==song.title})
        check(short?.lapForTest==0,"short title stays still")
        let initial=bars.levelsForTest
        await snap(island,"meter-a",delay:0)
        await wait(0.29)
        let later=bars.levelsForTest
        await snap(island,"meter-b",delay:0)
        print("Compact bars",initial,later)
        check(later.count==4 && later.allSatisfy{(2.5...22).contains($0)},"four bars fit the compact capsule")
        if !reduced {check(bars.samplingForTest && initial != later,"levels respond to the audio")}
        d.hoverForCheck(true)
        await wait(0.54)
        check(!bars.samplingForTest && meter()==nil && m.mix.music?.isMeteringEnabled != true,
              "expanded transport releases sampler")
        check(musicBox(island,"island.search") != nil,"magnifier available")
        d.toggleSearchForCheck()
        guard let panel=d.searchPanel,panel.ignoresMouseEvents,!panel.isVisible else {
            check(false,"search mounted offscreen");return
        }
        let base=panel.frame
        d.hoverForCheck(false)
        check(reduced ? panel.progress==1 : (panel.progress==0 && panel.testClipping),
              "first frame honors motion preference")
        let input=panel.contentView?.subviews.flatMap{$0.subviews}.compactMap{$0 as? NSTextField}.first
        if !(panel.firstResponder is NSTextView) {input?.selectText(nil)}
        if let editor=panel.firstResponder as? NSTextView {
            editor.insertText("A",replacementRange:editor.selectedRange())
        }
        check(panel.testText=="A","can type during opening")
        await wait(0.15)
        if !reduced {
            let box=panel.testFrame
            print("Opening",box,panel.progress)
            check(box.height>42 && box.height<198 && abs(box.maxY-base.height)<0.01 &&
                  panel.frame==base && panel.testClipping,"anchored partial reveal, no window resize")
            let phase=panel.progress
            d.sync(m);d.searchForCheck()
            check(panel.progress==phase && panel.testText=="A","refocus does not restart the animation")
        }
        await wait(0.38)
        check(d.islandExpanded && !d.islandMoving && !panel.testClipping && panel.testFrame.height==198,
              "open search holds island and releases clock and mask")
        // Inspect the same layer drawing at deterministic phases without a screen recording.
        if !reduced {
            panel.reveal(0.28)
            await snap(panel,"search-bar",delay:0)
            panel.reveal(0.45)
            await snap(panel,"search-reveal",delay:0)
            panel.reveal(0.73)
            check(panel.testFrame.height>198 && panel.testFrame.height<=base.height,"subtle rebound fits the window")
            panel.reveal(1)
        }
        await snap(panel,"search-open",delay:0)
        esc(panel)
        await wait(0.12)
        if !reduced {
            let phase=panel.progress
            check(phase>0 && phase<1 && panel.closing && panel.testClipping,"Escape folds search")
            d.toggleSearchForCheck()
            check(d.searchPanel === panel && panel.progress==phase && !panel.closing && panel.testText.isEmpty,
                  "reopening reverses the same panel without a jump")
            await wait(0.07)
            esc(panel)
        }
        await wait(0.94)
        check(d.searchPanel==nil && !d.islandMoving && !d.islandExpanded,"closing frees picker then contracts island")
        m.togglePlay()
        await wait(0.15)
        let paused=meter()
        let folding=paused?.levelsForTest ?? []
        check(!m.playing && paused?.detachedForTest==true && m.mix.music?.isMeteringEnabled != true,
              "sampling stops immediately while the bars fold")
        await wait(0.48)
        check(paused?.dotsForTest==true && meter() === paused,"four equal dots remain after pause")
        print("Folding",folding,"settled",paused?.levelsForTest ?? [])
        await snap(island,"paused",delay:0)
        d.hoverForCheck(true)
        await wait(0.52)
        d.hoverForCheck(false)
        await wait(0.65)
        check(meter()?.dotsForTest==true,"paused dots survive expanding and shrinking")
        if !reduced {
            m.data.low=true
            m.configure{$0.sound.enabled=true}
            m.togglePlay()
            await wait(0.71)
            let eq=meter()
            let a=eq?.levelsForTest
            await wait(0.42)
            print("EQ bars",a ?? [],eq?.levelsForTest ?? [])
            check(m.mix.output is TonePlayer && eq?.samplingForTest==true && a != eq?.levelsForTest,
                  "quiet graphics responds to equalized audio")
            m.togglePlay()
            await wait(0.12)
            check(meter() === eq && eq?.detachedForTest==true,"pause starts folding without EQ sampling")
            let held=eq?.levelsForTest
            m.togglePlay()
            await wait(0.54)
            check(eq?.samplingForTest==true && eq?.levelsForTest != held,"resume animates the same bars")
            d.hoverForCheck(true)
            await wait(0.52)
            m.togglePlay()
            d.hoverForCheck(false)
            await wait(1.06)
            check(meter()?.dotsForTest==true,"pause while expanded folds once on compact return")
        }
        d.searchForCheck()
        await wait(0.14)
        check(d.islandExpanded && d.searchPanel != nil,"shortcut opens from compact state")
        d.focusForCheck(active:true)
        check(d.searchPanel==nil && d.islandPanel==nil && !d.islandMoving && !m.playing,
              "foreground cancels in-flight motion and releases both panels")
        await titleChecks(m,d,reduced:reduced)
        await artistChecks(m,d,reduced:reduced)
    }

    private static func titleChecks(_ m:Home,_ d:DesktopPlayer,reduced:Bool) async {
        let preferred=m.library.rows.values.first{$0.title=="Parting(Version)" && $0.canPlay}
        if let id=preferred?.id,let index=m.library.offsets[id] {m.data.track=index}
        m.data.low=false
        d.focusForCheck(active:false)
        await wait(0.38)
        guard let panel=d.islandPanel,let root=panel.contentView,
              let view:IslandTitleView=musicView(root,matching:{$0.line == .title}) else {
            check(false,"island title view mounted");return
        }
        if preferred==nil {
            view.configure(track:"long",text:"Parting(Version)",progress:0,settled:true,quiet:false,reduced:reduced)
        }
        guard !reduced else {check(view.lapForTest==0,"reduce motion avoids scrolling");return}
        print("Title",view.titleForTest,"lane",view.bounds,"distance",view.lapForTest,"period",view.periodForTest)
        check(view.lapForTest>view.bounds.width && view.repeatsForTest,"long title uses a clipped repeating lap and rest")
        if let bars:IslandBarView=musicView(root,matching:{_ in true}) {
            let frame=view.convert(view.bounds,to:root)
            let levels=bars.convert(bars.bounds,to:root)
            check(frame.maxX<levels.minX,"title never overlaps level indicator")
        }
        await snap(panel,"long-title",delay:0)
        let id=preferred?.id ?? "long"
        let name=view.titleForTest
        view.configure(track:id,text:name,progress:0,settled:true,quiet:true,reduced:true)
        check(view.lapForTest==0,"reduced motion stops long title")
        view.configure(track:id,text:"云海",progress:0,settled:true,quiet:false,reduced:false)
        check(view.lapForTest==0,"reusing title view clears the old animation")
    }

    private static func artistChecks(_ m:Home,_ d:DesktopPlayer,reduced:Bool) async {
        d.focusForCheck(active:true)
        let candidate=m.library.rows.values.filter {row in
            guard row.canPlay else {return false}
            let name=(row.artist as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:12)])
            let song=(row.title as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:14,weight:.semibold)])
            return (155...205).contains(name.width) && song.width<120
        }.sorted{$0.title<$1.title}.first
        if let id=candidate?.id,let index=m.library.offsets[id] {m.data.track=index}
        d.focusForCheck(active:false)
        await wait(0.38)
        d.hoverForCheck(true)
        await wait(0.59)
        guard let panel=d.islandPanel,let root=panel.contentView else {check(false,"expanded island");return}
        root.layoutSubtreeIfNeeded()
        guard let artist:IslandTitleView=musicView(root,matching:{$0.line == .artist}),
              let song:IslandTitleView=musicView(root,matching:{$0.line == .title}) else {
            check(false,"both title and artist mounted");return
        }
        let name=candidate?.artist ?? "沿海乐队 / 夏日合唱团 / 山谷管弦乐团"
        func show(_ text:String,settled:Bool=true,reduce:Bool=false) {
            artist.configure(track:"artist-test",text:text,progress:1,settled:settled,
                             quiet:true,reduced:reduce,line:.artist)
        }
        if candidate==nil {show(name,reduce:reduced)}
        let a=artist.convert(artist.bounds,to:nil),b=song.convert(song.bounds,to:nil)
        if let search=musicBox(panel,"island.search") {
            check(!a.intersects(b) && abs(a.minX-b.minX)<1 && a.maxX<search.minX,
                  "two separate lines clear of search")
        }
        check(artist.titleForTest==name && (candidate==nil || song.lapForTest==0),
              "expanded island displays full artist without moving a short title")
        if !reduced {
            print("Artist",a,"lap",artist.lapForTest,"period",artist.periodForTest)
            check(artist.lapForTest>a.width && artist.repeatsForTest &&
                  abs(artist.restForTest-1.8)<0.001 && artist.restForTest==song.restForTest,
                  "long artist scrolls with the title's rest and repeats")
            await snap(panel,"expanded",delay:0)
            song.configure(track:"pair",text:"夏日傍晚的一封信（现场演奏版）",
                           progress:1,settled:true,quiet:false,reduced:false)
            check(song.repeatsForTest && artist.repeatsForTest && song.periodForTest != artist.periodForTest,
                  "two long lines complete independent laps")
            show("海风")
            check(!artist.repeatsForTest && artist.lapForTest==0 && song.repeatsForTest,
                  "short artist stops independently")
            show(name,settled:false)
            check(artist.lapForTest==0,"artist waits for the slide or spring to finish")
        }
        show(name,reduce:true)
        check(artist.lapForTest==0,"reduced motion keeps artist still")
        if !reduced {show(name)}
        d.hoverForCheck(false)
        await wait(0.78)
        root.layoutSubtreeIfNeeded()
        let compact:IslandTitleView?=musicView(root,matching:{$0.line == .artist})
        check(!d.islandExpanded && compact==nil && artist.lapForTest==0,
              "compact island removes the artist and stops its animation")
    }

}
