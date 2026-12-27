import SwiftUI
import AppKit

// All edits are in media seconds, even when the playback rate changes.
struct TapeStrip:View {
    @ObservedObject var m:Home
    let peaks:[Float]
    let duration,position:Double
    let marks:[SoundMark]
    let compact:Bool
    @State private var drawingCache=TapeDrawingCache()
    @State private var cursor:Double?
    @State private var tracing:SongPhrase?
    private let mint=Color(0x94eee0),frost=Color(0xb9cbe8)
    private var selection:SongPhrase? {tracing ?? m.phrase}
    private var guide:String {
        if let range=selection {
            if let stop=range.end {return "A  "+CueClock.stamp(range.start)+"     B  "+CueClock.stamp(stop)}
            return "A  "+CueClock.stamp(range.start)+"    ·    再设 B 点"
        }
        if let t=cursor {return "跳到  "+CueClock.stamp(t)}
        return "单击跳转  ·  拖动选段"
    }
    var body:some View {
        VStack(spacing:compact ? 6:10) {
            HStack(spacing:compact ? 9:13){
                HStack(spacing:6) {
                    Text(CueClock.stamp(position)).font(.system(size:compact ? 17:20,weight:.medium,design:.monospaced))
                        .foregroundColor(mint)
                    Text("/ "+DayKey.timer(Int(duration.rounded())))
                        .foregroundColor(frost.opacity(0.80)).font(.system(size:12,design:.monospaced))
                }.fixedSize()
                Text(guide).font(.system(size:compact ? 11.5:12,weight:.medium)).monospacedDigit()
                    .foregroundColor(selection != nil ? .peach:frost.opacity(0.91)).lineLimit(1).minimumScaleFactor(0.84)
                Spacer(minLength:1)
                if let _=m.activePhrase {
                    Button{m.clearPhrase()}label:{
                        HStack(spacing:5){Glyph("repeat",13);Text("取消循环")}
                            .padding(.horizontal,10).frame(height:29).foregroundColor(.peach).insetGlass(14,selected:true)
                    }.help("关闭 A–B 循环  ⇧⌘B").musicTarget("tape.clear")
                } else {
                    if m.phrase != nil {
                        Tool("xmark","取消起点",11){m.clearPhrase()}.musicTarget("tape.clear")
                    }
                    Button{m.setA(m.soundPosition)}label:{
                        Text(m.phrase==nil ? "设 A 点":"重设 A").frame(width:61,height:27)
                            .foregroundColor(m.phrase==nil ? .milk:.peach).insetGlass(13,selected:m.phrase != nil)
                    }.help("把现在的位置设为起点  ⇧⌘B").musicTarget("tape.a")
                    Button{m.stepPhrase()}label:{
                        Text("设 B 点").frame(width:61,height:27).insetGlass(13)
                    }.help("设置终点并循环  ⇧⌘B").disabled(m.phrase==nil)
                        .opacity(m.phrase==nil ? 0.49:1).musicTarget("tape.b")
                }
                Button{m.saveMoment()}label:{
                    HStack(spacing:5){
                        Glyph("bookmark",12)
                        Text(m.activePhrase==nil ? "收藏此刻":"收藏片段")
                    }.fixedSize().padding(.horizontal,12).frame(height:29)
                        .foregroundColor(mint)
                        .background(Capsule().fill(mint.opacity(0.09)))
                        .overlay(Capsule().strokeBorder(mint.opacity(0.34),lineWidth:0.85))
                }.help("保存到我的片段  ⌘B").musicTarget("tape.save")
            }.font(.system(size:12.5,weight:.medium)).buttonStyle(PressStyle(radius:14))
            GeometryReader { g in
                let w=max(1,g.size.width)
                let margin:CGFloat=7
                let track=m.currentTrack.id
                Canvas {ctx,area in
                    let bounds=CGRect(x:margin,y:6,width:max(1,area.width-2*margin),height:max(1,area.height-27))
                    draw(&ctx,bounds,track:track)
                }
                .contentShape(Rectangle())
                .onContinuousHover {phase in
                    switch phase {
                    case .active(let p): cursor=time(p.x,width:w,margin:margin)
                    case .ended: if tracing==nil {cursor=nil}
                    }
                }
                .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
                    .onChanged {e in
                        let t=time(e.location.x,width:w,margin:margin)
                        cursor=t
                        tracing=proposed(e,width:w,margin:margin)
                    }
                    .onEnded {e in
                        if let p=proposed(e,width:w,margin:margin),let b=p.end {
                            m.selectPhrase(p.start,b)
                        } else {
                            m.seek(time(e.location.x,width:w,margin:margin))
                        }
                        tracing=nil;cursor=nil
                    })
                .accessibilityElement()
                .accessibilityLabel("音频波形，按秒调整")
                .accessibilityValue(CueClock.stamp(position))
                .accessibilityAdjustableAction{dir in m.seek(position+(dir == .increment ? 1:-1))}
                .musicTarget("tape.wave")
            }
        }.padding(.horizontal,compact ? 13:19).padding(.vertical,compact ? 9:14)
        .background {
            let shape=RoundedRectangle(cornerRadius:compact ? 17:21,style:.continuous)
            shape.fill(LinearGradient(colors:[Color(0x080e20).opacity(0.56),Color(0x10142b).opacity(0.52)],
                                      startPoint:.top,endPoint:.bottom))
            shape.strokeBorder(LinearGradient(colors:[frost.opacity(0.28),frost.opacity(0.065),mint.opacity(0.18)],
                                               startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:0.9)
        }.padding(.top,compact ? 6:12)
    }

    private func time(_ point:CGFloat,width:CGFloat,margin:CGFloat)->Double {
        min(duration,max(0,Double((point-margin)/max(1,width-2*margin))*duration))
    }
    private func proposed(_ e:DragGesture.Value,width:CGFloat,margin:CGFloat)->SongPhrase? {
        guard abs(e.translation.width)>=5 else {return nil}
        let a=time(e.startLocation.x,width:width,margin:margin),b=time(e.location.x,width:width,margin:margin)
        return SongPhrase.bounds(track:m.currentTrack.id,a,b,duration:duration)
    }
    private func draw(_ ctx:inout GraphicsContext,_ b:CGRect,track:String) {
        func x(_ t:Double)->CGFloat {b.minX + CGFloat(min(1,max(0,t/max(duration,0.01))))*b.width}
        func line(_ px:CGFloat,_ y:CGFloat,_ h:CGFloat,_ tint:Color,_ width:CGFloat) {
            let rect=CGRect(x:px-width/2,y:y,width:width,height:h)
            ctx.fill(Path(rect),with:.color(tint))
        }
        let drawing=drawingCache.drawing(track:track,bounds:b,duration:duration,peaks:peaks,frost:frost)
        ctx.fill(drawing.minor,with:.color(frost.opacity(0.25)))
        ctx.fill(drawing.major,with:.color(frost.opacity(0.57)))
        for label in drawing.labels {
            ctx.draw(label.text,at:label.point,anchor:label.anchor)
        }
        let cy=b.midY-2
        let playX=x(position)
        ctx.fill(drawing.baseline,with:.color(frost.opacity(0.21)))
        if !peaks.isEmpty {
            let silhouette=drawing.silhouette
            ctx.fill(silhouette,with:.color(frost.opacity(0.38)))
            var elapsed=ctx
            elapsed.clip(to:Path(CGRect(x:b.minX,y:b.minY,width:max(0,playX-b.minX),height:b.height)))
            elapsed.fill(silhouette,with:.linearGradient(Gradient(colors:[Color(0x79b4f1),mint,Color(0xf8d7a2)]),
                                                         startPoint:CGPoint(x:b.minX,y:cy),endPoint:CGPoint(x:b.maxX,y:cy)))
            if let span=selection,let end=span.end {
                let rect=CGRect(x:x(span.start),y:b.minY,width:max(1,x(end)-x(span.start)),height:b.height)
                var selected=ctx
                selected.clip(to:Path(rect))
                selected.fill(Path(rect),with:.color(Color.peach.opacity(0.12)))
                selected.fill(silhouette,with:.color(.peach))
            }
        }
        for mark in marks {
            let p=x(mark.start)
            var point=Path()
            point.move(to:CGPoint(x:p-3,y:b.minY-2));point.addLine(to:CGPoint(x:p+3,y:b.minY-2))
            point.addLine(to:CGPoint(x:p,y:b.minY+4));point.closeSubpath()
            ctx.fill(point,with:.color(.peach))
        }
        if let span=selection {
            for t in [span.start,span.end].compactMap({$0}) {
                line(x(t),b.minY,b.height,.peach,1.65)
                ctx.fill(Path(ellipseIn:CGRect(x:x(t)-3,y:b.minY-3,width:6,height:6)),with:.color(.peach))
            }
        }
        if let t=cursor {line(x(t),b.minY,b.height-4,iceColor,1)}
        line(playX,b.minY,b.height-4,Color.white.opacity(0.94),1.6)
        ctx.fill(Path(ellipseIn:CGRect(x:playX-3,y:b.minY-3,width:6,height:6)),with:.color(.white))
    }
    private var iceColor:Color {Color.white.opacity(0.57)}
}

// Keep one vector drawing per strip. Canvas can reuse it without publishing
// state changes or retaining a bitmap for every size during a window resize.
private final class TapeDrawingCache {
    struct Drawing {
        var minor=Path(),major=Path(),silhouette=Path()
        var labels:[(text:Text,point:CGPoint,anchor:UnitPoint)]=[]
        let baseline:Path

        init(bounds b:CGRect,duration:Double,peaks:[Float],frost:Color) {
            let cy=b.midY-2
            baseline=Path(CGRect(x:b.minX,y:cy,width:b.width,height:0.9))
            let ticks=b.width>935 ? 40:30
            for i in 0...ticks {
                let t=Double(i)/Double(ticks)*duration
                let edge=b.minX+CGFloat(min(1,max(0,t/max(duration,0.01))))*b.width
                let big=i%5==0
                let height:CGFloat=big ? 5:3
                let tick=CGRect(x:edge-0.45,y:b.maxY-height,width:0.9,height:height)
                if !big {minor.addRect(tick);continue}
                major.addRect(tick)
                let clock=Text(DayKey.timer(Int(t.rounded()))).font(.system(size:10.5,weight:.medium,design:.monospaced))
                    .foregroundColor(frost.opacity(0.83))
                let anchor:UnitPoint=i==0 ? .leading:(i==ticks ? .trailing:.center)
                labels.append((clock,CGPoint(x:edge,y:b.maxY+11),anchor))
            }
            guard !peaks.isEmpty else {return}
            let bars=min(peaks.count,max(1,Int(b.width/3.25)))
            let step=b.width/CGFloat(bars)
            for i in 0..<bars {
                let first=i*peaks.count/bars, last=(i+1)*peaks.count/bars
                var power:Float=0,maximum:Float=0
                for index in first..<last {
                    let value=peaks[index]
                    power += value*value
                    maximum=max(maximum,value)
                }
                let level=0.72*sqrtf(power/Float(max(1,last-first)))+0.28*maximum
                let height=max(1,min(1,CGFloat(level))*(b.height-12))
                let box=CGRect(x:b.minX+CGFloat(i)*step+0.45,y:cy-height/2,width:max(1,step-1.1),height:height)
                silhouette.addRoundedRect(in:box,cornerSize:CGSize(width:0.9,height:0.9))
            }
        }
    }

    private struct Key:Equatable {
        let track:String
        let bounds:CGRect
        let duration:Double
        let frost:Color
        let peaks:[Float]
    }
    private let lock=NSLock()
    private var cached:(key:Key,drawing:Drawing)?

    func drawing(track:String,bounds:CGRect,duration:Double,peaks:[Float],frost:Color)->Drawing {
        let key=Key(track:track,bounds:bounds,duration:duration,frost:frost,peaks:peaks)
        lock.lock()
        defer {lock.unlock()}
        if let cached=cached,cached.key==key {return cached.drawing}
        let result=Drawing(bounds:bounds,duration:duration,peaks:peaks,frost:frost)
        cached=(key,result)
        return result
    }
}
