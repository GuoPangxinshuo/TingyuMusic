import SwiftUI
import AppKit

// A small colour study from a local sleeve. No cover bytes or URLs leave
// this Mac. A bright track tints the edges, never the foreground type.
struct AlbumLight:Equatable {
    let first,second:Int
    static let initial=AlbumLight(first:0x8756c7,second:0xfb987a)
    static func sample(_ image:CGImage)->AlbumLight {
        let n=18
        var pixels=[SIMD4<UInt8>](repeating:.zero,count:n*n)
        let ok=pixels.withUnsafeMutableBytes{ buf -> Bool in
            guard let c=CGContext(data:buf.baseAddress,width:n,height:n,bitsPerComponent:8,bytesPerRow:4*n,
                                  space:pixelSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue) else {return false}
            c.interpolationQuality = .high
            c.draw(image,in:CGRect(x:0,y:0,width:n,height:n))
            return true
        }
        guard ok else {return .initial}
        var sum=[SIMD3<Float>](repeating:.zero,count:12)
        var votes=[Float](repeating:0,count:12)
        for pixel in pixels where pixel.w>160 {
            let r=Float(pixel.x),g=Float(pixel.y),b=Float(pixel.z)
            let high=max(r,g,b),low=min(r,g,b),delta=high-low
            guard high>44,delta>15 else {continue}
            let hue:Float
            if high==r {hue=(g-b)/delta}
            else if high==g {hue=2+(b-r)/delta}
            else {hue=4+(r-g)/delta}
            let sector=(Int((hue*2).rounded())+12)%12
            let score=(delta/255)*sqrt(high/255)
            votes[sector]+=score
            sum[sector]+=SIMD3<Float>(r,g,b)*score
        }
        let ranking=votes.indices.sorted{votes[$0]>votes[$1]}
        guard let a=ranking.first,votes[a]>0 else {return .initial}
        let b=ranking.dropFirst().first{ min(abs($0-a),12-abs($0-a))>=2 && votes[$0]>0.5 }
        func shade(_ i:Int)->Int {
            let mean=sum[i]/votes[i]
            let high=max(mean.x,mean.y,mean.z)
            let color=SIMD3<Float>(repeating:18)+mean*(217/high)
            return Int(color.x)<<16 | Int(color.y)<<8 | Int(color.z)
        }
        return AlbumLight(first:shade(a),second:b.map(shade) ?? (a<2 || a>9 ? 0x8f9dff:0xf5ab95))
    }
}

struct RecordingQuality:View {
    let line:SongLine
    let audio:URL?
    @State private var source=""
    @State private var label=""
    var body:some View {
        HStack(spacing:7) {
            HStack(spacing:4) {
                if line.format=="FLAC" {Glyph("as.quality",11)}
                Text(line.fromMovie ? "MV 音轨 · "+line.format:line.format)
                    .musicTarget("quality.format")
            }
            .font(.system(size:11,weight:.bold,design:.rounded))
            .foregroundColor(line.format=="FLAC" ? Color(0xaaf2db):Color.peach)
            .padding(.horizontal,9).frame(height:23)
            .shadow(color:.black.opacity(0.82),radius:1.5,y:0.7)
            .overlay(GlassRim(radius:12,amount:0.48))
            if source==line.id && !label.isEmpty {
                Text(label).font(.system(size:11.5,weight:.medium,design:.rounded)).monospacedDigit()
                    .foregroundColor(Color(0xcfe8e4)).lineLimit(1).minimumScaleFactor(0.84)
                    .padding(.horizontal,8).frame(height:23)
                    .shadow(color:.black.opacity(0.82),radius:1.5,y:0.7)
                    .overlay(Capsule().strokeBorder(Color(0xcfe8e4).opacity(0.46),lineWidth:0.8))
                    .musicTarget("quality.bits")
            }
        }.help("显示本地音频文件的格式与采样参数")
        .task(id:line.id) {
            let id=line.id
            guard let file=audio,line.format=="FLAC" else {source="";label="";return}
            let result=await Self.quality(file)
            if !Task.isCancelled {source=id;label=result}
        }
    }
    private static func quality(_ file:URL) async ->String {
        guard let f=FLACMetadata.read(file),(1...32).contains(f.bits),(1...655350).contains(f.rate) else {return ""}
        let rate=f.rate%1000==0 ? String(f.rate/1000):String(Double(f.rate)/1000)
        return "\(f.bits) bit  /  \(rate) kHz"
    }
}

private struct AlbumReflectionKey:EnvironmentKey {
    static let defaultValue:AlbumLight?=nil
}
extension EnvironmentValues {
    var albumReflection:AlbumLight? {
        get {self[AlbumReflectionKey.self]}
        set {self[AlbumReflectionKey.self]=newValue}
    }
}
extension Home {
    var reflectionKey:String? {
        guard data.extras.coverLight else {return nil}
        let id=currentTrack.id
        return id+"|"+String(artworkVersions[id] ?? 0)
    }
    @MainActor func refreshCoverLight() async {
        guard let key=reflectionKey else {
            if coverTone != nil {coverTone=nil}
            return
        }
        let id=currentTrack.id
        let sleeve=await notesFor(id).cover(side:52)
        guard !Task.isCancelled,key==reflectionKey else {return}
        let image=sleeve?.cgImage(forProposedRect:nil,context:nil,hints:nil) ?? RecordArt.sleeves[RecordArt.number(id)]
        let tone=AlbumLight.sample(image)
        if coverTone != tone {coverTone=tone}
    }
}
struct AlbumReflection:View {
    @Environment(\.albumReflection) private var tone
    var body:some View {
        if let tone=tone {
            LinearGradient(stops:[.init(color:Color(tone.first).opacity(0.24),location:0),
                                  .init(color:.clear,location:0.32),.init(color:.clear,location:0.65),
                                  .init(color:Color(tone.second).opacity(0.22),location:1)],
                           startPoint:.topLeading,endPoint:.bottomTrailing)
                .allowsHitTesting(false)
        }
    }
}
