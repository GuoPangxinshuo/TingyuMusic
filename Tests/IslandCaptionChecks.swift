import AppKit

extension RoomTests {
    static func islandCaptionChecks(_ app:Desk) async {
        let m=app.m,d=app.desktopPlayer
        guard runQA,let root=ProcessInfo.processInfo.environment["ROOM_QA"],
              m.savedFile.path==root+"/test-profile/Room.json",!m.onlinePermitted,
              app.win.ignoresMouseEvents,!m.playing,!m.opening else {
            check(false,"isolated desktop fixture required");done();return
        }
        m.data.masterMuted=true
        m.mix.refresh(m.data)
        m.configure{$0.island=true;$0.captions=false}
        d.focusForCheck(active:false)
        defer {d.focusForCheck(active:true);done()}
        await wait(0.36)
        guard let panel=d.islandPanel,let view=panel.contentView,panel.ignoresMouseEvents,
              !panel.isVisible else {check(false,"isolated floating panel");return}
        let song=m.currentTrack.id
        let active=NSApp.isActive
        func marker()->MusicProbe.Marker? {musicView(view,matching:{$0.name=="island.captions"})}
        check(marker()==nil && panel.frame.size==IslandShape.closedSize,"compact footprint has no lyrics target")
        d.hoverForCheck(true)
        await wait(0.62)
        guard let box=musicBox(panel,"island.captions"),let lens=musicBox(panel,"island.search"),
              let play=musicBox(panel,"island.play") else {return}
        check(box.width>=30 && box.minX>lens.maxX && box.maxX+31<play.minX,"lyrics target is clear of search and previous")
        let title:IslandTitleView?=musicView(view,matching:{$0.line == .title})
        check(title?.bounds.width==135,"expanded title width unchanged")
        await snap(panel,"captions-off",delay:0)
        // Send the native down/up to the inactive-window click region, never
        // to the global event queue or to the visible desktop app.
        func press() async {
            let point=NSPoint(x:box.midX,y:box.midY)
            view.layoutSubtreeIfNeeded()
            guard let receiver=view.superview?.hitTest(point) else {check(false,"lyrics click region");return}
            let hit=String(describing:type(of:receiver))
            print("Lyrics hit",hit,point)
            guard hit=="Region" else {check(false,"first-click region receives the press");return}
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                let click=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
                if type == .leftMouseDown {receiver.mouseDown(with:click)} else {receiver.mouseUp(with:click)}
            }
            await wait(0.23)
        }
        await press()
        check(d.captionPanel != nil && d.captionsShownForCheck && m.data.extras.captions,"one click shows desktop lyrics and sets preference")
        check(d.captionPanel?.canBecomeKey==false && !panel.canBecomeKey && NSApp.isActive==active,"click does not activate player")
        await snap(panel,"captions-on",delay:0)
        await press()
        check(d.captionPanel==nil && !d.captionsShownForCheck && !m.data.extras.captions,"second click closes and clears the setting")
        m.configure{$0.captions=true}
        check(d.captionsShownForCheck && d.captionPanel != nil,"external setting also lights up the island")
        d.focusForCheck(active:false,hidden:true)
        check(d.captionPanel==nil && !d.captionsShownForCheck,"hide still suppresses captions by default")
        await press()
        check(d.captionPanel?.canHide==false && d.captionsShownForCheck,"explicit click while hidden reveals captions")
        d.hoverForCheck(false)
        await wait(0.69)
        check(d.captionPanel != nil && marker()==nil,"lyrics remain after the island shrinks")
        d.hoverForCheck(true)
        await wait(0.55)
        await press()
        check(d.captionPanel==nil && !m.data.extras.captions,"close after expanding again")
        check(d.islandPanel===panel && !m.playing && m.currentTrack.id==song && d.searchPanel==nil,
              "same island, same track, playback and search undisturbed")
    }
}
