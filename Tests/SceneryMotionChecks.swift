import AppKit
import SwiftUI

extension RoomTests {
    // Keep each backdrop in a real hosting view but outside the user's desktop.
    // A stock shot stands in for the private photo; no file picker or network.
    static func sceneryMotionChecks(_ app:Desk) async {
        let m=app.m
        guard runQA,let qa=ProcessInfo.processInfo.environment["ROOM_QA"],
              m.savedFile.path==qa+"/test-profile/Room.json",
              FileManager.default.homeDirectoryForCurrentUser.path==qa+"/home",
              !m.onlinePermitted,!m.playing,app.win.ignoresMouseEvents else {
            check(false,"isolated idle scenery fixture");done();return
        }
        let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:800,height:500),
                          styleMask:.borderless,backing:.buffered,defer:false)
        panel.alphaValue=0
        panel.ignoresMouseEvents=true
        panel.isReleasedWhenClosed=false
        defer {panel.contentView=nil;panel.close();done()}
        let personal=UUID()
        var style=SceneryStyle()
        style.personal=personal
        var photo:ScenePhoto?
        var song="Alone"
        func surface(_ play:Bool,_ low:Bool=false,_ full:Bool=false)->PlayerScenery {
            PlayerScenery(photo:photo,style:style,seed:song,gallery:false,panorama:full,
                           low:low,immersive:full,controls:false,playing:play)
        }
        let host=NSHostingView(rootView:surface(false))
        host.sizingOptions=[]
        panel.contentView=host
        func apply(_ play:Bool,low:Bool=false,full:Bool=false) async {
            host.rootView=surface(play,low,full)
            await wait(0.17)
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            CATransaction.flush()
        }
        func film()->ShoreView? {musicView(host,matching:{_ in true})}
        func layers()->MovingScenery? {musicView(host,matching:{_ in true})}
        func picture()->SceneSurface.Screen? {musicView(host,matching:{_ in true})}
        func stationary()->Bool {
            film()==nil && layers()?.testMotion.1 != true && picture()?.testCamera.1 != true
        }
        check(Landscape.rotation.count==9 && !Landscape.rotation.contains(.personal),
              "automatic rotation stays with the nine built-in scenes")
        check(!panel.isVisible && panel.ignoresMouseEvents,"offscreen, no user input")
        let blocked=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled
        for scene in Landscape.allCases {
            style.selected=scene.rawValue
            style.motion=true
            if scene == .personal {
                let existing=style.request(.road,folder:m.folder)!
                guard let sample=await SceneryStore.shared.photo(existing) else {
                    check(false,"sample photo loaded");return
                }
                photo=ScenePhoto(personal.uuidString,sample.image)
            } else if let request=style.request(scene,folder:m.folder) {
                photo=await SceneryStore.shared.photo(request)
            } else {photo=nil}
            await apply(true)
            let name=scene.rawValue
            check(picture()?.hasPicture==true && (scene == .bay || picture()?.installed==photo?.key),name+" still loaded")
            if blocked {check(stationary(),name+" system motion limits respected");continue}
            if let path=scene.film {
                guard let screen=film() else {check(false,name+" movie view installed");continue}
                for _ in 0..<30 {
                    if screen.filmState.1>0.09 {break}
                    await wait(0.10)
                }
                let state=screen.filmState
                print("Film",path,state)
                check(screen.clip==path && state.1>0 && state.2 && layers()==nil,name+" correct movie clock advances")
                await apply(false)
                let t=screen.filmState.1
                await wait(0.13)
                check(film()===screen && !screen.filmState.2 && abs(t-screen.filmState.1)<0.05,name+" pause holds frame")
                await apply(true,full:true)
                await wait(0.21)
                check(film()===screen && screen.filmState.2 && screen.filmState.1>t,name+" full screen continues playback")
            } else if scene == .personal {
                check(picture()?.testCamera.0==true && film()==nil && layers()==nil,"private photo uses only the camera layer")
                await apply(false)
                check(picture()?.testCamera.0==false && picture()?.testCamera.1==true,"pausing keeps the current crop")
                await apply(true,full:true)
                check(picture()?.testCamera.0==true,"private photo motion resumes")
            } else {
                guard let moving=layers() else {check(false,name+" overlay installed");continue}
                let current=moving.testMotion
                check(current.0==scene && current.1 && current.2>0 && film()==nil,name+" overlays animate without a decoder")
                await snap(panel,name,delay:0)
                await apply(false)
                let stopped=moving.testMotion
                check(!stopped.1 && stopped.2==current.2,name+" pauses in place")
                await apply(true,full:true)
                check(layers()===moving && moving.testMotion.1,name+" full screen resumes clock")
                if scene == .bay {
                    for id in ["likes","catalog"] {
                        song=id
                        await apply(true)
                        check(layers()?.testMotion.1==true && (layers()?.testMotion.2 ?? 0)>0,"animated bay for "+id)
                    }
                }
            }
            await apply(true,low:true)
            check(stationary(),name+" energy saver stops motion")
            style.motion=false
            await apply(true,full:true)
            check(stationary(),name+" manual still mode")
        }
        m.configure{$0.autoScene=false}
        m.data.scenery=style
        m.toggleSceneMotion()
        check(m.scenery.motion==true,"motion switch also works with personal background")
        m.toggleSceneMotion()
        check(m.scenery.motion==false,"motion preference reversible")
    }
}
