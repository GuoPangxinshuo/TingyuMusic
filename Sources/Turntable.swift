import AppKit
import SwiftUI
import QuartzCore

// An optical record tucked under the square sleeve. The untinted rim
// picks up the actual scene. Hairline grooves are rasterized only once.
struct GlassRecord:View {
    var position:Double=0
    var duration:Double=0
    var rate:Double=0
    @Environment(\.roomLight) private var room
    @Environment(\.accessibilityReduceMotion) private var still
    private static let etching=bitmap(800,800){pen in
        let c=pen.c
        c.setShouldAntialias(true)
        c.translateBy(x:400,y:400)
        func band(_ r:CGFloat)->CGRect {CGRect(x:-r,y:-r,width:2*r,height:2*r)}
        func ring(_ r:CGFloat,_ weight:CGFloat,_ color:Int,_ amount:Double) {
            c.setLineWidth(weight);c.setStrokeColor(rgb(color,amount));c.strokeEllipse(in:band(r))
        }
        c.addEllipse(in:band(399));c.clip()
        ring(396,6,0x122536,0.20)
        ring(394,1.8,0xffffff,0.66)
        ring(389,1,0xe9f4ff,0.55)
        ring(358,1.8,0xf8ffff,0.34)
        ring(355,3,0x101827,0.15)
        for start:CGFloat in [140,176,212,248,284,320] {
            ring(start,2,0x091927,0.25)
            ring(start+1.6,1.4,0xffffff,0.21)
            for i in 1...5 {
                let r=start+CGFloat(i)*5.6
                ring(r,1.7,0x0c1723,0.13)
                ring(r+1.9,1,0xf2faff,0.135)
            }
        }
        ring(133,4,0x081322,0.28)
        ring(129,2,0xffffff,0.63)
        ring(118,1.5,0xffffff,0.45)
        ring(106,1.6,0xffffff,0.32)
        ring(100,1.2,0xffffff,0.28)
        ring(91,1.6,0xffffff,0.17)
    }
    private static let reflection=AngularGradient(stops:[
        .init(color:.clear,location:0),
        .init(color:.white.opacity(0.03),location:0.047),
        .init(color:.white.opacity(0.14),location:0.093),
        .init(color:.white.opacity(0.055),location:0.106),
        .init(color:.clear,location:0.164),
        .init(color:.clear,location:0.65),
        .init(color:.white.opacity(0.07),location:0.837),
        .init(color:.white.opacity(0.19),location:0.864),
        .init(color:.white.opacity(0.07),location:0.889),
        .init(color:.clear,location:0.945),
        .init(color:.clear,location:1)
    ],center:.center)
    var body:some View {
        GeometryReader { area in
            let side=min(area.size.width,area.size.height)
            ZStack {
                RefractedGlass(radius:side*0.5,depth:.record).clipShape(Circle())
                Image(decorative:Self.etching,scale:1).resizable().interpolation(.high)
                Circle().fill(Self.reflection)
                Circle().strokeBorder(LinearGradient(colors:[.white.opacity(0.92),.white.opacity(0.19),
                           .white.opacity(0.88)],startPoint:.top,endPoint:.bottom),lineWidth:1.1)
                if duration>0 && side>100 {
                    RecordNeedle(position:position,duration:duration,
                                 rate:still || room?.low==true ? 0:rate)
                }
            }.frame(width:side,height:side)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct RecordNeedle:NSViewRepresentable {
    let position:Double,duration:Double,rate:Double
    final class Dial:NSView {
        let base=CAShapeLayer(),fill=CAShapeLayer(),rotor=CALayer(),dot=CALayer()
        let motion=ProgressMotion()
        private let a:CGFloat = -CGFloat.pi*0.405
        private let b:CGFloat = CGFloat.pi*0.405
        var duration=0.0,rate=0.0,position=0.0
        override var isFlipped:Bool {true}
        override func hitTest(_ point:NSPoint)->NSView? {nil}
        override init(frame:NSRect) {
            super.init(frame:frame)
            wantsLayer=true;setAccessibilityElement(false)
            for line in [base,fill] {
                line.fillColor=nil;line.lineCap = .round
                line.lineWidth=1.55
                layer?.addSublayer(line)
            }
            base.strokeColor=rgb(0xf3fcff,0.27)
            fill.strokeColor=rgb(0xf0ffff,0.98)
            layer?.addSublayer(rotor);rotor.addSublayer(dot)
            dot.backgroundColor=rgb(0xf9ffff)
            dot.borderWidth=0.75;dot.borderColor=rgb(0xffffff,0.96)
            dot.shadowColor=rgb(0x05131c);dot.shadowRadius=2;dot.shadowOpacity=0.54
            dot.shadowOffset=CGSize(width:0,height:1)
        }
        required init?(coder:NSCoder){fatalError()}
        override func layout() {
            super.layout()
            let s=min(bounds.width,bounds.height)
            guard s>0 else {return}
            CATransaction.begin();CATransaction.setDisableActions(true)
            let center=CGPoint(x:bounds.midX,y:bounds.midY)
            let radius=s*0.467
            let path=CGMutablePath()
            path.addArc(center:center,radius:radius,startAngle:a,endAngle:b,clockwise:false)
            for line in [base,fill] {
                line.frame=bounds;line.path=path
                line.contentsScale=window?.backingScaleFactor ?? 2
            }
            rotor.bounds=bounds;rotor.position=center
            dot.bounds=CGRect(x:0,y:0,width:6.5,height:6.5)
            dot.position=CGPoint(x:center.x+radius,y:center.y);dot.cornerRadius=3.25
            CATransaction.commit()
            displayTime()
        }
        func displayTime() {
            CATransaction.begin();CATransaction.setDisableActions(true)
            motion.update(fill,rotor,property:"transform.rotation.z",from:a,to:b,
                          value:position,total:duration,speed:rate)
            CATransaction.commit()
        }
    }
    func makeNSView(context:Context)->Dial {Dial(frame:.zero)}
    func updateNSView(_ view:Dial,context:Context) {
        view.position=position;view.duration=duration;view.rate=rate;view.displayTime()
    }
}

// Static record detail for the listening history view.
struct GrooveLight:View {
    private static let reflection=bitmap(720,720){p in
        let c=p.c
        c.setShouldAntialias(true)
        c.translateBy(x:360,y:360)
        func band(_ r:CGFloat)->CGRect {CGRect(x:-r,y:-r,width:2*r,height:2*r)}
        c.addEllipse(in:band(359))
        c.addEllipse(in:band(133))
        c.clip(using:.evenOdd)
        c.setFillColor(rgb(0x11101b,0.30))
        c.fill(band(360))
        // Narrow silver reflection on the shoulder, warm light below.
        func glint(_ color:Int,_ strength:CGFloat,_ angle:CGFloat) {
            let colors=[rgb(color,0),rgb(color,strength*0.36),rgb(color,strength),
                        rgb(color,strength*0.48),rgb(color,0)] as CFArray
            guard let gradient=CGGradient(colorsSpace:pixelSpace,colors:colors,
                                         locations:[0,0.31,0.48,0.57,1]) else {return}
            c.saveGState()
            c.rotate(by:angle)
            c.drawLinearGradient(gradient,start:CGPoint(x:0,y:-115),end:CGPoint(x:0,y:115),options:[])
            c.restoreGState()
        }
        glint(0xc7d8f8,0.24,-0.63)
        glint(0xffd7b4,0.14,0.49)
        for r:CGFloat in [143,162,210,256,302,346,355] {
            c.setLineWidth(4)
            c.setStrokeColor(rgb(0x090815,0.56))
            c.strokeEllipse(in:band(r))
            c.setLineWidth(1)
            c.setStrokeColor(rgb(0xe8dce3,0.24))
            c.strokeEllipse(in:band(r+2))
        }
    }
    var body:some View {
        Image(decorative:Self.reflection,scale:1).interpolation(.high).resizable()
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
