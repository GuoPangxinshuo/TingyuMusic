import AppKit
import SwiftUI
import QuartzCore

extension Color {
    static let waterLight=Color(0xbfece9)
    static let waterText=Color(0xf6fbff)
    static let waterSoft=Color(0xf0faff).opacity(0.94)
}

// Only the curved edge catches the pointer. The center shows the same
// photograph, down to its moving highlights during full-screen playback.
struct WaterPill:View {
    var bright=false
    var hover=false
    var pressed=false
    var center=UnitPoint(x:0.32,y:0.05)
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    var body:some View {
        let high = contrast == .increased
        let accent = bright ? Color(0x88fff2) : Color(0xd3eeff)
        let strength:Double = pressed ? 0.96 : (hover ? 0.78 : 0.54)
        let edge = Capsule()
        ZStack {
            if solid || high {
                edge.fill(Color(0x14232d))
            }
            edge.strokeBorder(LinearGradient(stops:[
                .init(color:.white,location:0),
                .init(color:.white.opacity(0.58),location:0.24),
                .init(color:accent.opacity(0.28),location:0.5),
                .init(color:accent.opacity(strength),location:0.77),
                .init(color:.white.opacity(0.96),location:1)
            ],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:high ? 1.65:1.05)
            edge.inset(by:1).strokeBorder(LinearGradient(
                colors:[.white.opacity(0.35),.clear,.clear,accent.opacity(strength * 0.58)],
                startPoint:.top,endPoint:.bottom),lineWidth:1.5)
            if hover && !solid && !high {
                edge.strokeBorder(RadialGradient(colors:[.white.opacity(0.93),.clear],
                                                 center:center,startRadius:0,endRadius:33),
                                  lineWidth:pressed ? 3 : 2)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

// Both states use the same pair of curved paths. The triangle parts separate
// into two rounded pause strokes, with no symbol-font switch halfway through.
private struct TransportShape:Shape {
    var phase:CGFloat
    var animatableData:CGFloat {
        get {phase}
        set {phase=newValue}
    }
    func path(in rect:CGRect)->Path {
        let t=min(1,max(0,phase))
        let w=rect.width,h=rect.height
        func p(_ x:CGFloat,_ y:CGFloat,_ a:CGFloat,_ b:CGFloat)->CGPoint {
            CGPoint(x:rect.minX+(x+(a-x)*t)*w,y:rect.minY+(y+(b-y)*t)*h)
        }
        var s=Path()
        s.move(to:p(0.13,0.16,0.105,0.195))
        s.addQuadCurve(to:p(0.31,0.063,0.215,0.06),control:p(0.13,-0.025,0.105,0.06))
        s.addLine(to:p(0.586,0.216,0.294,0.06))
        s.addQuadCurve(to:p(0.586,0.34,0.405,0.195),control:p(0.586,0.216,0.405,0.06))
        s.addLine(to:p(0.586,0.66,0.405,0.805))
        s.addQuadCurve(to:p(0.586,0.784,0.294,0.94),control:p(0.586,0.784,0.405,0.94))
        s.addLine(to:p(0.31,0.937,0.215,0.94))
        s.addQuadCurve(to:p(0.13,0.84,0.105,0.805),control:p(0.13,1.025,0.105,0.94))
        s.closeSubpath()
        s.move(to:p(0.55,0.20,0.595,0.195))
        s.addQuadCurve(to:p(0.692,0.276,0.706,0.06),control:p(0.55,0.20,0.595,0.06))
        s.addLine(to:p(0.906,0.398,0.785,0.06))
        s.addQuadCurve(to:p(0.992,0.5,0.895,0.195),control:p(0.992,0.443,0.895,0.06))
        s.addLine(to:p(0.992,0.5,0.895,0.805))
        s.addQuadCurve(to:p(0.906,0.602,0.785,0.94),control:p(0.992,0.557,0.895,0.94))
        s.addLine(to:p(0.692,0.724,0.706,0.94))
        s.addQuadCurve(to:p(0.55,0.80,0.595,0.805),control:p(0.55,0.80,0.595,0.94))
        s.closeSubpath()
        return s
    }
}

struct LiquidPlay:View {
    @ObservedObject var m:Home
    var mini=false
    var compact=false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.roomLight) private var room
    var body:some View {
        let playing=m.playing && !m.opening
        let animated = !still && room?.low != true
        let height:CGFloat=mini ? 30:(compact ? 36:40)
        let width:CGFloat=mini ? 31:(compact ? 60:64)
        let mark:CGFloat=mini ? 14:(compact ? 17:19)
        return ListAction {m.togglePlay()} label:{
            ZStack {
                if m.opening {
                    RoundedRectangle(cornerRadius:3.2,style:.continuous).fill(.white)
                        .frame(width:mark*0.69,height:mark*0.69)
                } else {
                    TransportShape(phase:playing ? 1:0).fill(.white)
                        .frame(width:mark,height:mark)
                        .animation(animated ? .timingCurve(0.22,0.78,0.28,1,duration:0.26):nil,value:playing)
                }
            }.frame(width:width,height:height).contentShape(Capsule())
                .shadow(color:Color.black.opacity(0.72),radius:1.4,y:0.75)
        }.buttonStyle(LiquidPlayStyle(playing:playing,mini:mini,animated:animated,area:CGSize(width:width,height:height)))
            .help(m.playAction+"  空格").accessibilityLabel(m.playAction)
    }
}

private struct LiquidPlayStyle:ButtonStyle {
    let playing:Bool,mini:Bool,animated:Bool
    let area:CGSize
    func makeBody(configuration:Configuration)->some View {
        Face(content:configuration,playing:playing,mini:mini,animated:animated,area:area)
    }
    private struct Face:View {
        let content:ButtonStyle.Configuration
        let playing:Bool,mini:Bool,animated:Bool
        let area:CGSize
        @State private var point:CGPoint?
        @State private var last=0.0
        private var hover:Bool {point != nil}
        var body:some View {
            let pressed=content.isPressed
            let p=point ?? CGPoint(x:0.32,y:0.06)
            let dx=hover && animated ? (p.x-0.5)*3:0
            let dy=hover && animated ? (p.y-0.5)*2:0
            let ease:Animation?=animated ? .spring(response:0.24,dampingFraction:0.76):nil
            return content.label
                .offset(x:dx,y:dy)
                .background {
                    WaterPill(bright:playing,hover:hover,pressed:pressed,center:UnitPoint(x:p.x,y:p.y))
                        .padding(.horizontal,mini || playing ? 0:3)
                        .shadow(color:.black.opacity(0.22),radius:3,y:2)
                }
                .scaleEffect(x:animated ? (pressed ? 1.04:(hover ? 1.035:1)):1,
                             y:animated ? (pressed ? 0.87:(hover ? 1.025:1)):1)
                .animation(ease,value:pressed).animation(ease,value:playing)
                .animation(ease,value:hover)
                .contentShape(Capsule())
                .onContinuousHover { state in
                    switch state {
                    case .active(let q):
                        let x=max(0,min(1,q.x/max(1,area.width)))
                        let y=max(0,min(1,q.y/max(1,area.height)))
                        let target=animated ? CGPoint(x:x,y:y):CGPoint(x:0.3,y:0.15)
                        let now=CACurrentMediaTime()
                        if let p=point,now-last<0.032 || abs(p.x-target.x)+abs(p.y-target.y)<0.055 {return}
                        last=now;point=target
                    case .ended:withAnimation(ease){point=nil}
                    }
                }
        }
    }
}

struct DeckTap:ButtonStyle {
    func makeBody(configuration:Configuration)->some View {Key(content:configuration)}
    private struct Key:View {
        let content:ButtonStyle.Configuration
        @Environment(\.accessibilityReduceMotion) private var still
        @Environment(\.roomLight) private var room
        @State private var hover=false
        var body:some View {
            let press=content.isPressed,animated = !still && room?.low != true
            return content.label
                .background {
                    if hover || press {
                        Capsule().strokeBorder(.white.opacity(press ? 0.76:0.46),lineWidth:press ? 1.4:0.9)
                            .transition(.opacity).allowsHitTesting(false)
                    }
                }
                .scaleEffect(animated ? (press ? 0.94:(hover ? 1.02:1)):1)
                .offset(y:animated && hover && !press ? -0.8:0)
                .animation(animated ? .timingCurve(0.21,0.82,0.24,1,duration:0.18):nil,value:press)
                .animation(animated ? .easeOut(duration:0.16):nil,value:hover)
                .contentShape(Rectangle()).onHover{hover=$0}
        }
    }
}

// A single sheet, sampled from the actual landscape. Light glides across
// the rim on pointer movement. Neither it nor the buttons use an idle loop.
struct DeckGlass:View {
    let radius:CGFloat
    var toolbar=false
    @Environment(\.colorSchemeContrast) private var contrast
    var body:some View {
        let edge=RoundedRectangle(cornerRadius:radius,style:.continuous)
        RefractedGlass(radius:radius,depth:toolbar ? .tools:.deck)
            .overlay(edge.strokeBorder(LinearGradient(stops:[
                .init(color:.white.opacity(0.79),location:0),
                .init(color:.white.opacity(0.30),location:0.29),
                .init(color:.white.opacity(0.10),location:0.59),
                .init(color:.white.opacity(0.45),location:1)
            ],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:contrast == .increased ? 1.5:1))
            .overlay(edge.inset(by:1).strokeBorder(.white.opacity(0.095),lineWidth:0.75))
            .shadow(color:Color(0x02203b).opacity(0.26),radius:toolbar ? 1.6:3,y:toolbar ? 1:1.8)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
