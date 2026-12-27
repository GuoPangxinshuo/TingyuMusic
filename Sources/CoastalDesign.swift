import SwiftUI
import AppKit

// The same controls use dark ink on daylight and white ink above the room.
extension Color {
    private static func coastalColor(light:Int,dark:Int)->Color {
        let daylight=NSColor(cgColor:rgb(light))!
        let evening=NSColor(cgColor:rgb(dark))!
        return Color(nsColor:NSColor(name:nil,dynamicProvider:{ appearance in
            appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? evening:daylight
        }))
    }
    static let paper=coastalColor(light:0xf7fbfa,dark:0x102532)
    static let paperInk=coastalColor(light:0x112b36,dark:0xf8fcff)
    static let paperDim=coastalColor(light:0x253f4b,dark:0xd6e6ed)
    static let lagoon=coastalColor(light:0x005750,dark:0x9df4e5)
    static let foam=coastalColor(light:0xe8f3f1,dark:0x293e48)
    static let tideLine=coastalColor(light:0xcddfdd,dark:0x5d747c)
    static let coralInk=coastalColor(light:0xa73744,dark:0xffb3ae)
}
private struct CoastalPaper:EnvironmentKey {static let defaultValue=false}
extension EnvironmentValues {
    var coastalPaper:Bool {
        get {self[CoastalPaper.self]}
        set {self[CoastalPaper.self]=newValue}
    }
}
extension View {
    func paperTheme(_ scheme:ColorScheme = .light)->some View {
        self.foregroundColor(.paperInk).accentColor(.lagoon).tint(.lagoon)
            .font(.system(size:14)).environment(\.coastalPaper,true)
            .environment(\.colorScheme,scheme)
    }
    func lightGlass(_ radius:CGFloat)->some View {
        self.foregroundColor(.paperInk)
            .shadow(color:.black.opacity(0.92),radius:1.45,y:0.65)
            .background(DaylightGlass(radius:radius,depth:.pearl))
            .environment(\.colorScheme,.dark)
            .modifier(LensResponse(radius:radius))
    }
    func seaControl(_ radius:CGFloat=17,focused:Bool=false)->some View {
        self.shadow(color:.black.opacity(0.56),radius:1,y:0.65)
            .background(DaylightGlass(radius:radius,depth:.field))
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius:radius,style:.continuous)
                        .strokeBorder(Color.lagoon.opacity(0.86),lineWidth:1.4)
                        .allowsHitTesting(false)
                }
            }.modifier(LensResponse(radius:radius))
    }
    func sheetSurface(_ radius:CGFloat=22)->some View {
        self.shadow(color:.black.opacity(0.55),radius:1.2,y:0.7)
            .background(DaylightGlass(radius:radius,depth:.sheet)).paperTheme(.dark)
    }
    func floatingTools()->some View {
        self.shadow(color:.black.opacity(0.82),radius:1.35,y:0.65)
            .padding(.horizontal,7).frame(height:38)
            .background(DeckGlass(radius:19,toolbar:true))
            .buttonStyle(DeckTap())
            .modifier(LensResponse(radius:19))
    }
}
private struct DaylightGlass:View {
    let radius:CGFloat
    let depth:GlassDepth
    var body:some View {
        let sheet=depth == .sheet
        let shadow:Double=sheet ? 0.18:(depth == .pearl ? 0.22:0.12)
        return RefractedGlass(radius:radius,depth:depth)
            .overlay(GlassRim(radius:radius,amount:sheet ? 0.85:1))
            .shadow(color:Color(0x0a3344).opacity(shadow),radius:sheet ? 18:4,y:sheet ? 8:2)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// One coloured focus inside the track. Every choice keeps its full label;
// only the selection moves, and the label stays sharp and level.
struct SelectionLens:View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body:some View {
        let outline=Capsule()
        outline.fill(solid ? Color.foam:Color.clear)
            .overlay(outline.strokeBorder(Color.lagoon.opacity(0.80),lineWidth:1.15))
            .overlay(alignment:.bottom) {
                Capsule().fill(Color.lagoon).frame(width:12,height:2).padding(.bottom,2.5)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct PaperTile:ViewModifier {
    let radius:CGFloat
    let selected:Bool
    @Environment(\.coastalPaper) private var paper
    @Environment(\.accessibilityReduceTransparency) private var solid
    func body(content:Content)->some View {
        let box=RoundedRectangle(cornerRadius:radius,style:.continuous)
        let line=selected ? Color.lagoon:Color.paperInk.opacity(paper ? 0.25:0.18)
        content.background(box.fill(solid ? Color.paper:Color.clear))
            .overlay(box.strokeBorder(line,lineWidth:selected ? 1.5:0.65).allowsHitTesting(false))
    }
}
struct FieldSurface:ViewModifier {
    let radius:CGFloat
    let selected:Bool
    @Environment(\.accessibilityReduceTransparency) private var solid
    func body(content:Content)->some View {
        let box=RoundedRectangle(cornerRadius:radius,style:.continuous)
        let border=selected ? Color.lagoon:Color.paperInk.opacity(0.35)
        content.background(box.fill(solid ? Color.paper:Color.clear))
            .overlay(box.strokeBorder(border,lineWidth:selected ? 1.3:0.8).allowsHitTesting(false))
    }
}
struct RoomPlaceholder:View {
    let title:String
    @Environment(\.coastalPaper) private var paper
    var body:some View {
        Text(title).foregroundColor(paper ? .paperDim:Color(0xc1d3dc)).lineLimit(1)
            .padding(.leading,2).allowsHitTesting(false).accessibilityHidden(true)
    }
}
