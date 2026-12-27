import AppKit
import SwiftUI

// One 24-point drawing grid for SwiftUI, the AppKit table and Metal's icon
// atlas. The meter is a needle on a round dial, the playing mark is a disc.
enum PlayerMark:String {
    case meter="as.meter",record="as.record",clips="as.clips",words="as.words",history="as.history"
    case queue="as.queue",expand="as.expand",collapse="as.collapse",scene="as.scene",quality="as.quality"
    case lyrics="as.lyrics",library="as.library",stack="as.stack",room="as.room"
    case previous="backward.end.fill",next="forward.end.fill"
    case play="play.fill",pause="pause.fill",stop="stop.fill"
    case cycle="as.repeat",one="as.one",shuffle="as.mix",sleep="as.sleep"
    case speaker="as.volume",silence="as.mute",heart="as.heart",liked="as.liked"
    func drawing(_ side:CGFloat,needle:CGFloat=0)->Path {
        var pen=Path(),ink=Path()
        func point(_ x:CGFloat,_ y:CGFloat)->CGPoint {CGPoint(x:x,y:y)}
        func line(_ pairs:[CGFloat]){
            pen.move(to:point(pairs[0],pairs[1]))
            for i in stride(from:2,to:pairs.count,by:2) {pen.addLine(to:point(pairs[i],pairs[i+1]))}
        }
        func bend(_ x:CGFloat,_ y:CGFloat,_ u:CGFloat,_ v:CGFloat){
            pen.addQuadCurve(to:point(x,y),control:point(u,v))
        }
        func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat)->CGRect {CGRect(x:x,y:y,width:w,height:h)}
        func dot(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat){ink.addEllipse(in:rect(x-r,y-r,r*2,r*2))}
        func ring(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat){pen.addEllipse(in:rect(x-r,y-r,r*2,r*2))}
        func bar(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat){ink.addRoundedRect(in:rect(x,y,w,h),cornerSize:CGSize(width:r,height:r))}
        func triangle(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat) {
            func p(_ a:CGFloat,_ b:CGFloat)->CGPoint {point(x+w*a,y+h*b)}
            ink.move(to:p(0,0.125))
            ink.addQuadCurve(to:p(0.18,0.035),control:p(0,-0.044))
            ink.addLine(to:p(0.923,0.405))
            ink.addQuadCurve(to:p(0.923,0.595),control:p(1.08,0.50))
            ink.addLine(to:p(0.18,0.965))
            ink.addQuadCurve(to:p(0,0.875),control:p(0,1.044))
            ink.closeSubpath()
        }
        var weight:CGFloat=1.95
        switch self {
        case .meter:
            pen.move(to:point(3.1,18))
            pen.addCurve(to:point(20.9,18),control1:point(-1,0.3),control2:point(25,0.3))
            line([3.1,18,6.3,18]);line([17.7,18,20.9,18])
            line([6.1,11.7,7.4,12.4]);line([11.9,8.2,11.9,9.9])
            let angle=CGFloat.pi*(0.17-needle*0.34)
            line([11.9,16.8,11.9+8.1*sin(angle),16.8-8.1*cos(angle)]);dot(11.9,16.8,2.35)
        case .record:
            ring(12,12,9.25);dot(12,12,2.75)
            line([6.4,10.8]);bend(10.5,6.35,7.45,7.4)
            line([17.6,13.2]);bend(13.5,17.65,16.5,16.6)
        case .quality:
            line([2,12,7.6,5.5,16.4,5.5,22,12,12,21,2,12,22,12])
            line([12,5.5,9.8,12,12,20.6,14.2,12,12,5.5]);weight=1.65
        case .clips:
            pen.addRoundedRect(in:rect(2.3,4.3,19.4,15.4),cornerSize:CGSize(width:4,height:4))
            line([7,7.4,7,16.6]);triangle(10.45,7.8,7.2,8.4)
        case .history:
            line([4,8.5,4,3.2]);line([4,8.5,9,8.5])
            pen.move(to:point(4.6,7.5))
            pen.addCurve(to:point(20.8,12),control1:point(9,-0.5),control2:point(20.8,2.5))
            pen.addCurve(to:point(3.3,14),control1:point(20.8,23.5),control2:point(5.7,24))
            line([12,7.8,12,12.4,15.4,14.6])
        case .words:
            line([2.7,5,16.2,5]);line([2.7,10.4,8.3,10.4]);line([2.7,15.8,6.3,15.8])
            ring(15.25,13.9,4.75);line([18.9,17.4,22,20.7])
        case .library:
            pen.addRoundedRect(in:rect(2.2,3.2,15.5,17.6),cornerSize:CGSize(width:3,height:3))
            ring(9.9,12,4.45);dot(9.9,12,1.28)
            line([20.9,5.9,20.9,18.1])
        case .stack:
            line([2.6,8.5,10.6,4.3]);bend(13.4,4.3,12,3.7)
            pen.addLine(to:point(21.4,8.5));pen.addLine(to:point(13.4,12.65))
            bend(10.6,12.65,12,13.35);pen.addLine(to:point(2.6,8.5))
            for y:CGFloat in [12.5,16.6] {
                line([2.6,y,10.6,y+4]);bend(13.4,y+4,12,y+4.7)
                pen.addLine(to:point(21.4,y))
            }
        case .room:
            line([2,11.5,10.5,3.8]);bend(13.5,3.8,12,2.6);pen.addLine(to:point(22,11.5))
            line([4.6,10.3,4.6,18.4]);bend(7.2,21,4.6,21)
            pen.addLine(to:point(16.8,21));bend(19.4,18.4,19.4,21);pen.addLine(to:point(19.4,10.3))
            line([10,20.6,10,14]);bend(14,14,12,12);pen.addLine(to:point(14,20.6))
        case .lyrics:
            line([3,5,14,5]);line([3,11,10,11]);line([3,17,7,17])
            line([17.3,16.4,17.3,8.8,21.6,7.6])
            ink.addEllipse(in:rect(10.5,14,7.65,6.3))
        case .scene:
            pen.addRoundedRect(in:rect(1.7,4,20.6,16),cornerSize:CGSize(width:4.3,height:4.3))
            dot(16.7,9.3,1.85)
            line([2.6,16.7,7.2,11.6]);bend(10.4,11.5,8.8,9.9)
            pen.addLine(to:point(14.8,15.7));bend(18.5,15.5,16.6,17.1);pen.addLine(to:point(22,13))
        case .expand:
            line([3,9,3,5]);bend(5,3,3,3);pen.addLine(to:point(9,3))
            line([15,3,19,3]);bend(21,5,21,3);pen.addLine(to:point(21,9))
            line([21,15,21,19]);bend(19,21,21,21);pen.addLine(to:point(15,21))
            line([9,21,5,21]);bend(3,19,3,21);pen.addLine(to:point(3,15))
        case .collapse:
            line([2,8.5,8.5,8.5,8.5,2]);line([15.5,2,15.5,8.5,22,8.5])
            line([22,15.5,15.5,15.5,15.5,22]);line([8.5,22,8.5,15.5,2,15.5])
        case .queue:
            line([2.8,5,20.7,5]);line([2.8,12,10.2,12]);line([2.8,19,10.2,19]);triangle(14.2,10.25,8.2,10.5)
        case .play:triangle(5,2.6,16.4,18.8)
        case .pause:bar(4.7,3,5.4,18,1.95);bar(13.9,3,5.4,18,1.95)
        case .stop:bar(4,4,16,16,4)
        case .previous:triangle(20.4,3.25,-13.6,17.5);bar(2.65,3.25,3.35,17.5,1.66)
        case .next:triangle(3.6,3.25,13.6,17.5);bar(18,3.25,3.35,17.5,1.66)
        case .cycle,.one:
            line([2.7,12.2,2.7,10]);bend(7.1,5.7,2.7,5.7);pen.addLine(to:point(20.8,5.7))
            line([17.8,2.6,21,5.7,17.8,8.8])
            line([21.3,11.8,21.3,14]);bend(16.9,18.3,21.3,18.3);pen.addLine(to:point(3.2,18.3))
            line([6.2,15.2,3,18.3,6.2,21.4])
            if self == .one {line([10.3,10.7,12.6,9.1,12.6,15])}
        case .shuffle:
            line([2,6,5,6]);bend(9,8.5,7.6,6)
            line([2,18,5,18]);pen.addCurve(to:point(17.8,6),control1:point(11.8,18),control2:point(11,6))
            pen.addLine(to:point(21,6));line([18,3,21,6,18,9])
            line([13.2,15]);bend(17.7,18,15.7,18);pen.addLine(to:point(21,18))
            line([18,15,21,18,18,21])
        case .sleep:
            pen.move(to:point(11.7,2.9))
            pen.addCurve(to:point(21,15.2),control1:point(7.9,9),control2:point(12.6,16.5))
            pen.addCurve(to:point(3.2,11.6),control1:point(16,25.5),control2:point(2.9,21.7))
            pen.addCurve(to:point(11.7,2.9),control1:point(3.5,6.3),control2:point(7.2,2.9))
            line([15.7,4,20.1,4,15.7,9,20.1,9])
        case .speaker,.silence:
            line([3,9,6.5,9,11.6,4.8,11.6,19.2,6.5,15,3,15,3,9])
            if self == .silence {line([15.4,9.3,21.1,15]);line([21.1,9.3,15.4,15])}
            else {
                line([16,8.7]);bend(16,15.3,19,12)
                line([19.2,5.6]);bend(19.2,18.4,24.5,12)
            }
        case .heart,.liked:
            pen.move(to:point(12,20.6))
            pen.addCurve(to:point(2.2,9.1),control1:point(10.1,19.2),control2:point(2.2,14.6))
            pen.addCurve(to:point(12,6.5),control1:point(2.2,3.3),control2:point(8.9,2.2))
            pen.addCurve(to:point(21.8,9.1),control1:point(15.1,2.2),control2:point(21.8,3.3))
            pen.addCurve(to:point(12,20.6),control1:point(21.8,14.6),control2:point(13.9,19.2))
            if self == .liked {ink=pen;pen=Path()}
        }
        ink.addPath(pen.strokedPath(StrokeStyle(lineWidth:weight,lineCap:.round,lineJoin:.round)))
        return ink.applying(CGAffineTransform(scaleX:side/24,y:side/24))
    }
    func bitmap(_ size:CGFloat,_ tint:NSColor)->NSImage? {
        let w=ceil(size+1),px=Int(w*2)
        guard let c=CGContext(data:nil,width:px,height:px,bitsPerComponent:8,bytesPerRow:0,
                              space:pixelSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return nil}
        c.translateBy(x:0,y:CGFloat(px));c.scaleBy(x:2,y:-2)
        c.setFillColor(tint.cgColor);c.addPath(drawing(w).cgPath);c.fillPath()
        guard let pic=c.makeImage() else {return nil}
        return NSImage(cgImage:pic,size:CGSize(width:w,height:w))
    }
}

// The needle moves once when the pointer crosses the dial. The audio
// analyzer remains the only part of the app that draws a live spectrum.
struct NeedleMark:View {
    let side:CGFloat
    @State private var lifted=false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.roomLight) private var room
    private struct Meter:Shape {
        var phase:CGFloat
        var animatableData:CGFloat {
            get {phase}
            set {phase=newValue}
        }
        func path(in rect:CGRect)->Path {
            PlayerMark.meter.drawing(min(rect.width,rect.height),needle:phase)
        }
    }
    var body:some View {
        let moves = !still && room?.low != true
        Meter(phase:moves && lifted ? 1:0).fill()
            .frame(width:side,height:side).contentShape(Rectangle())
            .animation(moves ? .timingCurve(0.21,0.82,0.24,1,duration:0.23):nil,value:lifted)
            .onHover{lifted=$0}
    }
}
