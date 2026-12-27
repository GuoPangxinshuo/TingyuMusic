import AppKit
import SwiftUI
import ImageIO

// The 16 sleeves and three bays are original, bundled pixel art atlases.
// Crop each sprite once. Both SwiftUI and AppKit use these same pixels.
enum RecordArt {
    static let names=["耳机橘猫","心形云朵","沿海铁道","月光信笺",
                      "晴日灯塔","粉色磁带","纸飞机","极光小屋",
                      "向日葵","樱花小溪","听雨","螺旋星系",
                      "旅行唱片机","暮色白帆","初雪","午睡小猫"]
    private static func read(_ file:String)->CGImage? {
        guard let src=CGImageSourceCreateWithURL(asset(file).absoluteURL as CFURL,nil) else {return nil}
        return CGImageSourceCreateImageAtIndex(src,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary)
    }
    private static let fallback:CGImage = {
        let pixel=CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        pixel.setFillColor(red:0.17,green:0.37,blue:0.42,alpha:1)
        pixel.fill(CGRect(x:0,y:0,width:1,height:1))
        return pixel.makeImage()!
    }()
    static let sleeves:[CGImage] = {
        let page=read("RecordSleeves.png")
        return (0..<16).map { n in
            guard let image=page else {return fallback}
            let edge=CGFloat(image.width)/4
            let box=CGRect(x:CGFloat(n%4)*edge+3,y:CGFloat(n/4)*edge+3,width:edge-6,height:edge-6)
            return image.cropping(to:box) ?? fallback
        }
    }()
    static let covers:[NSImage]=sleeves.map{NSImage(cgImage:$0,size:NSSize(width:32,height:32))}
    static let bays:[CGImage] = {
        let page=read("BayThemes.png")
        return [3,341,681].map {top in
            guard let image=page else {return fallback}
            let box=CGRect(x:0,y:top,width:image.width,height:330)
            return image.cropping(to:box) ?? fallback
        }
    }()
    static func number(_ seed:String)->Int {
        switch seed {
        case "local":return 0
        case "likes":return 1
        case "queue":return 5
        case "recent":return 10
        case "catalog":return 12
        case "Alone":return 13
        case "trash":return 15
        default:
            // Do not use hashValue: its seed changes on every launch.
            return Int(seed.utf8.reduce(UInt64(14695981039346656037)){($0 ^ UInt64($1)) &* 1099511628211} % 16)
        }
    }
    static func bay(_ n:Int)->Int {
        switch n {
        case 1,3,7,10,11,14:return 1
        case 4,6,8,9,12:return 2
        default:return 0
        }
    }
}
extension MusicIndex {
    func coverNumber(_ id:String)->Int {
        if let n=shelf.covers?[id],RecordArt.names.indices.contains(n) {return n}
        guard let list=lists[id] else {return RecordArt.number(id)}
        let title=list.name
        // Give familiar subjects a matching sleeve without using any network artwork.
        let motifs:[(String,Int)]=[("猫",0),("喜欢",1),("列车",2),("晚安",3),("月亮",3),("海边",4),("电音",5),
                                    ("放学",6),("旅行",6),("极光",7),("夏天",8),("诗词",9),("雨",10),
                                    ("星空",11),("钢琴",12),("时光",13),("元旦",14),("冬",14),("睡",15)]
        if let match=motifs.first(where:{title.contains($0.0)}) {return match.1}
        return RecordArt.number(id)
    }
}

struct MusicCover:View {
    var seed=""
    let side:CGFloat
    var number:Int?
    private var radius:CGFloat {min(18,max(4,side*0.16))}
    var body:some View {
        let n=number ?? RecordArt.number(seed)
        let edge=RoundedRectangle(cornerRadius:radius,style:.continuous)
        return Image(decorative:RecordArt.sleeves[n],scale:1)
            .interpolation(side<115 ? .high:.none).resizable()
            .frame(width:side,height:side)
            .clipShape(edge)
            .overlay(edge.strokeBorder(LinearGradient(colors:[Color.white.opacity(0.46),Color.white.opacity(0.09),Color.milk.opacity(0.24)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:1))
            .shadow(color:.black.opacity(0.29),radius:min(12,side*0.10),y:min(7,side*0.05))
            .accessibilityHidden(true)
    }
}

struct BayHeader:View {
    let theme:Int
    var quiet=false
    var body:some View {
        GeometryReader {g in
            let ink=Color(0x1c152e)
            ZStack {
                Image(decorative:RecordArt.bays[theme],scale:1)
                    .interpolation(.high).resizable()
                    .frame(width:g.size.width,height:g.size.height)
                LinearGradient(stops:[
                    .init(color:ink.opacity(0.82),location:0),
                    .init(color:ink.opacity(0.70),location:0.26),
                    .init(color:ink.opacity(quiet ? 0.28:0.09),location:0.56),
                    .init(color:ink.opacity(quiet ? 0.66:0.39),location:0.80),
                    .init(color:ink.opacity(0.68),location:1)
                ],startPoint:.leading,endPoint:.trailing)
                LinearGradient(stops:[
                    .init(color:ink.opacity(0.28),location:0),
                    .init(color:ink.opacity(0.03),location:0.34),
                    .init(color:ink.opacity(0.08),location:0.64),
                    .init(color:ink.opacity(quiet ? 0.56:0.66),location:1)
                ],startPoint:.top,endPoint:.bottom)
            }.clipped()
        }.overlay(alignment:.bottom){Color.milk.opacity(0.13).frame(height:1)}
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension View {
    func skyButton(_ radius:CGFloat=10)->some View {
        self.insetGlass(max(radius,13))
    }
}
