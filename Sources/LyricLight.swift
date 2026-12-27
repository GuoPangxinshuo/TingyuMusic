import SwiftUI
import AppKit
import CoreText
import QuartzCore

// A word boundary refers to the shaped glyphs, not to the number of
// characters. This matters for mixed Chinese, spaces and Latin ligatures.
struct LyricPath {
    struct Point:Equatable {
        var t:Double
        var x:CGFloat
    }
    var points:[Point]
    var duration:Double {points.last?.t ?? 0}

    init(duration:Double,width:CGFloat,beats:[LyricBeat],position:(Int)->CGFloat) {
        let length=max(duration,0.05)
        var nodes=[Point(t:0,x:0)]
        for beat in beats where beat.time>0 && beat.time<length {
            let x=max(0,min(width,position(beat.index)))
            if let last=nodes.last,beat.time>last.t,x>=last.x {nodes.append(Point(t:beat.time,x:x))}
        }
        nodes.append(Point(t:length,x:width))
        points=nodes
    }

    // Split the virtual line at each wrap. A long line must finish lighting
    // its first row before it starts the next, even without word timestamps.
    func segment(start:CGFloat,width:CGFloat,feather:CGFloat)->Self {
        var sliced=self
        var keys=[Point]()
        for i in points.indices {
            let p=points[i]
            if i>0 {
                let a=points[i-1]
                for edge in [start,start+width] where a.x<edge && p.x>edge {
                    let t=a.t+(p.t-a.t)*Double((edge-a.x)/(p.x-a.x))
                    keys.append(Point(t:t,x:edge))
                }
            }
            keys.append(p)
        }
        sliced.points=keys.map {p in
            let fraction=max(0,min(1,(p.x-start)/max(1,width)))
            return Point(t:p.t,x:fraction*(width+2*feather)-feather)
        }
        return sliced
    }
    func x(at time:Double)->CGFloat {
        guard let a=points.first,time>a.t else {return points.first?.x ?? 0}
        for i in 1..<points.count where time<=points[i].t {
            let left=points[i-1],right=points[i]
            return left.x+(right.x-left.x)*CGFloat((time-left.t)/max(0.000001,right.t-left.t))
        }
        return points.last?.x ?? 0
    }
}

private struct LightLayout {
    struct Row {
        let line:CTLine,range:CFRange
        let origin:CGFloat,width:CGFloat
    }
    let width:CGFloat
    let height:CGFloat
    let lineHeight:CGFloat
    let descent:CGFloat
    let rows:[Row]
    var length:CGFloat {rows.last.map{$0.origin+$0.width} ?? 1}
    init(_ text:String,size:CGFloat,width:CGFloat,active:Bool,caption:Bool) {
        self.width=width
        let weight:NSFont.Weight=active ? .semibold:.medium
        var font=NSFont.systemFont(ofSize:size,weight:weight)
        if caption {
            // Keep a long phrase on its own line so the translation does not
            // jump when the next cue begins. Measure with the actual font.
            let natural=(text as NSString).size(withAttributes:[.font:font]).width
            let scale=min(1,max(0.46,(width-5)/max(1,natural)))
            font=NSFont.systemFont(ofSize:max(12,size*scale),weight:weight)
        }
        let attrs:[NSAttributedString.Key:Any]=[.font:font,NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String):true]
        let string=NSAttributedString(string:text,attributes:attrs)
        let setter=CTTypesetterCreateWithAttributedString(string)
        var result=[Row](),i=0,x:CGFloat=0
        var asc=font.ascender,desc=abs(font.descender)
        while i<string.length {
            var count=caption ? string.length:CTTypesetterSuggestLineBreak(setter,i,Double(max(1,width-3)))
            if count==0 {count=(text as NSString).rangeOfComposedCharacterSequence(at:i).length}
            let range=CFRange(location:i,length:count)
            var line=CTTypesetterCreateLine(setter,range)
            if caption && CTLineGetTypographicBounds(line,nil,nil,nil)>Double(width-3) {
                let token=CTLineCreateWithAttributedString(NSAttributedString(string:"…",attributes:attrs))
                line=CTLineCreateTruncatedLine(line,Double(max(1,width-3)),.end,token) ?? token
            }
            var a:CGFloat=0,d:CGFloat=0
            let measure=CTLineGetTypographicBounds(line,&a,&d,nil)-CTLineGetTrailingWhitespaceWidth(line)
            let w=max(1,CGFloat(measure))
            asc=max(asc,a);desc=max(desc,d)
            result.append(Row(line:line,range:range,origin:x,width:w))
            i+=count;x+=w
        }
        lineHeight=ceil(asc+desc)+3;descent=ceil(desc)+1
        height=lineHeight*CGFloat(max(1,result.count))
        rows=result
    }
    func position(_ index:Int)->CGFloat {
        for row in rows where index<row.range.location+row.range.length {
            let delta=CTLineGetOffsetForStringIndex(row.line,max(index,row.range.location),nil)
            return row.origin+min(row.width,max(0,delta))
        }
        return length
    }
    func mask(_ row:Row,scale:CGFloat,outline:Bool=false)->CGImage? {
        let w=max(1,Int(ceil((row.width+3)*scale))),h=Int(ceil(lineHeight*scale))
        guard let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return nil}
        c.scaleBy(x:scale,y:scale)
        if outline {
            c.setShadow(offset:CGSize(width:0,height:-0.5),blur:1.8*scale,
                        color:CGColor(gray:0,alpha:1))
            c.setStrokeColor(CGColor(gray:0,alpha:0.65))
            c.setLineWidth(1.6)
            c.setLineJoin(.round)
            c.setTextDrawingMode(.fillStroke)
        }
        c.setFillColor(CGColor(gray:outline ? 0:1,alpha:1))
        c.textPosition=CGPoint(x:1,y:descent)
        CTLineDraw(row.line,c)
        return c.makeImage()
    }
}

struct LyricLight:NSViewRepresentable {
    let row:LyricCue
    let text:String
    let size:CGFloat
    let active:Bool
    let lit:Bool
    let seconds:Double
    let length:Double
    let rate:Double
    let low:Bool
    var centered=false
    var caption=false
    func makeNSView(context:Context)->LyricLightView {LyricLightView(frame:.zero)}
    func updateNSView(_ view:LyricLightView,context:Context) {view.update(self)}
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:LyricLightView,context:Context)->CGSize? {
        let width=proposal.width.flatMap{$0.isFinite ? max(1,min($0,2000)):nil} ?? 340
        return nsView.measure(self,width:width)
    }
    static func dismantleNSView(_ view:LyricLightView,coordinator:()) {view.stop()}
}

// Core Animation moves just the warm edge of the active glyph mask. Neither
// SwiftUI's list nor the text layout runs at display refresh frequency.
final class LyricLightView:NSView {
    override var isFlipped:Bool {true}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    private var spec:LyricLight?
    private var metrics:LightLayout?
    private var cacheText="",cacheSize:CGFloat=0,cacheActive=false,cacheCaption=false
    private var strips=[(CAGradientLayer,LyricPath)]()
    private var drawnWidth:CGFloat=0
    private var anchor:CFTimeInterval=0,elapsed=0.0,speed=0.0,sampledAt=0.0
    private var dirty=true
    override init(frame:NSRect) {
        super.init(frame:frame);wantsLayer=true
        setAccessibilityElement(false)
    }
    required init?(coder:NSCoder){fatalError()}
    private func shape(_ line:LyricLight,width:CGFloat)->LightLayout {
        if let metrics=metrics,metrics.width==width,cacheText==line.text,cacheSize==line.size,cacheActive==line.active,cacheCaption==line.caption {return metrics}
        let result=LightLayout(line.text,size:line.size,width:width,active:line.active,caption:line.caption)
        metrics=result;cacheText=line.text;cacheSize=line.size;cacheActive=line.active;cacheCaption=line.caption
        return result
    }
    func measure(_ row:LyricLight,width:CGFloat)->CGSize {
        CGSize(width:width,height:shape(row,width:width).height)
    }
    func update(_ row:LyricLight) {
        let redraw=spec?.text != row.text || spec?.size != row.size || spec?.active != row.active ||
            spec?.centered != row.centered || spec?.caption != row.caption || spec?.lit != row.lit || spec?.row.beats != row.row.beats || spec?.length != row.length || spec?.low != row.low
        spec=row;sampledAt=CACurrentMediaTime()
        if redraw {
            dirty=true;needsLayout=true
            invalidateIntrinsicContentSize()
        }
        if bounds.width>1 {render()}
    }
    override func layout() {super.layout();render()}
    override func viewDidChangeBackingProperties() {super.viewDidChangeBackingProperties();dirty=true;needsLayout=true}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window==nil {stop()} else {dirty=true;needsLayout=true}
    }
    func stop() {
        for (layer,_) in strips {layer.removeAllAnimations()}
        strips.removeAll()
        layer?.sublayers=nil;dirty=true
    }
    private func render() {
        guard let row=spec,let root=layer,bounds.width>1,bounds.width<4000 else {return}
        let rebuild=dirty || drawnWidth != bounds.width
        let now=CACurrentMediaTime()
        // A scroll or a live window resize can trigger layout between
        // player samples. Extrapolate that sample rather than jumping back.
        let sample=row.seconds+(now-sampledAt)*row.rate
        let drift=abs(sample-elapsed-(now-anchor)*speed)
        guard rebuild || (row.active && row.lit && (speed != row.rate || drift>(speed==0 ? 0.001:0.08))) else {return}
        CATransaction.begin();CATransaction.setDisableActions(true)
        defer {CATransaction.commit()}
        if rebuild {
            root.sublayers=nil;strips.removeAll(keepingCapacity:true)
            dirty=false;drawnWidth=bounds.width
            let layout=shape(row,width:bounds.width)
            let path=LyricPath(duration:row.length,width:layout.length,beats:row.row.beats,position:layout.position)
            let scale=window?.backingScaleFactor ?? 2
            for (i,run) in layout.rows.enumerated() {
                guard let bitmap=layout.mask(run,scale:scale) else {continue}
                let dx:CGFloat=row.centered ? ((bounds.width*scale-CGFloat(bitmap.width))*0.5).rounded()/scale:0
                let rect=CGRect(x:dx,y:CGFloat(i)*layout.lineHeight,width:CGFloat(bitmap.width)/scale,height:CGFloat(bitmap.height)/scale)
                func ink(_ color:CGColor)->CALayer {
                    let surface=CALayer()
                    surface.frame=rect;surface.backgroundColor=color
                    let mask=CALayer()
                    mask.frame=surface.bounds;mask.contents=bitmap;mask.contentsScale=scale
                    surface.mask=mask;root.addSublayer(surface)
                    return surface
                }
                if row.caption,let outline=layout.mask(run,scale:scale,outline:true) {
                    // One baked shadow per line remains legible on light
                    // documents, without blurring the desktop every frame.
                    let backing=CALayer()
                    backing.frame=rect
                    backing.contents=outline
                    backing.contentsScale=scale
                    root.addSublayer(backing)
                }
                let accent=row.caption
                    ? NSColor(srgbRed:0.72,green:1,blue:0.94,alpha:1).cgColor
                    : NSColor(srgbRed:1,green:0.838,blue:0.595,alpha:1).cgColor
                let dim=row.caption
                    ? CGColor(gray:1,alpha:0.62)
                    : NSColor(srgbRed:1,green:0.942,blue:0.865,alpha:row.active ? 0.50:0.74).cgColor
                _=ink(row.active && !row.lit ? accent:dim)
                guard row.active && row.lit else {continue}
                let color=ink(CGColor(gray:0,alpha:0))
                if !row.low && !row.caption {
                    color.shadowColor=NSColor(srgbRed:1,green:0.58,blue:0.21,alpha:1).cgColor
                    color.shadowOffset = .zero;color.shadowRadius=4;color.shadowOpacity=0.45
                }
                let feather=min(17,max(7,run.width*0.085))
                let band=CAGradientLayer()
                let span=(rect.width+feather*2+3)*2
                band.bounds=CGRect(x:0,y:0,width:span,height:rect.height)
                band.position=CGPoint(x:0,y:rect.midY-rect.minY)
                band.startPoint=CGPoint(x:0,y:0.5);band.endPoint=CGPoint(x:1,y:0.5)
                let bright=row.caption ? CGColor(gray:1,alpha:1):NSColor(srgbRed:1,green:0.977,blue:0.85,alpha:1).cgColor
                let fade=accent.copy(alpha:0) ?? NSColor.clear.cgColor
                band.colors=[accent,accent,bright,fade,fade]
                let s=Double(feather/span)
                band.locations=[0,NSNumber(value:0.5-s),NSNumber(value:0.5-s*0.18),NSNumber(value:0.5+s*0.74),1]
                color.addSublayer(band)
                strips.append((band,path.segment(start:run.origin,width:run.width,feather:feather)))
            }
        }
        anchor=now;elapsed=sample;speed=row.rate
        for (band,path) in strips {
            band.removeAnimation(forKey:"sweep")
            let moving=speed>0 && elapsed<path.duration && window != nil
            band.position.x=path.x(at:moving ? path.duration:elapsed)
            guard moving else {continue}
            let motion=CAKeyframeAnimation(keyPath:"position.x")
            motion.keyTimes=path.points.map{NSNumber(value:$0.t/path.duration)}
            motion.values=path.points.map{NSNumber(value:Double($0.x))}
            motion.calculationMode = .linear
            motion.preferredFrameRateRange=row.low
                ? CAFrameRateRange(minimum:10,maximum:20,preferred:15)
                : CAFrameRateRange(minimum:20,maximum:60,preferred:30)
            motion.duration=path.duration/speed
            motion.beginTime=band.convertTime(now,from:nil)-elapsed/speed
            motion.fillMode = .both
            band.add(motion,forKey:"sweep")
        }
    }
    #if TEST_ROOM
    var rowNumber:Int? {spec?.active==true ? spec?.row.id:nil}
    var moving:Bool {strips.first?.0.animation(forKey:"sweep") != nil}
    var positionX:CGFloat? {strips.first.map{($0.0.presentation() ?? $0.0).position.x}}
    var stripCount:Int {strips.count}
    #endif
}
