import SwiftUI
import AppKit

// Geometry for the static photo beneath each lens. Never capture the live desktop.
struct RoomLight:Equatable {
    let size:CGSize
    let low:Bool
    static let space="AfterSchool.room.light"
}
private struct RoomLightKey:EnvironmentKey { static let defaultValue:RoomLight?=nil }
extension EnvironmentValues {
    var roomLight:RoomLight? {
        get {self[RoomLightKey.self]}
        set {self[RoomLightKey.self]=newValue}
    }
}
enum GlassDepth:Int,CaseIterable {
    case dock, sheet, deck, record, pearl, field, tools
    var lightFace:Bool {self == .sheet || self == .pearl || self == .field}

}

// Only the curved rim samples this small static texture. Its transparent
// interior lets the compositor show the actual scene at display resolution.
private typealias Texel=SIMD4<UInt8>
private struct RoomField {
    static let w=384,h=240
    let sharp:[Texel]
    init?(_ source:CGImage,aspectFill:Bool=false) {
        let w=Self.w,h=Self.h
        var src=[Texel](repeating:.zero,count:w*h)
        let ok=src.withUnsafeMutableBytes { bytes -> Bool in
            guard let c=CGContext(data:bytes.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,
                                  space:pixelSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue)
            else {return false}
            c.interpolationQuality = .high
            var bounds=CGRect(x:0,y:0,width:w,height:h)
            if aspectFill {
                let scale=max(CGFloat(w)/CGFloat(source.width),CGFloat(h)/CGFloat(source.height))
                let sw=CGFloat(source.width)*scale,sh=CGFloat(source.height)*scale
                bounds=CGRect(x:bounds.midX-sw/2,y:bounds.midY-sh/2,width:sw,height:sh)
            }
            c.draw(source,in:bounds)
            return true
        }
        guard ok else {return nil}
        sharp=src
    }
    // Bilinear lookup. Coordinates here are measured top down, in room points.
    @inline(__always) private func sample(_ map:[Texel],_ x:Float,_ y:Float)->SIMD4<Float> {
        let u=max(0,min(Float(Self.w-1)-0.001,x)),v=max(0,min(Float(Self.h-1)-0.001,y))
        let i=Int(v)*Self.w+Int(u),a=u-Float(Int(u)),b=v-Float(Int(v))
        let lo=SIMD4<Float>(map[i])*(1-a)+SIMD4<Float>(map[i+1])*a
        let hi=SIMD4<Float>(map[i+Self.w])*(1-a)+SIMD4<Float>(map[i+Self.w+1])*a
        return lo*(1-b)+hi*b
    }
    func render(_ light:RoomLight,_ box:CGRect,radius:CGFloat,depth:GlassDepth)->CGImage? {
        let sheet=depth == .sheet,disc=depth == .record,deck=depth == .deck
        let density:CGFloat
        if sheet {density=light.low ? 0.24:0.45}
        else if disc {density=light.low ? 0.41:0.70}
        else if deck {density=light.low ? 0.62:1.06}
        else {density=light.low ? 0.76:1.32}
        let nx=min(1536,max(2,Int((box.width*density).rounded())))
        let ny=min(512,max(2,Int((box.height*density).rounded())))
        let hx=Float(box.width)*0.5,hy=Float(box.height)*0.5
        let r=min(Float(radius),hx,hy)
        // Limit the curved shoulder to a narrow band, including on a small key.
        let bevel=min(r,min(hx,hy)*0.24,disc ? 8:((sheet || deck) ? 6:4.5))
        let sx=Float(Self.w)/Float(light.size.width),sy=Float(Self.h)/Float(light.size.height)
        let cx=Float(box.midX)*sx-0.5,cy=Float(box.midY)*sy-0.5
        let dx=2*hx/Float(nx),dy=2*hy/Float(ny)
        let thickness:Float=disc ? 16:(deck ? 15:10)
        var bytes=Data(count:4*nx*ny)
        bytes.withUnsafeMutableBytes { storage in
            let dest=storage.bindMemory(to:Texel.self)
            for j in 0..<ny {
                if j & 15 == 0 && Task.isCancelled {return}
                let y=(Float(j)+0.5)*dy-hy
                let qy=abs(y)-hy+r
                // Intersect this scanline with the inset rounded rectangle.
                // Bytes inside it stay zero, so wide sheets cost roughly their
                // perimeter in optical samples regardless of the area.
                let innerRadius=max(0,r-bevel)
                var skipFrom=nx,skipTo=nx
                if abs(y)<hy-bevel {
                    let insetY=max(0,qy)
                    let innerHalfWidth=hx-r+sqrt(max(0,innerRadius*innerRadius-insetY*insetY))
                    skipFrom=max(0,Int(ceil((hx-innerHalfWidth)/dx-0.5)))
                    skipTo=min(nx,Int(ceil((hx+innerHalfWidth)/dx-0.5)))
                }
                var i=0
                while i<nx {
                    if i>=skipFrom && i<skipTo {i=skipTo;continue}
                    let column=i
                    i+=1
                    let x=(Float(column)+0.5)*dx-hx
                    let qx=abs(x)-hx+r
                    var ax=max(0,qx),ay=max(0,qy)
                    let len=sqrt(ax*ax+ay*ay)
                    let inside=r-len-min(0,max(qx,qy))
                    guard inside>=0,inside<bevel else {continue}
                    if len>0 {
                        ax/=len;ay/=len
                    } else if qx>qy {
                        ax=1
                    } else {
                        ay=1
                    }
                    ax *= x>=0 ? 1:-1;ay *= y>=0 ? 1:-1
                    let t=1-inside/bevel
                    let slope=t*t*(3-2*t)
                    let bend=thickness*slope
                    let u=cx+(x-ax*bend)*sx, v=cy+(y-ay*bend)*sy
                    var color=sample(sharp,u,v)
                    if !light.low && t>0.36 {
                        let spread:Float=0.42*slope
                        color.x=sample(sharp,u+ax*spread,v+ay*spread).x
                        color.z=sample(sharp,u-ax*spread,v-ay*spread).z
                    }
                    let key=max(0,-0.55*ax-0.84*ay)
                    let fill=max(0,0.65*ax+0.72*ay)
                    let highlight=slope*slope*(key*39+fill*22)
                    color+=SIMD4<Float>(repeating:highlight)
                    let opacity=slope*0.83
                    let alpha=UInt8((255*opacity).rounded())
                    func channel(_ value:Float)->UInt8 {
                        UInt8((min(255,max(0,value))*Float(alpha)/255).rounded())
                    }
                    dest[j*nx+column]=Texel(channel(color.x),channel(color.y),channel(color.z),alpha)
                }
            }
        }
        guard !Task.isCancelled else {return nil}
        guard let provider=CGDataProvider(data:bytes as CFData) else {return nil}
        let info=CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue)
        return CGImage(width:nx,height:ny,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:4*nx,
                       space:pixelSpace,bitmapInfo:info,provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
    }
}

// The player, toolbar and sidebar share a thumbnail from the decoded photograph.
final class SceneryGlass {
    let key:String
    fileprivate let field:RoomField
    let topShade: Double
    let bottomShade: Double
    let sidebarShade:[Double]

    init?(key:String,image:CGImage) {
        guard let f=RoomField(image,aspectFill:true) else {return nil}
        self.key=key;field=f

        // Sample once at decode time. Use a bright percentile so isolated
        // glints on the water don't darken the entire scene.
        func shade(start: Int) -> Double {
            var samples = [Int]()
            for y in stride(from: start, to: start + RoomField.h / 8, by: 5) {
                for x in stride(from: 4, to: RoomField.w, by: 8) {
                    let p = f.sharp[y * RoomField.w + x]
                    let brightness = 54 * Int(p.x) + 183 * Int(p.y) + 19 * Int(p.z)
                    samples.append(brightness / 256)
                }
            }
            samples.sort()
            let bright = Double(samples[samples.count * 9 / 10])
            return min(0.56, max(0.12, (bright - 112) / max(1, bright - 19)))
        }
        topShade = shade(start: 0)
        bottomShade = shade(start: RoomField.h - RoomField.h / 8)
        // Size-independent samples of the left fifth. A bright horizon gets
        // a stronger tint than deep water. Only the five stops survive.
        var levels=[Double]()
        for band in 0...4 {
            var brightness=[Int]()
            let center=band*RoomField.h/4
            for y in stride(from:max(0,center-37),to:min(RoomField.h,center+38),by:5) {
                for x in stride(from:3,to:RoomField.w/4,by:6) {
                    let p=f.sharp[y*RoomField.w+x]
                    brightness.append((54*Int(p.x)+183*Int(p.y)+19*Int(p.z))/256)
                }
            }
            brightness.sort()
            let light=Double(brightness[brightness.count*94/100])
            levels.append(min(0.69,max(0.42,(light-88)/max(1,light-24))))
        }
        sidebarShade=levels
    }
}
private struct SceneryGlassKey:EnvironmentKey {static let defaultValue:SceneryGlass?=nil}
extension EnvironmentValues {
    var sceneryGlass:SceneryGlass? {
        get {self[SceneryGlassKey.self]}
        set {self[SceneryGlassKey.self]=newValue}
    }
}
// The rendering actor owns a small bounded cache. No Metal device, screen
// readback, live blur, moving artwork or audio sample participates in a key.
private struct LensRequest:Equatable {
    let light:RoomLight
    let box:CGRect
    let radius:CGFloat
    let depth:GlassDepth
    let source:String
    var tag:NSString {
        let geom=[light.size.width,light.size.height,box.minX,box.minY,box.width,box.height,radius]
        let shape=geom.map{String(Int($0.rounded()))}.joined(separator:",")
        return "\(shape)/\(depth.rawValue)/\(light.low)/\(source)" as NSString
    }
}
actor LensStore {
    static let shared=LensStore()
    private let cache=NSCache<NSString,CGImage>()
    #if TEST_ROOM
    private(set) var builds=0
    private(set) var hits=0
    private(set) var depths=Set<GlassDepth>()
    private var validPixels=Set<GlassDepth>()
    private var invalidPixels=Set<GlassDepth>()
    var clearCentersWithRefractedEdges:Set<GlassDepth> {validPixels.subtracting(invalidPixels)}

    // Inspect the RGBA bytes used by the actual visible lens. Keep any
    // failure for the entire run even if a later layout of the same style passes.
    private func checkPixels(_ image:CGImage,depth:GlassDepth) {
        guard let data=image.dataProvider?.data,let pixels=CFDataGetBytePtr(data),
              image.bitsPerPixel==32 else {invalidPixels.insert(depth);return}
        let w=image.width,h=image.height
        func alpha(_ x:Int,_ y:Int)->UInt8 {pixels[y*image.bytesPerRow+x*4+3]}
        for y in (3*h/8)...(5*h/8) {
            for x in (3*w/8)...(5*w/8) where alpha(x,y) != 0 {
                invalidPixels.insert(depth)
                return
            }
        }
        let mid=w/2
        let upperEdge=(0..<max(1,h/3)).contains {alpha(mid,$0)>0}
        let lowerEdge=(h-h/3..<h).contains {alpha(mid,$0)>0}
        if upperEdge && lowerEdge {validPixels.insert(depth)}
        else {invalidPixels.insert(depth)}
    }
    #endif
    private init(){cache.countLimit=48;cache.totalCostLimit=7*1024*1024}
    fileprivate func plate(_ request:LensRequest,photo:SceneryGlass?)->CGImage? {
        guard !Task.isCancelled else {return nil}
        let key=request.tag
        if let hit=cache.object(forKey:key) {
            #if TEST_ROOM
            hits+=1
            #endif
            return hit
        }
        guard let backdrop=photo?.field,
              let plate=backdrop.render(request.light,request.box,radius:request.radius,depth:request.depth),
              !Task.isCancelled else {return nil}
        cache.setObject(plate,forKey:key,cost:plate.bytesPerRow*plate.height)
        #if TEST_ROOM
        builds+=1;depths.insert(request.depth)
        checkPixels(plate,depth:request.depth)
        #endif
        return plate
    }
}

// Two separate highlights follow the top-left window and the warm lamp on
// the opposite edge. Keep them sharp at both 1x and Retina resolutions.
struct GlassRim:View {
    let radius:CGFloat
    var amount:Double=1
    @Environment(\.albumReflection) private var reflection
    @Environment(\.colorSchemeContrast) private var contrast
    var body:some View {
        let shape=RoundedRectangle(cornerRadius:radius,style:.continuous)
        let pearl=LinearGradient(stops:[
            .init(color:.white.opacity(0.93),location:0),
            .init(color:Color(0xffefde).opacity(0.54),location:0.12),
            .init(color:Color(0xd4dafa).opacity(0.20),location:0.32),
            .init(color:Color(0xabc7ff).opacity(0.35),location:0.50),
            .init(color:.white.opacity(0.11),location:0.67),
            .init(color:Color(0xffccac).opacity(0.42),location:0.87),
            .init(color:.white.opacity(0.75),location:1)
        ],startPoint:.topLeading,endPoint:.bottomTrailing)
        ZStack {
            if let tone=reflection {
                shape.strokeBorder(LinearGradient(colors:[Color(tone.first).opacity(0.82),.clear,
                                                            Color(tone.second).opacity(0.84)],
                                                  startPoint:.topTrailing,endPoint:.bottomLeading),lineWidth:1.8)
            }
            shape.strokeBorder(pearl,lineWidth:contrast == .increased ? 1.6:0.95)
            shape.inset(by:1).strokeBorder(LinearGradient(colors:[
                Color(0xc8e0ff).opacity(0.19),.white.opacity(0.01),.black.opacity(0.16),Color(0xffc68e).opacity(0.14)
            ],startPoint:.top,endPoint:.bottom),lineWidth:1)
        }.opacity(contrast == .increased ? 1:amount)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct RefractedGlass:View {
    let radius:CGFloat
    var depth:GlassDepth = .dock
    @Environment(\.roomLight) private var light
    @Environment(\.sceneryGlass) private var photo
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var plate:CGImage?
    private func request(_ frame:CGRect)->LensRequest? {
        guard !solid,contrast != .increased,let light=light,light.size.width>1,light.size.height>1,
              frame.minX.isFinite,frame.minY.isFinite,frame.width>1,frame.height>1,
              frame.width<10000,frame.height<10000,photo != nil else {return nil}
        let rect=CGRect(x:frame.minX.rounded(),y:frame.minY.rounded(),
                        width:frame.width.rounded(),height:frame.height.rounded())
        return LensRequest(light:light,box:rect,radius:radius,depth:depth,source:photo?.key ?? "room")
    }
    private var backing:Color {
        if depth.lightFace {return .paper}
        return Color(0x142e3e)
    }
    var body:some View {
        GeometryReader { g in
            let job=request(g.frame(in:.named(RoomLight.space)))
            ZStack {
                if solid || contrast == .increased {
                    backing
                } else if job != nil,let map=plate {
                    Image(decorative:map,scale:1).resizable().interpolation(.medium)
                } else {
                    Color.clear
                }
            }.frame(width:g.size.width,height:g.size.height)
             .clipShape(RoundedRectangle(cornerRadius:radius,style:.continuous))
             .task(id:job,priority:.utility) { @MainActor in
                guard let job=job else {plate=nil;return}
                // Coalesce resizing and view transitions while stretching the
                // last small texture, never recalculate a lens per video frame.
                if plate != nil {
                    do {try await Task.sleep(nanoseconds:60_000_000)} catch {return}
                }
                guard !Task.isCancelled else {return}
                let next=await LensStore.shared.plate(job,photo:photo)
                guard !Task.isCancelled else {return}
                plate=next
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension View {
    func lens(_ radius:CGFloat=20,_ depth:GlassDepth = .dock)->some View {
        let coated=self.background(RefractedGlass(radius:radius,depth:depth)
            .shadow(color:Color(0x0b071d).opacity(0.42),radius:depth == .dock ? 6:12,y:depth == .dock ? 3:6))
            .overlay(GlassRim(radius:radius,amount:depth == .deck ? 0.85:1))
        return Group {
            if depth == .dock || depth == .deck {coated.modifier(LensResponse(radius:radius))}
            else {coated}
        }
    }
    func insetGlass(_ radius:CGFloat=13,selected:Bool=false)->some View {
        self.modifier(FieldSurface(radius:radius,selected:selected))
    }
}

// A pointer adjusts two short highlights, never the SwiftUI layout or the
// refraction map. There is no display link, blur filter, or idle animation.
struct LensResponse:ViewModifier {
    let radius:CGFloat
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.roomLight) private var room
    func body(content:Content)->some View {
        content.overlay {
            if !still && !solid && room?.low==false {
                EdgeLight(radius:radius).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

private struct EdgeLight:NSViewRepresentable {
    let radius:CGFloat
    func makeNSView(context:Context)->PointerGlint {PointerGlint(frame:.zero)}
    func updateNSView(_ view:PointerGlint,context:Context) {view.rounding=radius}
}

final class PointerGlint:NSView {
    private let windowLight=CALayer(),line=CALayer(),echo=CALayer()
    private var tracking:NSTrackingArea?
    private var elapsed:TimeInterval=0
    private var previous:CGPoint?
    var rounding:CGFloat=0 {didSet{if oldValue != rounding {needsLayout=true}}}
    override var isFlipped:Bool {true}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    private static let glint:CGImage=bitmap(192,64){ pen in
        let c=pen.c
        c.scaleBy(x:3,y:1)
        let colors=[rgb(0xffffff,0.93),rgb(0xe8ffff,0.39),rgb(0xb9ffff,0)] as CFArray
        if let g=CGGradient(colorsSpace:pixelSpace,colors:colors,locations:[0,0.42,1]) {
            let centre=CGPoint(x:32,y:32)
            c.drawRadialGradient(g,startCenter:centre,startRadius:0,endCenter:centre,endRadius:32,options:[])
        }
    }
    override init(frame:NSRect) {
        super.init(frame:frame)
        setAccessibilityElement(false);wantsLayer=true
        windowLight.opacity=0
        windowLight.cornerCurve = .continuous
        windowLight.masksToBounds=true
        layer?.addSublayer(windowLight)
        for node in [line,echo] {
            node.contents=Self.glint
            windowLight.addSublayer(node)
        }
    }
    required init?(coder:NSCoder){fatalError()}
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old=tracking {removeTrackingArea(old)}
        let area=NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeInKeyWindow,.mouseEnteredAndExited,.mouseMoved],
                                owner:self,userInfo:nil)
        tracking=area;addTrackingArea(area)
    }
    override func layout() {
        super.layout()
        CATransaction.begin();CATransaction.setDisableActions(true)
        windowLight.frame=bounds
        windowLight.cornerRadius=min(rounding,bounds.height*0.5)
        let length=min(200,max(58,bounds.width*0.68))
        line.bounds=CGRect(x:0,y:0,width:length*0.86,height:4)
        echo.bounds=CGRect(x:0,y:0,width:length*0.64,height:3.5)
        CATransaction.commit()
    }
    override func mouseEntered(with event:NSEvent) {follow(event)}
    override func mouseMoved(with event:NSEvent) {follow(event)}
    override func mouseExited(with event:NSEvent) {
        previous=nil
        CATransaction.begin();CATransaction.setAnimationDuration(0.14)
        windowLight.opacity=0
        CATransaction.commit()
    }
    private func follow(_ event:NSEvent) {
        let p=convert(event.locationInWindow,from:nil)
        guard bounds.contains(p),bounds.height>0 else {return}
        if let q=previous,event.timestamp-elapsed<0.032 || abs(p.x-q.x)+abs(p.y-q.y)<2 {return}
        elapsed=event.timestamp;previous=p
        let t=Float(p.y/bounds.height)
        CATransaction.begin();CATransaction.setDisableActions(true)
        line.position=CGPoint(x:p.x,y:0.86);line.opacity=0.98-t*0.62
        echo.position=CGPoint(x:bounds.midX+(p.x-bounds.midX)*0.85,y:bounds.height-0.9)
        echo.opacity=0.34+t*0.58
        windowLight.opacity=1
        CATransaction.commit()
    }
    #if TEST_ROOM
    var highlighted:Bool {windowLight.opacity>0}
    #endif
}
