import SwiftUI
import AppKit

// Preserve the current frame until the next photograph finishes decoding.
// The image under the lyrics, controls and deck is the same sharp surface.
struct SceneSurface:NSViewRepresentable {
    let key:String?
    let image:CGImage?
    let pixel:Bool
    let low:Bool
    let camera:Bool
    let playing:Bool
    final class Screen:NSView {
        private let picture = CALayer()
        private(set) var installed:String?
        var hasPicture:Bool {picture.contents != nil}
        override func hitTest(_ point:NSPoint)->NSView? {nil}
        override init(frame:NSRect) {
            super.init(frame:frame)
            wantsLayer=true
            setAccessibilityElement(false)
            layer?.masksToBounds=true
            picture.contentsGravity = .resizeAspectFill
            picture.masksToBounds=true
            layer?.addSublayer(picture)
        }
        required init?(coder:NSCoder){fatalError()}
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.frame = bounds
            CATransaction.commit()
            syncCamera()
        }
        // Move the crop only. A private image never leaves the existing
        // photo layer, and we don't guess whether it contains water or sky.
        private var wantsCamera=false,requested=false,active=false
        private var cameraSize=CGSize.zero
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let win=window {
                for event in [NSWindow.didChangeOcclusionStateNotification,NSWindow.didMiniaturizeNotification,
                              NSWindow.didDeminiaturizeNotification] {
                    NotificationCenter.default.addObserver(self,selector:#selector(syncCamera),name:event,object:win)
                }
            }
            syncCamera()
        }
        override func viewDidHide() {super.viewDidHide();syncCamera()}
        override func viewDidUnhide() {super.viewDidUnhide();syncCamera()}
        private var visible:Bool {
            guard let w=window,!w.isMiniaturized,!isHiddenOrHasHiddenAncestor else {return false}
            #if TEST_ROOM
            if runQA {return true}
            #endif
            return w.isVisible && w.occlusionState.contains(.visible)
        }
        private func resetCamera() {
            guard cameraSize != .zero else {return}
            picture.removeAnimation(forKey:"photoTravel")
            picture.speed=1
            picture.timeOffset=0
            picture.beginTime=0
            cameraSize = .zero
            active=false
        }
        @objc private func syncCamera() {
            guard wantsCamera else {resetCamera();return}
            let run=requested && visible && !bounds.isEmpty
            let resize=cameraSize != bounds.size && !bounds.isEmpty
            guard run != active || (resize && (run || cameraSize != .zero)) else {return}
            let now=CACurrentMediaTime()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer {CATransaction.commit()}
            if cameraSize == .zero {
                picture.beginTime=picture.superlayer?.convertTime(now,from:nil) ?? now
            }
            if resize {
                cameraSize=bounds.size
                func crop(_ zoom:CGFloat,_ x:CGFloat,_ y:CGFloat)->NSValue {
                    let t=CGAffineTransform(a:zoom,b:0,c:0,d:zoom,tx:x*bounds.width,ty:y*bounds.height)
                    return NSValue(caTransform3D:CATransform3DMakeAffineTransform(t))
                }
                let move=CAKeyframeAnimation(keyPath:"transform")
                move.values=[crop(1,0,0),crop(1.044,-0.014,0.009),crop(1.075,0.006,0.017),
                             crop(1.047,0.015,-0.007),crop(1,0,0)]
                move.keyTimes=[0,0.24,0.5,0.76,1]
                move.calculationMode = .cubic
                move.duration=38
                move.repeatCount = .infinity
                move.beginTime=0.00001
                move.preferredFrameRateRange=CAFrameRateRange(minimum:10,maximum:24,preferred:15)
                picture.add(move,forKey:"photoTravel")
            }
            if run && picture.speed==0 {
                let phase=picture.timeOffset
                picture.speed=1
                picture.timeOffset=0
                picture.beginTime=(picture.superlayer?.convertTime(now,from:nil) ?? now)-phase
            } else if !run && active {
                let phase=picture.convertTime(now,from:nil)
                picture.speed=0
                picture.timeOffset=phase
            }
            active=run
        }
        #if TEST_ROOM
        var testCamera:(Bool,Bool) {(active,picture.animation(forKey:"photoTravel") != nil)}
        #endif
        func install(_ input:SceneSurface) {
            wantsCamera=input.camera
            requested=input.playing
            defer {syncCamera()}
            guard let key = input.key, let image = input.image, installed != key else {return}
            resetCamera()
            var visible=window?.isKeyWindow==true && window?.occlusionState.contains(.visible)==true
            #if TEST_ROOM
            if runQA,ProcessInfo.processInfo.environment["EXERCISE_TRANSITIONS"] != nil {visible=true}
            #endif
            let animated=installed != nil && visible && !input.low && window?.inLiveResize != true &&
                !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer {CATransaction.commit()}
            picture.removeAnimation(forKey:"landscape")
            if animated {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.32
                fade.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
                picture.add(fade,forKey:"landscape")
            }
            let sampling:CALayerContentsFilter=input.pixel ? .nearest:.linear
            picture.magnificationFilter=sampling
            picture.minificationFilter=sampling
            picture.contents=image
            installed=key
        }
    }
    func makeNSView(context:Context)->Screen {Screen(frame:.zero)}
    func updateNSView(_ view:Screen,context:Context) {view.install(self)}
}

struct PlayerScenery:View {
    let photo:ScenePhoto?
    let style:SceneryStyle
    let seed:String
    let gallery:Bool
    let panorama:Bool
    let low:Bool
    var immersive=false
    var controls=false
    var playing=false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.roomLight) private var light
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.sceneryGlass) private var glass

    // Leave the horizon open. The edge at the top carries the window
    // controls, the lower edge holds the filmstrip or the single lyric.
    private var edges:LinearGradient {
        let ink = Color(0x091d28)
        let top = glass?.topShade ?? 0.35
        let bottom = glass?.bottomShade ?? 0.35
        let lower = gallery ? 0.68 : (panorama ? 0.54 : bottom)
        return LinearGradient(stops:[
            .init(color:ink.opacity(top),location:0),
            .init(color:ink.opacity(top),location:0.105),
            .init(color:.clear,location:0.24),
            .init(color:.clear,location:gallery ? 0.40:(panorama ? 0.50:0.60)),
            .init(color:ink.opacity(lower),location:gallery ? 0.72:0.81),
            .init(color:ink.opacity(bottom),location:0.92),
            .init(color:ink.opacity(bottom),location:1)
        ],startPoint:.top,endPoint:.bottom)
    }
    private var shade:LinearGradient {
        let ink=Color(0x0b202c)
        let deep=contrast == .increased ? 0.86:(style.scene == .sunset ? 0.62:0.72)
        return LinearGradient(stops:[
            .init(color:ink.opacity(0.04),location:0),
            .init(color:ink.opacity(0.07),location:0.28),
            .init(color:ink.opacity(0.21),location:0.40),
            .init(color:ink.opacity(deep),location:0.526),
            .init(color:ink.opacity(deep),location:0.77),
            .init(color:ink.opacity(deep-0.18),location:1)
        ],startPoint:.leading,endPoint:.trailing)
    }
    var body:some View {
        GeometryReader { box in
            let bay=style.scene == .bay
            let index=bay ? RecordArt.bay(RecordArt.number(seed)):0
            let key=bay ? "bay-"+String(index):photo?.key
            let scene=style.scene
            let ready=bay || key == (scene == .personal ? style.personal?.uuidString : scene.rawValue)
            let motion=ready && style.motion != false && !low && !still &&
                light?.low != true && !ProcessInfo.processInfo.isLowPowerModeEnabled
            ZStack {
                Color(0x1b2537)
                SceneSurface(key:key,image:bay ? RecordArt.bays[index]:photo?.image,
                             pixel:bay,low:low,camera:motion && scene == .personal,playing:playing)
                    .frame(width:box.size.width,height:box.size.height)
                    #if TEST_ROOM
                    .musicTarget("scenery.shown."+(key ?? "loading"))
                    #endif
                // Only a single selected scene can decode. The still remains
                // visible during photo loads and before a video's first frame.
                if motion,let film=scene.film {
                    SceneryFilm(clip:film,playing:playing)
                        .frame(width:box.size.width,height:box.size.height)
                        .id(film).transition(.identity)
                } else if ready && (scene == .train || (motion && (scene == .stars || bay))) {
                    WindowMotion(scene:scene,playing:motion && playing,bayIndex:index)
                        .frame(width:box.size.width,height:box.size.height)
                        .id(scene).transition(.identity)
                }
                AlbumReflection()
                if bay && !gallery && !panorama {
                    SleeveShading()
                } else {
                    if !gallery && !panorama {shade}
                    if !immersive || controls {edges}
                }
                if style.darkness>0 {Color(0x05091a).opacity(style.darkness)}
            }.frame(width:box.size.width,height:box.size.height).clipped()
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

// Use the same doorway on the record page and in the full landscape.
struct SceneryButton:View {
    let m:Home
    var body:some View {
        ListAction {m.chooseScene(true)} label:{
            HStack(spacing:6){
                Glyph("as.scene",16).foregroundColor(.waterSoft)
                Text("背景")
            }.font(.system(size:13,weight:.medium)).foregroundColor(.milk)
                .padding(.horizontal,8).frame(height:32).contentShape(Rectangle())
        }.fixedSize().help("选择听歌背景  ⇧⌘P").musicTarget("player.scenery")
    }
}

private struct SceneThumbnail:View {
    let item:Landscape
    let request:SceneRequest?
    let bay:Int
    let width:CGFloat
    let selected:Bool
    let compact:Bool
    @State private var preview:CGImage?
    @State private var hovering=false
    private var height:CGFloat {min(compact ? 57:79,(width*0.635).rounded())}
    private var shape:RoundedRectangle {RoundedRectangle(cornerRadius:compact ? 9:12,style:.continuous)}
    private var picture:some View {
        ZStack {
            Color(0x243344).opacity(0.76)
            if item == .bay {
                Image(decorative:RecordArt.bays[bay],scale:1).interpolation(.none).resizable().scaledToFill()
            } else if let image=preview {
                Image(decorative:image,scale:1).resizable().interpolation(.high).scaledToFill()
            } else if request==nil {
                Glyph("plus",compact ? 19:24).foregroundColor(.milk)
            }
        }.frame(width:width-6,height:height-6).clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.23),lineWidth:0.7))
            .padding(3)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius:compact ? 11:14,style:.continuous)
                        .strokeBorder(Color.waterText,lineWidth:1.5)
                } else if hovering || request==nil && item == .personal {
                    RoundedRectangle(cornerRadius:compact ? 11:14,style:.continuous)
                        .strokeBorder(.white.opacity(hovering ? 0.82:0.42),
                                      style:StrokeStyle(lineWidth:1.1,dash:hovering ? []:[4,3]))
                }
            }
    }
    var body:some View {
        VStack(spacing:compact ? 4:6) {
            picture.overlay(alignment:.bottomTrailing) {
                if selected {
                    Glyph("checkmark",9)
                        .fontWeight(.semibold).foregroundColor(Color(0x172931))
                        .frame(width:16,height:16)
                        .background(Circle().fill(Color.waterLight))
                        .padding(6)
                }
            }
            Text(item.title).font(.system(size:compact ? 11.5:12.5,weight:selected ? .semibold:.regular))
                .lineLimit(1).foregroundColor(selected ? Color.waterLight:.milk.opacity(hovering ? 1:0.85))
        }.frame(width:width).contentShape(Rectangle())
            .onHover{hovering=$0}
            .task(id:request) {
                guard let request=request else {preview=nil;return}
                let image=await SceneryStore.shared.thumbnail(request)
                guard !Task.isCancelled else {return}
                preview=image
            }
    }
}

struct SceneryPicker:View {
    @ObservedObject var m:Home
    let compact:Bool
    private var scene:Landscape {m.scenery.scene}
    private var pad:CGFloat {compact ? 23:33}
    private var header:some View {
        HStack(spacing:compact ? 15:21) {
            DirectoryButton(m: m)
            HStack(spacing:9) {
                Glyph("as.scene",16).foregroundColor(.waterSoft)
                Text("听歌背景").font(.system(size:16,weight:.semibold))
            }
            Spacer()
            ListAction {m.pickPhoto()} label:{
                HStack(spacing:6) {
                    Glyph(m.savingPhoto ? "hourglass":"folder",14)
                    Text(m.savingPhoto ? "正在读取…":(m.scenery.personal==nil ? "选本机照片…":"换一张照片…"))
                }.frame(height:32).contentShape(Rectangle())
            }.disabled(m.savingPhoto).help("从这台 Mac 选择照片").musicTarget("scene.import")
            ListAction {m.showPanorama(!m.listening.panorama)} label:{
                HStack(spacing:6) {
                    Glyph(m.listening.panorama ? "as.record":"viewfinder",16)
                    Text(m.listening.panorama ? "返回唱片":"全景听歌")
                }.padding(.horizontal,14).frame(height:32)
                    .background(WaterPill())
                    .contentShape(Capsule())
            }.help(m.listening.panorama ? "返回完整的唱片和歌词":"收起封面，听歌时只看风景和当前一句歌词")
                .musicTarget("scene.panorama")
            ListAction {m.chooseScene(false)} label:{
                Text("完成").fontWeight(.medium).foregroundColor(.waterText)
                    .padding(.horizontal,19).frame(height:32)
                    .background(WaterPill())
                    .contentShape(Capsule())
            }.help("记住选择，返回播放  ↩ / Esc").musicTarget("scene.done")
        }.font(.system(size:13.5,weight:.medium)).foregroundColor(.milk)
            .shadow(color:.black.opacity(0.55),radius:1.5,y:0.75)
            .frame(height:compact ? 43:51).padding(.horizontal,pad)
    }
    private var brightness:some View {
        HStack(spacing:2) {
            ForEach(0..<3,id:\.self){level in
                let on=level==m.scenery.level
                let title=["明亮","柔和","夜色"][level]
                ListAction {m.dimLandscape(level)} label:{
                    HStack(spacing:5) {
                        Glyph(["sun.max","sun.haze","moon.stars"][level],13)
                        Text(title).font(.system(size:12.5,weight:on ? .semibold:.regular))
                    }.foregroundColor(on ? Color.waterLight:.milk.opacity(0.88))
                    .frame(width:compact ? 67:75,height:29)
                    .background { if on { WaterPill(bright:true) } }
                    .contentShape(Capsule())
                }.accessibilityLabel("背景亮度，"+title)
                    .accessibilityAddTraits(on ? .isSelected:[])
                    .musicTarget("scene.light."+String(level))
            }
        }.padding(3).background(DeckGlass(radius:17.5,toolbar:true))
            .modifier(LensResponse(radius:17.5))
    }
    private var caption:some View {
        HStack(alignment:.bottom,spacing:12) {
            VStack(alignment:.leading,spacing:4) {
                Text(scene.title).font(.system(size:compact ? 23:28,weight:.semibold)).tracking(1.2)
                Text(scene.credit).font(.system(size:compact ? 11.5:12.5)).foregroundColor(.white.opacity(0.86))
            }.foregroundColor(.white).shadow(color:.black.opacity(0.5),radius:4,y:1)
                .id(scene).transition(.opacity)
            Spacer()
            SceneryMotionButton(m:m).background(WaterPill())
            brightness
        }.padding(.horizontal,4)
    }
    private func film(_ width:CGFloat)->some View {
        let gap:CGFloat=compact ? 7:10
        let options=Landscape.allCases
        let side=max(1,(width-gap*CGFloat(options.count-1))/CGFloat(options.count))
        let index=RecordArt.bay(RecordArt.number(m.currentTrack.id))
        return HStack(spacing:gap) {
            ForEach(options) {item in
                let selected=item==scene
                let file=m.scenery.request(item,folder:m.folder)
                ListAction {m.selectLandscape(item)} label:{
                    SceneThumbnail(item:item,request:file,bay:index,width:side,selected:selected,compact:compact)
                }.help(item == .personal && file==nil ? "选择本机照片…":item.title+" · "+item.credit)
                    .accessibilityLabel(item.title).accessibilityAddTraits(selected ? .isSelected:[])
                    .musicTarget("scene."+item.rawValue)
                    .contextMenu {
                        if item == .personal {
                            Button(file==nil ? "选本机照片…":"换一张照片…"){m.pickPhoto()}
                                .disabled(m.savingPhoto)
                            if file != nil {
                                Button("移除应用内的照片副本",role:.destructive){
                                    Task { @MainActor in await m.removePhoto() }
                                }.disabled(m.savingPhoto)
                            }
                        } else {
                            Button("设为听歌背景"){m.selectLandscape(item)}
                        }
                    }
            }
        }
    }
    var body:some View {
        GeometryReader { area in
            let width=min(1230,max(1,area.size.width-pad*2))
            VStack(spacing:0) {
                header
                Spacer(minLength:5)
                VStack(spacing:compact ? 12:17) {
                    caption
                    film(width)
                }.frame(width:width).padding(.bottom,compact ? 13:19)
            }.frame(width:area.size.width,height:area.size.height)
        }.musicTarget("scene.picker")
    }
}
