import AppKit
import AVFoundation
@MainActor enum RoomTests {
    static let folder = saves.deletingLastPathComponent()
    static func wait(_ seconds:Double = 0.53) async {try? await Task.sleep(nanoseconds:UInt64(seconds*1_000_000_000))}
    static func waitForTrack(_ m:Home,limit:Double=15) async {
        let start=ProcessInfo.processInfo.systemUptime
        while m.opening && ProcessInfo.processInfo.systemUptime-start<limit {await wait(0.04)}
    }
    // Keep the temporary readback layer and its removal in a single
    // transaction. Callers must not suspend until the layer is restored.
    static func captureWallFrame(_ wall:AlbumCanvas?,scale:CGFloat)->()->Void {
        guard let wall=wall else {return {}}
        CATransaction.begin();CATransaction.setDisableActions(true)
        let restore=wall.beginWallCapture(scale:scale)
        return {restore();CATransaction.commit()}
    }
    static func snap(_ w:NSWindow,_ name:String,delay:Double=0.53) async {
        if delay>0 {await wait(delay)}
        let v = w.contentView!
        v.layoutSubtreeIfNeeded()
        v.displayIfNeeded()
        CATransaction.flush()
        let wall:AlbumCanvas?=musicView(v,matching:{_ in true})
        let restore=captureWallFrame(wall,scale:w.backingScaleFactor)
        defer {restore()}
        if let layer = v.layer {
            let cg = bitmap(Int(v.bounds.width),Int(v.bounds.height)){ p in
                let c = p.c
                c.setShouldAntialias(true)
                c.interpolationQuality = .high
                if !layer.isGeometryFlipped { c.translateBy(x:0,y:v.bounds.height);c.scaleBy(x:1,y:-1) }
                layer.render(in:c)
            }
            let rep = NSBitmapImageRep(cgImage:cg)
            try! rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
            print(name,cg.width,cg.height,layer.isGeometryFlipped,v.isFlipped)
        }
        if name == "night" || name == "panel-专注" || name.hasPrefix("retina-"),
           let rep = v.bitmapImageRepForCachingDisplay(in:v.bounds) {
            v.cacheDisplay(in:v.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+"-cache.png"))
        }
    }
    static func click(_ w:NSWindow, _ x:Double,_ y:Double,world:Bool=false) async {
        let b = w.contentView!.bounds
        let at = NSPoint(x:world ? x*b.width/1586:x,y:b.height-(world ? y*b.height/992:y))
        let target = w.contentView!.superview!.hitTest(at)
        print("Click", x,y,"hit",target.map{String(describing:type(of:$0))} ?? "nil")
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let event = NSEvent.mouseEvent(with:type,location:at,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            if type == .leftMouseDown {
                print("first mouse",target?.acceptsFirstMouse(for:event) ?? false,"active",NSApp.isActive,"key",w.isKeyWindow)
            }
            NSApp.postEvent(event,atStart:false)
            await wait(0.08)
        }
        await wait(0.33)
    }
    static var failures:[String] = []
    static var count = 0
    static func check(_ condition:Bool,_ name:String){
        count += 1
        if !condition { failures.append(name) }
        print(condition ? "OK":"FAIL",name)
    }
    static func done() {
        print("Checks:",count,"failed:",failures.count,failures.joined(separator:" | "))
        if !failures.isEmpty { exit(1) }
        NSApp.terminate(nil)
    }
    static func sendKey(_ w:NSWindow, _ char:String, _ code:UInt16, _ flags:NSEvent.ModifierFlags = [],type:NSEvent.EventType = .keyDown) async {
        let chars=flags.contains(.shift) ? char.uppercased():char
        let event = NSEvent.keyEvent(with:type,location:.zero,modifierFlags:flags,
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,
            context:nil,characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:code)!
        if flags.contains(.command) {
            let handled = NSApp.mainMenu?.performKeyEquivalent(with:event) ?? false
            print("menu",char,handled)
        }else{NSApp.postEvent(event,atStart:false)}
        await wait(0.38)
    }
    static func findTable(_ view:NSView)->SongsView? {
        if let table=view as? SongsView {return table}
        for child in view.subviews {if let found=findTable(child) {return found}}
        return nil
    }
    static func rowCell(_ window:NSWindow,_ n:Int)->TrackCell? {
        guard let table=findTable(window.contentView!),table.numberOfRows>n else {return nil}
        return table.view(atColumn:0,row:n,makeIfNecessary:false) as? TrackCell
    }
    static func doubleClick(_ window:NSWindow,_ x:Double,_ y:Double) async {
        let at=NSPoint(x:x,y:window.contentView!.bounds.height-y)
        for count in 1...2 {
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                let event=NSEvent.mouseEvent(with:type,location:at,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:count,clickCount:count,pressure:1)!
                NSApp.postEvent(event,atStart:false)
                await wait(0.04)
            }
        }
        await wait(0.37)
    }
    static func run(_ app:Desk) async {
        setbuf(stdout,nil)
        let env=ProcessInfo.processInfo.environment
        if env["CHECK_GLASS"] == "islandCaptions" {await islandCaptionChecks(app);return}
        if env["CHECK_GLASS"] == "islandExtras" {await islandExtrasChecks(app);return}
        if env["CHECK_GLASS"] == "quiz" {await quizChecks(app);return}
        if env["CHECK_GLASS"] == "map" {await mapChecks(app);return}
        if env["CHECK_GLASS"] == "capsule" {await capsuleChecks(app);return}
        if env["CHECK_GLASS"] == "scenery" {await sceneryMotionChecks(app);return}
        if env["CHECK_GLASS"] == "searchMotion" {await searchMotionChecks(app);return}
        if env["CHECK_GLASS"] == "covers" {await coverChecks(app);return}
        if env["CHECK_GLASS"] == "builtins" {builtinMigrationChecks(app);return}
        if env["CHECK_GLASS"] == "sidebarSlide" {await sidebarSlideChecks(app);return}
        if env["CHECK_GLASS"] == "directory" {await directoryChecks(app);return}
        if env["CHECK_GLASS"] == "island" {await islandMotionChecks(app);return}
        check(false,"unknown check")
        done()
    }
}
