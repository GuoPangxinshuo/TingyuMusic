import AppKit

extension RoomTests {
    // Read the laid-out views rather than inferring motion from the visibility flag.
    private struct SlideFrame {
        let page:NSRect
        let panel:NSRect?
        let jacket:NSRect
        let transport:NSRect
        let lyrics:NSRect?
        var x:CGFloat {page.minX}
    }

    static func sidebarSlideChecks(_ app:Desk) async {
        let w=app.win!,m=app.m
        let expected=folder.appendingPathComponent("test-profile").resolvingSymlinksInPath()
        guard runQA,m.folder.resolvingSymlinksInPath().path==expected.path,
              !m.onlinePermitted,w.alphaValue==0,w.ignoresMouseEvents,!w.canBecomeKey,
              !m.playing,!m.opening,let root=w.contentView else {
            check(false,"isolated idle window required")
            done()
            return
        }

        m.data.masterMuted=true
        m.data.sounds=false
        m.data.oceanVolume=0
        m.data.afterHours=nil
        m.data.low=false
        m.mix.refresh(m.data)
        if let track=m.data.library.first(where:{$0.title=="爱人错过"}),
           let i=m.library.offsets[track.id],m.library.rows[track.id]?.canPlay==true {
            m.data.track=i
        } else if m.library.rows[m.currentTrack.id]?.canPlay != true {m.data.track=0}
        let song=m.currentTrack.id
        // A borderless offscreen fixture can match the fullscreen player's
        // content rect without changing the user's active Space.
        w.styleMask = [.borderless]
        w.contentAspectRatio=NSSize(width:1280,height:776)
        w.setFrame(NSRect(x:0,y:0,width:1280,height:776),display:true)
        m.hidden=false
        m.directoryVisible=true
        m.visit(.player)
        m.listening.songDetails=false
        await wait(1.1)
        func box(_ name:String)->NSRect? {
            guard let view:MusicProbe.Marker=musicView(root,matching:{$0.name==name}) else {return nil}
            return view.convert(view.bounds,to:root)
        }
        func frame()->SlideFrame? {
            root.layoutSubtreeIfNeeded()
            guard let page=box("music.page"),let jacket=box("player.jacket"),
                  let play=box("transport.play") else {return nil}
            return SlideFrame(page:page,panel:box("directory.panel"),jacket:jacket,transport:play,
                              lyrics:box("player.cues"))
        }
        guard let start=frame(),let panel=start.panel,start.x>190 else {
            check(false,"paused record with sidebar required")
            done()
            return
        }
        let reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let width=root.bounds.width
        print("Paused",root.bounds,"inset",start.x,"quiet",m.quietGraphics,"reduce",reduced)
        check(m.onRecordPage && !m.playing && abs(panel.maxX-start.x)<1,"sidebar touches paused page")
        await snap(w,"slide-open",delay:0)
        let tap=Task { @MainActor in await clickMusic(w,"directory.close") }
        var samples=[SlideFrame]()
        let began=ProcessInfo.processInfo.systemUptime
        while ProcessInfo.processInfo.systemUptime-began<0.86 {
            await wait(0.012)
            guard !m.sidebarPresented,let f=frame() else {continue}
            if f.x<0.2 && f.panel==nil {break}
            if f.x>1 && f.x<start.x-1 && abs(f.x-(samples.last?.x ?? start.x))>0.5 {
                samples.append(f)
                print("Closing  panel/page/right/jacket/lyrics/play",
                      [f.panel?.maxX ?? -1,f.x,f.page.maxX,f.jacket.width,f.lyrics?.minX ?? -1,f.transport.midX].map{Int($0.rounded())})
            }
        }
        await tap.value
        await wait(0.12)
        guard let end=frame() else {check(false,"missing player after close");done();return}
        check(!m.directoryVisible && end.panel==nil && abs(end.x)<1 && abs(end.page.maxX-width)<1 &&
              box("directory.open") != nil,"close removes sidebar and fills the window")
        if !reduced {
            check(samples.count>=2 && zip(samples,samples.dropFirst()).allSatisfy{$0.x>$1.x},
                  "header click renders distinct ordered intermediate positions")
            check(!samples.isEmpty && samples.allSatisfy{
                abs(($0.panel?.maxX ?? -40)-$0.x)<2 && abs(($0.panel?.width ?? 0)-panel.width)<2 &&
                abs($0.page.maxX-width)<2
            },"panel slides without shrinking, gap or right edge drift")
            let middle=samples.filter{$0.x>start.x*0.12 && $0.x<start.x*0.88}
            check(middle.contains{$0.jacket.minX<start.jacket.minX && $0.jacket.minX>end.jacket.minX &&
                  $0.jacket.width>start.jacket.width && $0.jacket.width<end.jacket.width &&
                  $0.transport.midX<start.transport.midX && $0.transport.midX>end.transport.midX},
                  "cover moves and grows alongside the transport")
            if let a=start.lyrics,let b=end.lyrics {
                check(middle.contains{guard let line=$0.lyrics else {return false};return line.minX<a.minX && line.minX>b.minX},
                      "lyrics reflow between their open and closed positions")
            }
        }
        await snap(w,"slide-closed",delay:0)
        await clickMusic(w,"directory.open")
        await wait(0.20)
        check(m.sidebarPresented && abs((frame()?.x ?? -1)-start.x)<1,"player button restores full sidebar")
        if !reduced {
            m.closeDirectory()
            let began=ProcessInfo.processInfo.systemUptime
            var reversed=false
            while ProcessInfo.processInfo.systemUptime-began<0.5 {
                await wait(0.012)
                if let f=frame(),f.x>0.15*start.x,f.x<0.75*start.x {
                    m.toggleDirectory()
                    reversed=true
                    print("Reversing at",f.x)
                    break
                }
            }
            await wait(0.52)
            check(reversed && m.sidebarPresented && abs((frame()?.x ?? -1)-start.x)<1,
                  "reopening mid-slide cancels removal")
            if !m.sidebarPresented {m.toggleDirectory();await wait(0.55)}
            m.data.low=true
            await wait(0.26)
            m.closeDirectory()
            let lowStart=ProcessInfo.processInfo.systemUptime
            var captured=false
            while ProcessInfo.processInfo.systemUptime-lowStart<0.45 {
                await wait(0.012)
                if let f=frame(),f.x>0.15*start.x,f.x<0.78*start.x,f.panel != nil {
                    print("Low power mid-slide",f.x)
                    await snap(w,"slide-middle",delay:0)
                    captured=true
                    break
                }
            }
            await wait(0.46)
            check(captured && frame()?.panel==nil && !m.sidebarPresented,"low graphics retains visible motion and settles")
        }
        check(m.onRecordPage && m.currentTrack.id==song && !m.playing && !m.opening && m.mix.muted,
              "slide preserves the paused song and player")
        done()
    }
}
