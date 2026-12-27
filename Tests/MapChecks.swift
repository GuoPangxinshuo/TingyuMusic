import AppKit
import SwiftUI

extension RoomTests {
    static func mapChecks(_ app:Desk) async {
        let m=app.m
        guard runQA,let qa=ProcessInfo.processInfo.environment["ROOM_QA"],
              m.savedFile.path==qa+"/test-profile/Room.json",
              FileManager.default.homeDirectoryForCurrentUser.path==qa+"/home",
              !m.onlinePermitted,!m.playing,app.win.ignoresMouseEvents else {
            check(false,"isolated silent map fixture");done();return
        }
        let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:580,height:345),
                          styleMask:.borderless,backing:.buffered,defer:false)
        panel.alphaValue=0
        panel.ignoresMouseEvents=true
        panel.isReleasedWhenClosed=false
        defer {panel.contentView=nil;panel.close();done()}
        let host=NSHostingView(rootView:SongMapPage().environmentObject(m))
        host.sizingOptions=[]
        panel.contentView=host
        await wait(0.13)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        check(!panel.isVisible && !m.playing,"map host stays offscreen and silent")
        if !m.library.local.isEmpty {
            let view:StarMapSurface?=musicView(host,matching:{_ in true})
            check(Set(view?.mapPositions.keys.map{$0} ?? [])==Set(m.library.local),"every playable library track is mapped")
            await snap(panel,"map-host",delay:0)
        }

        func row(_ id:String,_ artist:String,_ album:String="",_ status:SongStatus = .local)->SongLine {
            SongLine(id:id,title:"Track "+id,artist:artist,album:album,seconds:105,status:status,format:"FLAC",search:"")
        }
        let songs=[row("1","Duo","Jazz Sessions"),row("2","Duo / Three"),row("3","Ada"),
                   row("4","Bei"),row("5","Cai","Harbour"),row("6","Leaf","Harbour"),
                   row("7","Anna"),row("8","Ming"),row("9","Mei"),row("x","Lost","",.missing)]
        let playlists=[AlbumList(name:"电子精选",ids:["3","4"])]
        var chart=StarMapChart(songs,lists:playlists)
        func group(_ id:String)->String? {chart.groups.first{$0.stars.contains(where:{$0.id==id})}?.name}
        check(StarMapChart([],lists:[]).groups.isEmpty && group("x")==nil,"empty library and missing files")
        check(group("1")=="爵士" && group("2")==group("1"),"artist inherits an unambiguous local hint")
        check(group("3")=="电子" && group("3")==group("4") && group("5")==group("6"),"playlist and album clusters")
        chart.updateTimes(["1":300,"3":45])
        check(chart.brightness("1")>chart.brightness("3") && chart.brightness("3")>chart.brightness("4"),"listening time orders brightness")
        let map=StarMapSurface(frame:panel.contentView!.bounds)
        panel.contentView=map
        var played=[String]()
        map.install(chart,current:"1"){played.append($0)}
        map.layoutSubtreeIfNeeded()
        map.displayIfNeeded()
        let original=map.mapPositions
        check(original.count==9 && original.allSatisfy{map.bounds.contains($0.value) && map.mapNearest($0.value)==$0.key},"distinct hit regions and complete fit")
        map.performAction(.locate)
        let middle=CGPoint(x:map.bounds.midX,y:map.bounds.midY)
        check(map.mapNearest(middle)=="1" && map.mapHover=="1","locate puts current track in focus")
        map.performAction(.grow)
        check(map.mapNearest(middle)=="1","zoom holds the focal point")
        map.performAction(.reset)
        check(map.mapPositions==original,"reset restores all stars")
        guard let start=original["3"] else {check(false,"fixture track found");return}
        func event(_ kind:NSEvent.EventType,_ position:CGPoint)->NSEvent {
            NSEvent.mouseEvent(with:kind,location:map.convert(position,to:nil),modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,
                eventNumber:1,clickCount:1,pressure:1)!
        }
        map.mouseMoved(with:event(.mouseMoved,start))
        check(map.mapHover=="3","hover reveals track")
        map.mouseDown(with:event(.leftMouseDown,start))
        map.mouseUp(with:event(.leftMouseUp,start))
        check(played==["3"] && !m.playing,"tap dispatches exactly one ID to silent spy")
        let end=CGPoint(x:start.x+19,y:start.y-10)
        map.mouseDown(with:event(.leftMouseDown,start))
        map.mouseDragged(with:event(.leftMouseDragged,end))
        map.mouseUp(with:event(.leftMouseUp,end))
        check(played==["3"] && map.mapNearest(end)=="3","pan never triggers playback")
        map.performAction(.reset)
        map.setFrameSize(NSSize(width:780,height:390))
        map.layoutSubtreeIfNeeded()
        check(map.mapPositions.allSatisfy{map.mapNearest($0.value)==$0.key},"resize refits targets")
    }
}
