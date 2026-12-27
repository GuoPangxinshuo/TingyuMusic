import AppKit

extension RoomTests {
    static func islandMotionChecks(_ app:Desk) async {
        let m=app.m
        let desktop=app.desktopPlayer
        let expected=folder.appendingPathComponent("test-profile").resolvingSymlinksInPath()
        guard runQA,m.folder.resolvingSymlinksInPath().path==expected.path,
              !m.onlinePermitted,app.win.ignoresMouseEvents,!m.playing else {
            check(false,"isolated idle player required")
            done()
            return
        }
        m.data.masterMuted=true
        m.mix.refresh(m.data)
        m.data.low=false
        m.data.afterHours=nil
        if let record=m.data.library.first(where:{$0.title=="Come Back For You"}),
           let index=m.library.offsets[record.id] {m.data.track=index}

        await islandFocusChecks(m,desktop)
        m.configure{$0.island=true}
        await wait(0.22)
        guard let panel=desktop.islandPanel else {check(false,"island mounted");done();return}
        check(panel.ignoresMouseEvents && !panel.canBecomeKey && !panel.isVisible,"non-interactive offscreen panel")
        let base=panel.frame
        func shape()->NSRect {
            guard let box=musicBox(panel,"island.capsule") else {return .zero}
            return panel.convertToScreen(box)
        }
        func anchored(_ box:NSRect)->Bool {
            abs(box.midX-base.midX)<1 && abs(box.maxY-base.maxY)<1
        }
        // SwiftUI can commit the layout a tick after the timer updates progress.
        // Capture the visible rebound in the panel's coordinates.
        func captureRebound(opening: Bool) async {
            let name = opening ? "stretch" : "compress"
            let restingWidth = opening ? IslandShape.openSize.width : IslandShape.closedSize.width
            let started = ProcessInfo.processInfo.systemUptime
            var lastWidth: CGFloat = 0
            while ProcessInfo.processInfo.systemUptime - started < 0.65 {
                let box = shape()
                let offset = opening ? box.width - restingWidth : restingWidth - box.width
                if box.width != lastWidth {
                    print(name, box.size, desktop.islandProgress)
                    lastWidth = box.width
                }
                if offset >= 2 {
                    check(panel.frame.contains(box) && anchored(box) && offset <= 5,
                          name + " stays subtle, centered and unclipped")
                    await snap(panel, name, delay: 0)
                    return
                }
                await wait(0.008)
            }
            check(false, name + " missed visible rebound")
        }
        let reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        await snap(panel,"rest")
        check(base.size==IslandShape.closedSize && anchored(shape()),"compact footprint")
        desktop.hoverForCheck(true)
        if !reduced {
            check(desktop.islandProgress==0 && desktop.islandMoving,"hover begins at the compact width")
            await wait(0.10)
            let first=shape()
            print("Opening",first.size,desktop.islandProgress)
            check(anchored(first) && first.width>174 && first.width<IslandShape.openSize.width,"real intermediate opening geometry")
            await snap(panel,"opening",delay:0)
            desktop.sync(m)
            await wait(0.065)
            let second=shape()
            print("Opening later",second.size,desktop.islandProgress)
            check(second.width>first.width && second.width<IslandShape.openSize.width && anchored(second),"continuous anchored expansion")
            await snap(panel,"revealing",delay:0)
            await captureRebound(opening: true)
        } else {
            check(!desktop.islandMoving && desktop.islandProgress==1,"reduced motion settles immediately")
        }
        await wait(0.42)
        check(!desktop.islandMoving && desktop.islandProgress==1 && anchored(shape()) &&
              panel.frame.size==IslandShape.openSize,"settled expanded footprint")
        await snap(panel,"open",delay:0)
        if let lens=musicBox(panel,"island.search") {
            check(lens.minX>0 && lens.maxX<panel.frame.width,"search is reachable inside the island")
        }
        if let play=musicBox(panel,"island.play") {
            check(play.width>=35 && play.maxX<panel.frame.width,"play control travels with capsule")
        }
        desktop.hoverForCheck(false)
        await wait(0.055)
        desktop.hoverForCheck(true)
        await wait(0.17)
        check(!desktop.islandMoving && desktop.islandProgress==1,"brief pointer exit does not flicker")
        desktop.hoverForCheck(false)
        await wait(0.26)
        if !reduced {
            let mid=shape()
            print("Closing",mid.size,desktop.islandProgress)
            check(anchored(mid) && mid.width>174 && mid.width<IslandShape.openSize.width,"real intermediate closing geometry")
            await snap(panel,"closing",delay:0)
        }
        let phase=desktop.islandProgress
        desktop.hoverForCheck(true)
        if !reduced {check(desktop.islandProgress==phase,"reversal continues from displayed progress")}
        await wait(0.48)
        check(desktop.islandProgress==1 && !desktop.islandMoving,"re-entry settles open")
        m.data.low = true
        desktop.hoverForCheck(false)
        if !reduced { await captureRebound(opening: false) }
        await wait(0.25)
        check(panel.frame==base && !desktop.islandMoving && desktop.islandProgress==0,
              "collapse releases extra window area and stops the clock")
        await snap(panel,"returned",delay:0)

        desktop.revealForCheck(m)
        await wait(0.48)
        check(!desktop.islandMoving && desktop.islandProgress==1,"low power song preview settles")
        desktop.hoverForCheck(true)
        await wait(2.24)
        check(desktop.islandProgress==1,"preview respects pointer")
        desktop.hoverForCheck(false)
        await wait(0.23)
        m.configure{$0.island=false}
        check(!desktop.islandMoving && desktop.islandPanel==nil && desktop.islandProgress==0,
              "disabling mid-motion releases panel and timer")
        if !reduced { await islandTrackChecks(m, desktop) }
        check(!m.playing && m.mix.muted,"audio remains silent")
        done()
    }

    // Inject only the foreground state, without activating another app,
    // changing Spaces, or posting synthetic input on the user's desktop.
    private static func islandFocusChecks(_ m:Home,_ desktop:DesktopPlayer) async {
        let track=m.currentTrack.id
        desktop.focusForCheck(active:true)
        m.configure{$0.island=true;$0.captions=true}
        let captions=desktop.captionPanel
        check(captions != nil && desktop.islandPanel == nil && !desktop.islandPending,
              "foreground keeps lyrics without the island")

        desktop.focusForCheck(active:false)
        desktop.sync(m)
        check(desktop.islandPending && desktop.islandPanel == nil,"brief app switch defers mounting")
        desktop.focusForCheck(active:true)
        await wait(0.20)
        check(!desktop.islandPending && desktop.islandPanel == nil && desktop.captionPanel === captions,
              "return cancels a pending island without interrupting lyrics")

        desktop.focusForCheck(active:false)
        await wait(0.20)
        let panel=desktop.islandPanel
        check(panel?.canHide == false && desktop.captionPanel === captions,
              "switching away mounts a hide-resistant player and keeps lyrics")
        desktop.focusForCheck(active:false,hidden:true)
        check(panel != nil && desktop.islandPanel === panel && desktop.captionPanel == nil,
              "hiding keeps the same player and honors desktop lyric visibility")
        desktop.hoverForCheck(true)
        desktop.focusForCheck(active:true)
        check(m.data.extras.island && desktop.islandPanel == nil && !desktop.islandMoving &&
              desktop.captionPanel != nil,"return releases motion without changing the preference")

        desktop.focusForCheck(active:false,hidden:true)
        check(desktop.islandPending,"hiding from the foreground schedules the island")
        m.configure{$0.island=false;$0.captions=false}
        desktop.focusForCheck(active:false)
        await wait(0.20)
        check(!desktop.islandPending && desktop.islandPanel == nil && !m.data.extras.island &&
              !m.playing && m.currentTrack.id == track,"manual off wins and focus never changes playback")
    }

    private static func islandTrackChecks(_ m: Home, _ desktop: DesktopPlayer) async {
        // With two tracks, previous and next both choose the other song. The
        // direction must come from the actual transport action, not row order.
        let songs = m.data.library.filter { $0.fileType.lowercased() == "flac" && m.library.rows[$0.id]?.canPlay == true }
        guard let first = songs.first, let second = songs.dropFirst().first,
              let index = m.library.offsets[first.id] else {
            check(false, "two local FLAC fixtures")
            return
        }
        m.data.track = index
        var shelf = m.data.collection
        shelf.queue = [first.id, second.id]
        shelf.shuffle = false
        m.data.collection = shelf
        m.configure { $0.island = true }
        defer { m.configure { $0.island = false } }
        await wait(0.22)
        guard let panel = desktop.islandPanel else { check(false, "slide panel mounted"); return }
        desktop.hoverForCheck(true)
        await wait(0.52)
        let play = musicBox(panel, "island.play")

        func skip(_ step: Int) {
            // A cold FLAC skip selects immediately. Cancel its worker before
            // handing control back to the run loop so no audio needs to start.
            m.skip(step)
            m.cancelOpening()
            if m.playing { m.togglePlay() }
        }
        for step in [1, -1] {
            let forward = step > 0
            let expected = forward ? second.id : first.id
            skip(step)
            await wait(0.17)
            let pages = desktop.islandPages
            let aligned = pages.count == 2 && pages.last?.track == expected
            let incoming = (pages.last?.offset ?? 0) * CGFloat(step)
            let outgoing = (pages.first?.offset ?? 0) * CGFloat(step)
            check(aligned && incoming > 0 && incoming < 1 && outgoing < 0,
                  forward ? "next slides in from right" : "previous slides in from left")
            await snap(panel, forward ? "island-next" : "island-previous", delay: 0)
            check(play != nil && musicBox(panel, "island.play") == play, "transport stays fixed during slide")
            await wait(0.32)
            check(!desktop.islandMoving && desktop.islandPages.count == 1 &&
                  desktop.islandPages.first?.track == expected, "song slide settles and stops")
        }
        skip(1)
        await wait(0.12)
        let position = desktop.islandPages.first?.offset
        skip(-1)
        check(desktop.islandPages.last?.offset == position, "reversing preserves the displayed cover position")
        await wait(0.46)
        check(m.currentTrack.id == first.id && desktop.islandPages.count == 1 &&
              desktop.islandPages.first?.track == first.id && !desktop.islandMoving,
              "rapid reversal settles on latest track")
        await snap(panel, "island-restored", delay: 0)
    }
}
