import SwiftUI

// Original macOS drawings inspired by Xiaxia Motion's water heart, plucked
// string and paper plane. Each transition has a finite duration. None owns
// a display link, a repeating task, a sound source or a full-window blur.
private struct Tide:Shape {
    var level:CGFloat
    var animatableData:CGFloat {
        get {level}
        set {level=newValue}
    }
    func path(in r:CGRect)->Path {
        let t=max(0,min(1,level))
        let y=r.maxY-t*r.height
        let lift=sin(t*CGFloat.pi)*r.height*0.22
        let crest=lift*cos(t*CGFloat.pi*3.3)
        var p=Path()
        p.move(to:CGPoint(x:r.minX,y:y))
        p.addCurve(to:CGPoint(x:r.maxX,y:y),
                   control1:CGPoint(x:r.minX+r.width*0.31,y:y-lift-crest),
                   control2:CGPoint(x:r.maxX-r.width*0.29,y:y+lift-crest))
        p.addLine(to:CGPoint(x:r.maxX,y:r.maxY))
        p.addLine(to:CGPoint(x:r.minX,y:r.maxY))
        p.closeSubpath()
        return p
    }
}

struct TideHeart:View {
    let liked:Bool
    let side:CGFloat
    let idle:Color
    let tint:Color
    let quiet:Bool
    let title:String
    let action:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        let animated = !quiet && !reduced
        return Button(action:action) {
            ZStack {
                PlayerMark.liked.drawing(side+2).fill(tint)
                    .clipShape(Tide(level:liked ? 1:0))
                PlayerMark.heart.drawing(side+2).fill(liked ? tint:idle)
            }
            .frame(width:side+2,height:side+2)
            .animation(animated ? .timingCurve(0.24,0.63,0.30,1,duration:liked ? 0.48:0.25):nil,value:liked)
            .frame(width:side+17,height:side+17).contentShape(Rectangle())
        }
        .help(title).accessibilityLabel(title)
        .accessibilityValue(liked ? "已喜欢":"未喜欢")
    }
}

// Reading direction and level stay exact. Only the vertical displacement
// animates, with both ends of the string and its movable bridge at rest.
private struct TautString:Shape {
    var bridge:CGFloat
    var phase:CGFloat
    var animatableData:CGFloat {
        get {phase}
        set {phase=newValue}
    }
    func path(in rect:CGRect)->Path {
        let t=min(1,max(0,phase))
        let amp=sin(4*CGFloat.pi*t)*sin(CGFloat.pi*t)*min(4.2,rect.height*0.38)
        let x=rect.minX+bridge*rect.width
        var line=Path()
        line.move(to:CGPoint(x:rect.minX,y:rect.midY))
        line.addQuadCurve(to:CGPoint(x:x,y:rect.midY),
                          control:CGPoint(x:(rect.minX+x)*0.5,y:rect.midY-amp*2))
        line.addQuadCurve(to:CGPoint(x:rect.maxX,y:rect.midY),
                          control:CGPoint(x:(rect.maxX+x)*0.5,y:rect.midY+amp*1.5))
        return line
    }
}

struct VolumeString:View {
    let value:Double
    let quiet:Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var plucked=false
    private func pluck() {
        guard !reduced && !quiet else {return}
        withAnimation(.timingCurve(0.19,0.64,0.31,1,duration:0.41)) {plucked.toggle()}
    }
    var body:some View {
        GeometryReader { area in
            let level=CGFloat(min(1,max(0,value)))
            let head=level*area.size.width
            let shape=TautString(bridge:level,phase:quiet || reduced ? 0:(plucked ? 1:0))
            let mint=Color(0xbdeee4)
            ZStack(alignment:.leading) {
                shape.stroke(.white.opacity(0.32),style:StrokeStyle(lineWidth:2,lineCap:.round))
                shape.stroke(mint,style:StrokeStyle(lineWidth:2.5,lineCap:.round))
                    .mask(alignment:.leading) {Rectangle().frame(width:head)}
                Circle().fill(mint).frame(width:6,height:6).offset(x:head-3)
            }
        }.frame(height:12).padding(.horizontal,3)
            .onAppear {pluck()}
            .onChange(of:value) {_ in pluck()}
            .accessibilityHidden(true)
    }
}

// Resolve the actual button and inbox positions after layout. No fixed
// window coordinates, so the path still lands when the sidebar is open.
struct LetterAnchors:PreferenceKey {
    static var defaultValue:[String:Anchor<CGPoint>]=[:]
    static func reduce(value:inout [String:Anchor<CGPoint>],nextValue:()->[String:Anchor<CGPoint>]) {
        value.merge(nextValue(),uniquingKeysWith:{_,next in next})
    }
}

struct LetterFlight:View {
    let start:CGPoint
    let end:CGPoint
    @State private var progress:CGFloat=0
    var body:some View {
        Color.clear.modifier(PlaneJourney(start:start,end:end,progress:progress))
            .allowsHitTesting(false).accessibilityHidden(true)
            .onAppear {
                withAnimation(.timingCurve(0.36,0.08,0.18,1,duration:0.74)) {progress=1}
            }
    }
}

private struct PlaneJourney:AnimatableModifier {
    let start:CGPoint
    let end:CGPoint
    var progress:CGFloat
    var animatableData:CGFloat {
        get {progress}
        set {progress=newValue}
    }
    func body(content:Content)->some View {
        let t=min(1,max(0,progress))
        let control=CGPoint(x:start.x-34,y:end.y+16)
        let x=(1-t)*(1-t)*start.x+2*t*(1-t)*control.x+t*t*end.x
        let y=(1-t)*(1-t)*start.y+2*t*(1-t)*control.y+t*t*end.y
        let angle=atan2((1-t)*(control.y-start.y)+t*(end.y-control.y),
                        (1-t)*(control.x-start.x)+t*(end.x-control.x))
        let fade=min(1,min(t*9,(1-t)*8))
        return content.overlay {
            if t>0 && t<1 {
                ZStack(alignment:.topLeading) {
                    Path { path in
                        path.move(to:start)
                        path.addQuadCurve(to:end,control:control)
                    }
                    .trim(from:max(0,t-0.33),to:t)
                    .stroke(Lagoon.sea.opacity(0.48),style:StrokeStyle(lineWidth:1.5,lineCap:.round,dash:[2,5]))
                    Image(systemName:"paperplane.fill").font(.system(size:21,weight:.medium))
                        .foregroundColor(Lagoon.sea)
                        .rotationEffect(.radians(Double(angle)+Double.pi/4))
                        .scaleEffect(0.72+0.48*sin(t*CGFloat.pi))
                        .position(x:x,y:y)
                }.opacity(Double(fade))
            }
        }
    }
}
