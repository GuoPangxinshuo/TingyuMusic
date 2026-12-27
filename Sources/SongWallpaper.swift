import SwiftUI
import AppKit

// This window lives behind Finder's icons. It never changes a persistent
// desktop picture or joins the app's list of document windows.
final class SongWallpaper:NSObject {
    private(set) var window:NSWindow?
    private weak var model:Home?
    private var sleeping=false
    private var displayed:WallpaperFrame?
    override init() {
        super.init()
        let center=NSWorkspace.shared.notificationCenter
        center.addObserver(self,selector:#selector(sleep),name:NSWorkspace.screensDidSleepNotification,object:nil)
        center.addObserver(self,selector:#selector(wake),name:NSWorkspace.screensDidWakeNotification,object:nil)
    }
    @objc private func sleep() {sleeping=true;close()}
    @objc private func wake() {sleeping=false;model?.desktopSync()}
    func sync(_ m:Home,screen:NSScreen?,roomVisible:Bool=false) {
        model=m
        guard m.data.extras.wallpaper,!roomVisible,!sleeping,!m.immersiveRequested,
              let screen=screen ?? NSScreen.main else {close();return}
        if window == nil {
            let wall=NSWindow(contentRect:screen.frame,styleMask:.borderless,
                              backing:.buffered,defer:false,screen:screen)
            wall.isReleasedWhenClosed=false
            wall.hasShadow=false
            wall.isRestorable=false
            wall.ignoresMouseEvents=true
            wall.canHide=false
            wall.isExcludedFromWindowsMenu=true
            wall.level=NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.desktopWindow))+1)
            wall.collectionBehavior=[.canJoinAllSpaces,.stationary,.ignoresCycle]
            wall.backgroundColor=NSColor(cgColor:rgb(0x172936))
            if runQA {wall.alphaValue=0}
            window=wall
        }
        guard let wall=window else {return}
        if wall.frame != screen.frame {wall.setFrame(screen.frame,display:false)}
        let value=WallpaperFrame(style:m.scenery,folder:m.folder,
                                 song:m.scenery.scene == .bay ? m.currentTrack.id:"",
                                 low:m.quietGraphics,playing:m.playing && !m.opening)
        if value != displayed {
            displayed=value
            let root=WallpaperView(state:value)
            if let host=wall.contentView as? NSHostingView<WallpaperView> {host.rootView=root}
            else {
                let host=NSHostingView(rootView:root)
                host.sizingOptions=[]
                wall.contentView=host
            }
        }
        if !runQA && !wall.isVisible {wall.orderFrontRegardless()}
    }
    func close() {
        window?.orderOut(nil)
        window?.contentView=nil
        window=nil
        displayed=nil
    }
    deinit {NSWorkspace.shared.notificationCenter.removeObserver(self)}
}

private struct WallpaperFrame:Equatable {
    let style:SceneryStyle
    let folder:URL
    let song:String
    let low:Bool
    let playing:Bool
}
private struct WallpaperView:View {
    let state:WallpaperFrame
    @State private var photo:ScenePhoto?
    var body:some View {
        let request=state.style.request(state.style.scene,folder:state.folder)
        return PlayerScenery(photo:photo,style:state.style,seed:state.song,gallery:false,panorama:true,
                             low:state.low,immersive:true,playing:state.playing)
            .task(id:request) {
                guard let request=request else {photo=nil;return}
                let image=await SceneryStore.shared.photo(request)
                if !Task.isCancelled {photo=image}
            }
    }
}

// A local Core Animation clock drives only the small overlays. Scaling this
// stage mirrors the underlying photo's centered aspect-fill crop on resize.
struct WindowMotion:NSViewRepresentable {
    let scene:Landscape
    let playing:Bool
    var bayIndex:Int=0
    func makeNSView(context:Context)->MovingScenery {MovingScenery(frame:.zero)}
    func updateNSView(_ view:MovingScenery,context:Context) {view.update(scene,playing,bayIndex:bayIndex)}
    static func dismantleNSView(_ view:MovingScenery,coordinator:()) {view.stop()}
}

final class MovingScenery:NSView {
    private let stage=CALayer()
    private var scene:Landscape?
    private var bayIndex=0
    private var playing=false
    private var moving=false
    private var installed=false
    private var lastSize:CGSize = .zero
    override var isFlipped:Bool {true}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true
        layer?.masksToBounds=true
        stage.speed=0
        layer?.addSublayer(stage)
        setAccessibilityElement(false)
    }
    required init?(coder:NSCoder) {nil}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let win=window {
            for event in [NSWindow.didChangeOcclusionStateNotification,NSWindow.didMiniaturizeNotification,
                          NSWindow.didDeminiaturizeNotification] {
                NotificationCenter.default.addObserver(self,selector:#selector(sync),name:event,object:win)
            }
        }
        sync()
    }
    override func viewDidHide() {super.viewDidHide();sync()}
    override func viewDidUnhide() {super.viewDidUnhide();sync()}
    override func layout() {super.layout();sync()}

    func update(_ selection:Landscape,_ play:Bool,bayIndex:Int=0) {
        let theme=selection == .bay ? min(2,max(0,bayIndex)) : 0
        if selection != scene || theme != self.bayIndex {
            stop()
            scene=selection
            self.bayIndex=theme
        }
        playing=play
        sync()
    }
    func stop() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for plane in stage.sublayers ?? [] {
            plane.removeAllAnimations()
            plane.removeFromSuperlayer()
        }
        stage.speed=0
        stage.timeOffset=0
        stage.beginTime=0
        installed=false
        scene=nil
        playing=false
        moving=false
        lastSize = .zero
        CATransaction.commit()
    }
    private var visible:Bool {
        guard let w=window,!w.isMiniaturized,!isHiddenOrHasHiddenAncestor else {return false}
        #if TEST_ROOM
        if runQA {return true}
        #endif
        return w.isVisible && w.occlusionState.contains(.visible)
    }
    @objc private func sync() {
        guard let scene=scene else {return}
        let animate=playing && visible && !bounds.isEmpty
        guard !installed || lastSize != bounds.size || moving != animate else {return}
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {CATransaction.commit()}
        if !installed && (animate || scene == .train) {
            switch scene {
            case .stars:
                stage.bounds=CGRect(x:0,y:0,width:2880,height:1920)
                nightSky()
            case .bay:
                stage.bounds=CGRect(x:0,y:0,width:1546,height:330)
                pixelBay()
            case .train:
                stage.bounds=CGRect(x:0,y:0,width:1024,height:640)
                railway()
            default:return
            }
            installed=true
        }
        guard installed else {return}
        if lastSize != bounds.size && !bounds.isEmpty {
            lastSize=bounds.size
            let sx=bounds.width/stage.bounds.width,sy=bounds.height/stage.bounds.height
            let scale=max(sx,sy)
            stage.position=CGPoint(x:bounds.midX,y:bounds.midY)
            stage.setAffineTransform(scene == .train ? CGAffineTransform(scaleX:sx,y:sy)
                                                    : CGAffineTransform(scaleX:scale,y:scale))
        }
        guard animate != moving else {return}
        let now=CACurrentMediaTime()
        if animate {
            let elapsed=stage.timeOffset
            stage.speed=1
            stage.timeOffset=0
            stage.beginTime=(stage.superlayer?.convertTime(now,from:nil) ?? now)-elapsed
        } else {
            let elapsed=stage.convertTime(now,from:nil)
            stage.speed=0
            stage.timeOffset=elapsed
        }
        moving=animate
    }

    private func nightSky() {
        // Coordinates of the brighter stars on the 2880 x 1920 original.
        // Independent intensity envelopes keep the constellation stationary.
        let lights:[(Int,Int)]=[
            (282,241),(604,145),(980,402),(1365,189),(1717,101),(2089,318),
            (2529,30),(2728,184),(230,409),(603,659),(822,669),(1835,607),
            (2200,479),(2653,507),(75,778),(526,909),(767,995),(1110,743),
            (1762,969),(2315,845),(2507,910),(2767,934),(205,1158),(683,1150),
            (883,1280),(1210,1181),(1958,1334),(2264,1085),(2600,1272),(2829,1353)
        ]
        for (i,point) in lights.enumerated() {
            let d=CGFloat(36+i*17%25)
            let rect=CGRect(x:CGFloat(point.0)-d/2,y:CGFloat(point.1)-d/2,width:d,height:d)
            let light=add(MotionPaint.star,rect)
            let flicker=CAKeyframeAnimation(keyPath:"opacity")
            flicker.values=[0.03,0.23,0.11,0.68,0.21,0.34,0.08,0.96,0.03]
            flicker.keyTimes=[0,0.11,0.25,0.31,0.38,0.56,0.72,0.83,1]
            flicker.calculationMode = .cubic
            flicker.timeOffset=Double(i*19%41)/10
            repeatMotion(flicker,light,duration:3.7+Double(i*13%29)/10)
        }
        meteor(from:CGPoint(x:2340,y:410),to:CGPoint(x:1720,y:746),delay:2.1,span:0.92)
        meteor(from:CGPoint(x:466,y:576),to:CGPoint(x:876,y:791),delay:16.7,span:0.77)
        meteor(from:CGPoint(x:1480,y:526),to:CGPoint(x:890,y:956),delay:28.4,span:1.06)
    }
    private func meteor(from start:CGPoint,to end:CGPoint,delay:Double,span:Double) {
        let sprite=add(MotionPaint.trail,CGRect(x:0,y:0,width:240*span,height:21*span))
        sprite.opacity=0
        sprite.setAffineTransform(CGAffineTransform(rotationAngle:atan2(end.y-start.y,end.x-start.x)))
        let path=CABasicAnimation(keyPath:"position")
        path.fromValue=NSValue(point:start)
        path.toValue=NSValue(point:end)
        let burn=CAKeyframeAnimation(keyPath:"opacity")
        burn.values=[0,0.28,0.97,0.77,0]
        burn.keyTimes=[0,0.16,0.43,0.64,1]
        let group=CAAnimationGroup()
        path.beginTime=delay
        burn.beginTime=delay
        path.duration=span
        burn.duration=span
        group.animations=[path,burn]
        group.duration=39
        group.repeatCount = .infinity
        group.preferredFrameRateRange=CAFrameRateRange(minimum:15,maximum:30,preferred:30)
        sprite.add(group,forKey:"meteor")
    }

    private func pixelBay() {
        // The three strips share the same horizon, but the pier, sailboats
        // and lighthouse occupy different parts of the water.
        let patches=[(455,301),(613,314),(684,292),(805,307),(851,281),
                     (883,253),(920,298),(949,319),(1006,269),(1071,302)]
        for (i,point) in patches.enumerated() {
            let strip=MotionPaint.water(bayIndex,i,reflecting:(4...7).contains(i))
            let plane=add(strip,CGRect(x:point.0,y:point.1,width:strip.width,height:strip.height))
            plane.magnificationFilter = .nearest
            plane.minificationFilter = .nearest
            let glint=CAKeyframeAnimation(keyPath:"opacity")
            glint.values=[0.04,0.75,0.14,0.48,0.04]
            glint.keyTimes=[0,0.22,0.48,0.79,1]
            glint.timeOffset=Double(i*7%18)/10
            repeatMotion(glint,plane,duration:2.1+Double(i%4)*0.43)
            let wave=CAKeyframeAnimation(keyPath:"transform.translation.x")
            wave.values=[0,1,2,3,4,3,2,1,0,-1,-2,-3,-4,-3,-2,-1]
            wave.calculationMode = .discrete
            wave.timeOffset=Double(i*11%37)/10
            repeatMotion(wave,plane,duration:3.4+0.33*Double(i%5))
        }
        if bayIndex==1 {
            let veil=add(MotionPaint.aurora,CGRect(x:622,y:39,width:438,height:126))
            drift(veil,delta:14,duration:8.8,back:true)
            let glow=CABasicAnimation(keyPath:"opacity")
            glow.fromValue=0.08
            glow.toValue=0.85
            repeatMotion(glow,veil,duration:5.1,back:true)
        } else {
            for (x,y,d) in [(475,68,28),(820,76,19),(977,48,36)] {
                let cloud=add(MotionPaint.wisp,CGRect(x:x,y:y,width:124,height:14))
                cloud.magnificationFilter = .nearest
                cloud.opacity=bayIndex==0 ? 0.44:0.60
                drift(cloud,delta:64,duration:Double(d),back:true)
            }
        }
    }
    private func railway() {
        let w=stage.bounds.width,h=stage.bounds.height
        let far=add(MotionPaint.town,CGRect(x:0,y:h*0.70,width:w*2,height:h*0.30))
        let track=add(MotionPaint.rail,CGRect(x:0,y:h*0.59,width:w*2,height:h*0.41))
        drift(far,delta:-w,duration:33)
        drift(track,delta:-w,duration:7.4)
        let glass=add(MotionPaint.drops,CGRect(x:-0.03*w,y:-0.09*h,width:1.08*w,height:1.1*h))
        let trickle=CABasicAnimation(keyPath:"transform.translation.y")
        trickle.fromValue=0
        trickle.toValue=h*0.085
        repeatMotion(trickle,glass,duration:8.5)
        let fade=CAKeyframeAnimation(keyPath:"opacity")
        fade.values=[0,0.87,0.76,0]
        fade.keyTimes=[0,0.14,0.85,1]
        repeatMotion(fade,glass,duration:8.5)
    }
    private func add(_ image:CGImage,_ rect:CGRect)->CALayer {
        let plane=CALayer()
        plane.frame=rect
        plane.contents=image
        plane.contentsGravity = .resize
        stage.addSublayer(plane)
        return plane
    }
    private func drift(_ layer:CALayer,delta:CGFloat,duration:Double,back:Bool=false) {
        let move=CABasicAnimation(keyPath:"transform.translation.x")
        move.fromValue=0
        move.toValue=delta
        repeatMotion(move,layer,duration:duration,back:back)
    }
    private func repeatMotion(_ motion:CAPropertyAnimation,_ layer:CALayer,duration:Double,back:Bool=false) {
        motion.duration=duration
        motion.autoreverses=back
        motion.repeatCount = .infinity
        motion.timingFunction=CAMediaTimingFunction(name:back ? .easeInEaseOut:.linear)
        motion.preferredFrameRateRange=CAFrameRateRange(minimum:8,maximum:20,preferred:15)
        layer.add(motion,forKey:motion.keyPath)
    }
    #if TEST_ROOM
    var testMotion:(Landscape?,Bool,Int) {
        let count=(stage.sublayers ?? []).reduce(0) {$0+($1.animationKeys()?.count ?? 0)}
        return (scene,moving,count)
    }
    #endif
}

private enum MotionPaint {
    static let star=bitmap(60,60) { p in
        let colors=[rgb(0xffffff),rgb(0xe1f6ff,0.76),rgb(0xa0c9ff,0.20),rgb(0x76acff,0)]
        guard let light=CGGradient(colorsSpace:pixelSpace,colors:colors as CFArray,
                                   locations:[0,0.12,0.35,1]) else {return}
        let center=CGPoint(x:30,y:30)
        p.c.drawRadialGradient(light,startCenter:center,startRadius:0,endCenter:center,endRadius:30,options:[])
    }
    static let trail=bitmap(320,28) { p in
        p.c.setShouldAntialias(true)
        for i in 0..<32 {
            let u=Double(i)/32
            let x=6+9*u*32
            p.line(0x9bcaff,[x,14,x+9,14],2+7*u,u*u*0.19)
            p.line(0xf7ffff,[x,14,x+9,14],0.6+2*u,u*u*0.94)
        }
        p.paste(star,CGRect(x:280,y:0,width:28,height:28))
    }
    static func water(_ theme:Int,_ n:Int,reflecting:Bool)->CGImage {
        let pearl=[0xffe591,0xe5f4ff,0xfff8ce][theme]
        let sky=[0xf08c80,0x75c8ff,0x7feaff][theme]
        return bitmap(105,15) { p in
            for i in 0..<12 {
                let x=Double((i*27+n*13+i*i*7)%88)
                let y=Double((i*5+n*3)%14)
                p.r(reflecting ? pearl:sky,x,y,Double(2+(7*i+n)%9),1,0.83)
                if i%3==0 {p.r(pearl,x+9,y,3,1,0.73)}
                if i%4==1 {p.r(0x14305e,x-2,y+1,14,1,0.36)}
            }
        }
    }
    static let wisp=bitmap(124,14) { p in
        p.r(0xffefde,21,8,70,2,0.75)
        p.r(0xffe1e2,17,10,55,1,0.6)
        p.r(0xfff6d5,33,6,22,2,0.62)
        p.r(0xffe9d7,61,5,8,3,0.74)
        p.r(0xfff7e0,74,7,32,1,0.86)
        p.r(0xffeded,111,6,10,1,0.8)
        p.r(0xffe6de,4,9,8,1,0.66)
    }
    static let aurora=bitmap(438,126) { p in
        for i in 0..<219 {
            let x=Double(i)*2
            let y=66-20*cos(x*0.016)+16*sin(x*0.009)
            let alpha=sin(.pi*x/438)*0.48
            let height=24+Double((i*13)%21)
            for j in 0..<12 {
                let u=Double(j)/12
                p.r(j<4 ? 0x92ffd5:0x88baff,x,y-height*u,2,4,alpha*(1-u))
            }
        }
    }
    static let town=bitmap(2048,180) { p in
        for tile in [0.0,1024.0] {
            p.at(tile,0) {
                for j in 0..<64 {
                    let x=Double(j*16)
                    let y=Double(76+(j*47)%55)+sin(Double(j)*0.42)*16
                    p.r(j%3==0 ? 0x10192b:0x152239,x,y,16,184-y)
                    for k in 0..<20 where (j*19+k*17)%7<3 {
                        p.r(k%3==1 ? 0xffd49c:0xa5d4ec,x+2+Double(k%3)*4,y+4+Double(k/3)*6,2,2,0.53)
                    }
                }
            }
        }
    }
    static let rail=bitmap(2048,224) { p in
        for tile in [0.0,1024.0] {
            p.at(tile,0) {
                for x in [95.0,703.0] {
                    p.r(0x091422,x,12,5,212)
                    p.r(0x0d1b2a,x-29,14,51,3)
                    p.r(0xffc481,x-29,17,8,3)
                    for j in 1...6 {
                        let radius=Double(j)*2.6
                        p.oval(0xffb271,x-25-radius,19-radius,2*radius,2*radius,0.043)
                    }
                }
                p.line(0x081627,[0,24,96,17,402,37,705,17,967,28,1024,24],1.1)
                p.r(0x08111d,0,211,1024,13)
                p.r(0x182231,0,182,1024,5)
                for i in 0..<16 {p.r(0x101721,Double(i*64),184,4,27)}
            }
        }
    }
    static let drops=bitmap(1080,680) { p in
        p.c.setShouldAntialias(true)
        for index in 0..<380 {
            let x=Double((index*379+index*index*3)%1079)
            let y=Double((index*173+index*index*7)%677)
            let r=Double(index%4)*0.5+0.75
            p.oval(0x11233d,x-r,y-r,2*r,2.6*r,0.56)
            p.oval(0xc7ebff,x-r*0.55,y+0.4*r,r*1.2,r*0.7,0.56)
            if index%8==0 {p.line(0xdeefff,[x,y,x+7,y-Double(index%31+17)],0.65,0.26)}
        }
    }
}
