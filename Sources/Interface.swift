import SwiftUI
import Combine
import AppKit
import AVFoundation
import UniformTypeIdentifiers

extension Color {
    init(_ hex:Int) {self.init(cgColor:rgb(hex))}
    static let milk = Color(0xf6fcfc), muted = Color(0xc6dadd), peach = Color(0x9ce6d7)
    static let aubergine = Color(0x281e32)
}
extension View {
    func tile(_ radius:CGFloat = 12, _ active: Bool = false) -> some View {
        self.modifier(PaperTile(radius:radius,selected:active))
    }
    func glass(_ radius:CGFloat = 14) -> some View {
        self.shadow(color:.black.opacity(0.83),radius:1.4,y:0.8)
            .lens(radius,.dock)
    }
}
struct PressStyle:ButtonStyle {
    var radius:CGFloat = 10
    func makeBody(configuration:Configuration) -> some View { HoverItem(config:configuration,radius:radius) }
    private struct HoverItem:View {
        let config:ButtonStyle.Configuration
        let radius:CGFloat
        @Environment(\.accessibilityReduceMotion) private var still
        @Environment(\.roomLight) private var light
        @Environment(\.coastalPaper) private var paper
        @State var hover = false
        var body:some View {
            let animate = !still && light?.low != true
            let shape=RoundedRectangle(cornerRadius:radius,style:.continuous)
            config.label.contentShape(Rectangle())
                .background {
                    if hover || config.isPressed {
                        shape.fill(paper ? Color.lagoon.opacity(config.isPressed ? 0.13:0.07):Color.white.opacity(config.isPressed ? 0.17:0.10))
                            .allowsHitTesting(false)
                    }
                }
                .scaleEffect(config.isPressed && animate ? 0.977:1)
                .onHover {hover = $0}
                .animation(animate ? .easeOut(duration:0.14):nil,value:hover)
                .animation(animate ? .easeOut(duration:0.14):nil,value:config.isPressed)
        }
    }
}
struct Glyph:View {
    var name:String
    var size:CGFloat
    init(_ icon:String,_ size:CGFloat = 16){ self.name = icon;self.size = size }
    var body:some View {
        Group {
            if name==PlayerMark.meter.rawValue {
                NeedleMark(side:size+2)
            } else if let mark=PlayerMark(rawValue:name) {
                mark.drawing(size+2).fill().frame(width:size+2,height:size+2)
            } else {
                Image(systemName:name).font(.system(size:size,weight:.medium,design:.rounded))
            }
        }.frame(width:size+3,height:size+3)
    }
}
struct Tool:View {
    let symbol:String,label:String
    let size:CGFloat
    let action:()->Void
    init(_ symbol:String,_ label:String,_ size:CGFloat = 16,_ action:@escaping ()->Void){
        self.symbol = symbol;self.label = label;self.size = size;self.action = action
    }
    var body:some View {
        Button(action:action){Glyph(symbol,size).frame(width:size+17,height:size+17)}
        .help(label).accessibilityLabel(label)
    }
}
struct SolidButton:View {
    let title:String,icon:String
    let action:()->Void
    init(_ title:String,_ icon:String = "",action:@escaping ()->Void) { self.title = title;self.icon = icon;self.action = action }
    var body:some View {
        Button(action:action) {
            HStack(spacing:6) {
                if !icon.isEmpty {Glyph(icon,14)}
                Text(title)
            }.font(.system(size:14,weight:.semibold))
            .frame(maxWidth:.infinity).frame(height:40)
            .background(RoundedRectangle(cornerRadius:11,style:.continuous).fill(Color(0x006d67)))
            .foregroundColor(.white)
        }
    }
}
// Keep the 840 pt library layout usable in narrow windows. Only publish
// the destination size to Home, never the in-between frames of the slide.
private struct PaneSize {
    let width:CGFloat
    let scale:CGFloat
    let layout:CGSize
    init(window:CGSize,leading:CGFloat,wide:Bool) {
        width=max(1,window.width-leading)
        scale=wide ? min(1,width/840):1
        layout=CGSize(width:width/scale,height:window.height/scale)
    }
}

// The seam is the sole animated value. The sidebar stays at its full width
// until its trailing edge reaches zero, including when a slide is reversed.
private struct SidebarSlide<Sidebar:View>:AnimatableModifier {
    var progress:CGFloat
    let window:CGSize
    let side:CGFloat
    let wide:Bool
    let sidebar:Sidebar

    var animatableData:CGFloat {
        get {progress}
        set {progress=newValue}
    }

    func body(content:Content)->some View {
        let leading=side*min(1,max(0,progress))
        let pane=PaneSize(window:window,leading:leading,wide:wide)
        ZStack(alignment:.topLeading) {
            content
                .frame(width:pane.layout.width,height:pane.layout.height)
                .scaleEffect(pane.scale,anchor:.topLeading)
                .frame(width:pane.width,height:window.height,alignment:.topLeading)
                .clipped().offset(x:leading)
            if leading>0 {
                sidebar.offset(x:leading-side).transition(.identity).zIndex(1)
            }
        }.frame(width:window.width,height:window.height,alignment:.topLeading)
    }
}

struct RoomUI:View {
    @ObservedObject var m:Home
    @State private var dropping = false
    @State private var photo:ScenePhoto?
    @Environment(\.accessibilityReduceMotion) private var still
    var body:some View {
        GeometryReader { g in
            let pinned = m.sidebarPresented
            let side = min(244,max(196,(g.size.width * 0.202).rounded()))
            let wide = m.panel == .music
            let size = PaneSize(window:g.size,leading:pinned ? side:0,wide:wide).layout
            let duration:Double = m.quietGraphics ? 0.24:0.36
            let slide:Animation? = still ? nil:.timingCurve(0.34,0.02,0.24,1,duration:duration)
            let sidebar = DirectoryView(m:m,narrow:side<211)
                .frame(width:side-16,height:max(1,g.size.height-16))
                .padding(8)
                .musicTarget("directory.panel")
                // The rim samples the same region of the sea throughout the slide.
                .coordinateSpace(name:RoomLight.space)
                .environment(\.sceneryGlass,photo?.glass)
                .environment(\.roomLight,RoomLight(size:g.size,low:m.quietGraphics))
                .disabled(!m.directoryAvailable)
                .allowsHitTesting(pinned)
                .accessibilityHidden(!pinned || !m.directoryAvailable)
            ZStack(alignment:.topLeading) {
                // One fixed panorama under both panes. Opening the sidebar never
                // scales the photograph. Only the content beside it moves.
                CoastBackdrop(photo:photo,size:g.size,isHome:!m.hidden && m.panel == nil,pinned:pinned)
                    .contentShape(Rectangle())
                    .onTapGesture {if m.hidden {m.hidden=false}}
                page(size)
                    .modifier(SidebarSlide(progress:pinned ? 1:0,window:g.size,side:side,
                                           wide:wide,sidebar:sidebar))
            }
            .frame(width:g.size.width,height:g.size.height,alignment:.topLeading)
            .background(Color(0x0a4365)).clipped()
            .animation(slide,value:pinned)
            .task(id:m.homeStyle) {
                guard let request=m.homeStyle.request else {photo=nil;return}
                let result=await SceneryStore.shared.photo(request)
                if !Task.isCancelled {photo=result}
            }
        }.ignoresSafeArea().preferredColorScheme(.dark)
    }

    private func page(_ size:CGSize)->some View {
            ZStack {
                if !m.hidden && m.panel == nil {
                    CoastHome(m:m,size:size).transition(.opacity)
                }
                if let section=m.lounge {
                    ListeningLounge(m:m,selection:section).transition(.opacity)
                } else if m.panel == .music {
                    MusicPanel(m:m,space:size).transition(.opacity)
                } else if m.panel == .settings {
                    Color(0x041d32).opacity(0.55).contentShape(Rectangle()).onTapGesture {m.open(nil)}
                    if !m.sidebarPresented {
                        DirectoryButton(m:m).padding(.horizontal,4).frame(height:35).lightGlass(17)
                            .padding(.leading,12).padding(.top,26)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                    }
                    PlayerPreferences(m:m).transition(.opacity)
                }
                if !m.notice.isEmpty && !m.immersiveMusic && !(m.panel == .music && m.listening.dialog?.includesImportFeedback == true) {
                    VStack {
                        if m.panel == .music {Spacer()}
                        let message=Text(m.notice).font(.system(size:13,weight:.medium)).lineLimit(2)
                            .padding(.horizontal,16).padding(.vertical,10)
                        if m.lounge != nil {
                            message.foregroundColor(.white).background(Color(0x0b3440).opacity(0.95),in:Capsule())
                        } else {
                            message.glass(13).padding(.top,m.panel == .music ? 0:(m.panel != nil ? 65:27))
                        }
                        if m.panel == .music {Color.clear.frame(height:m.lounge == nil ? MusicPanel.deckHeight(size.height)+5:20)}
                        else {Spacer()}
                    }
                    .allowsHitTesting(false).transition(.opacity.combined(with:.move(edge:.top)))
                }
                if let id=m.capsuleReminder, m.surfaceVisible, !m.immersiveMusic, !m.hidden,
                   m.lounge != .quiz, m.listening.dialog == nil, !m.volumeVisible {
                    CapsuleNotice(m:m,id:id).id(id)
                        .padding(.top,88).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
                        .transition(.move(edge:.top).combined(with:.opacity))
                }
                if m.volumeVisible && m.listening.dialog==nil {
                    MusicVolumeHUD(volume:m.data.volume,muted:m.data.isMuted,quiet:m.quietGraphics)
                        .padding(.top,m.immersiveMusic ? 34:80)
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
                        .transition(.opacity).allowsHitTesting(false)
                }
                if (dropping || m.hoverPlaylist != nil) && m.canReceiveMusic { DropTarget(m:m) }
            }
            .environment(\.sceneryGlass,m.panel == .music ? nil:photo?.glass)
            .coordinateSpace(name:RoomLight.space)
            .environment(\.roomLight,RoomLight(size:size,low:m.quietGraphics))
            .onReceive(VisualPower.changes) { next in
                if next != m.visualPower {m.visualPower=next}
            }
            .foregroundColor(.milk).buttonStyle(PressStyle())
            .onDrop(of:[UTType.fileURL.identifier],isTargeted:$dropping) { items in m.receiveMusic(items) }
            .font(.system(size:14,design:.rounded))
            .accentColor(.peach)
            .animation(.easeOut(duration:0.23),value:m.hidden)
            .environment(\.albumReflection,m.data.extras.coverLight ? m.coverTone:nil)
            .task(id:m.reflectionKey) {await m.refreshCoverLight()}
            .onAppear {m.parentSize = size}
            .onChange(of:size){ m.parentSize = $0 }
    }
}
