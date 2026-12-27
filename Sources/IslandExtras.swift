import AppKit
import SwiftUI

// One axis per physical gesture. Ignore coasting and partial gestures that
// started in another window. Positive x and y mean fingers moved right/up.
struct IslandSwipe {
    enum Action:Equatable {
        case skip(Int)
        case volume(Int) // percent
    }
    private enum Axis {case deciding, horizontal, vertical, finished}
    private var axis:Axis = .finished
    private var x:CGFloat=0
    private var y:CGFloat=0

    mutating func update(dx:CGFloat,dy:CGFloat,phase:NSEvent.Phase,momentum:NSEvent.Phase)->Action? {
        guard momentum.isEmpty,!phase.isEmpty else {return nil}
        if !phase.intersection([.ended,.cancelled,.mayBegin]).isEmpty {
            axis = .finished
            return nil
        }
        if phase.contains(.began) {
            x=0
            y=0
            axis = .deciding
        }
        guard axis != .finished else {return nil}
        x+=dx
        y+=dy
        if axis == .deciding {
            guard max(abs(x),abs(y))>=10 else {return nil}
            if abs(x)>1.3*abs(y) {axis = .horizontal}
            else if abs(y)>1.3*abs(x) {axis = .vertical}
            else {return nil}
        }
        if axis == .horizontal {
            guard abs(x)>=36 else {return nil}
            axis = .finished
            return .skip(x<0 ? 1:-1)
        }
        // Quantise to avoid publishing the whole library for every tiny delta.
        let steps=Int(y/10)
        guard steps != 0 else {return nil}
        y-=CGFloat(steps)*10
        return .volume(2*min(5,max(-5,steps)))
    }
}

// The second line lives beneath the capsule. Its clock exists only while
// the line is on screen and the transport is running.
struct IslandDetails:View {
    @ObservedObject var m:Home
    let visible:Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var sheet=LyricSheet()
    @State private var loaded=""
    @State private var entered=false
    private var key:String {m.currentTrack.id+"|"+String(m.listening.notesRevision)}
    private var mint:Color {Color(0xbcece2)}

    static func line(in sheet:LyricSheet,position:Double,delay:Double)->String? {
        guard let i=sheet.active(at:position,delay:delay) else {return nil}
        return sheet.cues[i].text.split(separator:"\n").first.map {String($0)}
    }

    var body:some View {
        let shown=entered && visible
        Group {
            if visible && m.playing && !m.opening {
                TimelineView(.periodic(from:Date(),by:m.quietGraphics ? 0.5:0.25)) {_ in readout}
            } else {
                readout
            }
        }
        .padding(.horizontal,20)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Capsule().fill(LinearGradient(colors:[Color(0x192426),Color(0x0d1014)],
                                                 startPoint:.topLeading,endPoint:.bottomTrailing)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16),lineWidth:1))
        .scaleEffect(x:shown ? 1:0.94,y:shown ? 1:0.76,anchor:.top)
        .opacity(shown ? 1:0)
        .animation(reduced ? nil:.easeOut(duration:shown ? 0.21:0.14),value:shown)
        .onAppear {entered=true}
        .task(id:key) {
            let token=key
            let result=await m.notesFor(m.currentTrack.id).lyrics()
            guard !Task.isCancelled,token==key else {return}
            sheet=result
            loaded=token
        }
    }

    private var readout:some View {
        let position=m.soundPosition
        let duration=m.soundDuration
        let fraction=duration>0 ? min(1,max(0,position/duration)):0
        let line=loaded==key ? Self.line(in:sheet,position:position,delay:m.lyricDelay):nil
        let text=line ?? (m.currentTrack.album.isEmpty ? m.currentTrack.title:m.currentTrack.album)
        return VStack(spacing:4) {
            Text(text)
                .font(.system(size:13,weight:.medium))
                .foregroundColor(line == nil ? Color.white.opacity(0.74):.white)
                .lineLimit(1).minimumScaleFactor(0.83)
                .frame(maxWidth:.infinity)
                .musicTarget(line == nil ? "island.detail.line":"island.detail.lyric")
            HStack(spacing:9) {
                Text(DayKey.timer(Int(position)))
                GeometryReader { geo in
                    Capsule().fill(Color.white.opacity(0.20))
                        .overlay(alignment:.leading) {
                            Capsule().fill(mint).frame(width:geo.size.width*CGFloat(fraction))
                        }
                }
                .frame(height:3)
                .musicTarget("island.detail.progress")
                Text(duration>0 ? DayKey.timer(Int(duration)):"--:--")
            }
            .font(.system(size:10.5,weight:.medium,design:.rounded))
            .monospacedDigit().foregroundColor(mint)
        }
    }
}

struct IslandVolume:View {
    let value:Double
    let muted:Bool
    let quiet:Bool
    var body:some View {
        HStack(spacing:5) {
            Glyph(muted || value==0 ? "as.mute":"as.volume",12)
            VolumeString(value:value,quiet:quiet)
            Text(String(Int((100*value).rounded()))+"%")
                .font(.system(size:11,weight:.semibold)).monospacedDigit()
        }
        .foregroundColor(.white)
        .musicTarget("island.volume")
    }
}
