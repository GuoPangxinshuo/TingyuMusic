import AppKit
import SwiftUI

extension Home {
    var wallPreferred:Bool {
        data.coverWall==true && !listening.selecting && listening.page != .trash
    }
    var usingWall:Bool {wallPreferred && !listening.showingPlayer}
    func rememberMusicPage() {
        // During a crossfade both AppKit views may briefly be mounted.
        // Only the page we are leaving owns the current bookmark.
        guard panel == .music,!listening.showingPlayer else {return}
        if usingRow {activeRow?.remember()} else if usingWall {activeWall?.remember()} else {activeSongs?.remember()}
    }
    func changeMusicView(_ duration:Double,_ action:()->Void) {
        let reduced=quietGraphics ||
                    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard !reduced,let w=scene?.window,!w.inLiveResize else {action();return}
        var visible=w.isKeyWindow && w.occlusionState.contains(.visible)
        #if TEST_ROOM
        if runQA,ProcessInfo.processInfo.environment["EXERCISE_TRANSITIONS"] != nil {visible=true}
        #endif
        if visible {withAnimation(.timingCurve(0.21,0.82,0.24,1,duration:duration),action)}
        else {action()}
    }
    var usingRow:Bool {usingWall && data.coverRow == true}
    var shelfName:String {wallPreferred ? (data.coverRow == true ? "横排封面":"封面墙"):"唱片架"}
    var shelfLayout:RecordLayout {usingRow ? .row:(usingWall ? .wall:.list)}
    func showWall(_ yes:Bool) {showLayout(yes ? .wall:.list)}
    func showLayout(_ layout:RecordLayout) {
        guard !listening.selecting,listening.page != .trash,layout != shelfLayout else {return}
        rememberMusicPage()
        activeRow?.park();activeWall=nil
        changeMusicView(0.20) {
            var next=data
            next.coverWall=layout == .list ? nil:true
            next.coverRow=layout == .row ? true:nil
            data=next
        }
    }
    func searchWall(_ value:String) {
        let query=String(value.prefix(160))
        guard query != listening.query else {return}
        if listening.query.isEmpty && !query.isEmpty {rememberMusicPage()}
        var ui=listening
        ui.query=query;ui.location=nil
        listening=ui
    }
    func wallKey(_ event:NSEvent)->Bool {
        guard panel == .music,usingWall,listening.dialog==nil else {return false}
        if usingRow {return activeRow?.key(event) ?? [123,124].contains(event.keyCode)}
        return activeWall?.key(event) ?? [123,124].contains(event.keyCode)
    }
}

enum RecordLayout:String,CaseIterable {
    case list="歌曲列表",wall="封面墙",row="横排封面"
    var tag:String {switch self {case .list:return "list";case .wall:return "wall";case .row:return "row"}}
    var tabWidth:CGFloat {self == .wall ? 61:74}
}

// The three pages share the same controls. Only the page underneath them
// changes, so the selected lens can also glide into and out of list mode.
struct ShelfTools:View {
    @ObservedObject var m:Home
    static let importWidth:CGFloat=98
    static let gap:CGFloat=8
    static let tabGap:CGFloat=2
    static let inset:CGFloat=3
    static func hasPicker(_ m:Home)->Bool {m.listening.page != .trash && !m.listening.selecting}
    static func reserve(_ m:Home)->some View {
        let tabs=RecordLayout.allCases
        let width=tabs.reduce(CGFloat(0)){$0+$1.tabWidth}+CGFloat(tabs.count-1)*tabGap+2*inset
        return Color.clear.frame(width:importWidth+(hasPicker(m) ? gap+width:0),height:38)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
    var body:some View {
        HStack(spacing:Self.gap) {
            if Self.hasPicker(m) {RecordLayoutPicker(m:m)}
            ShelfImport(m:m,inWall:m.usingWall)
        }.fixedSize()
    }
}

// Full labels and an unchanging hit area even in a minimum-size window.
struct RecordLayoutPicker:View {
    @ObservedObject var m:Home
    @Namespace private var cursor
    @Environment(\.accessibilityReduceMotion) private var still
    var body:some View {
        HStack(spacing:ShelfTools.tabGap) {
            ForEach(RecordLayout.allCases,id:\.self) {layout in
                let on=m.shelfLayout==layout
                Button {m.showLayout(layout)} label:{
                    Text(layout.rawValue)
                        .font(.system(size:13,weight:on ? .semibold:.medium))
                        .foregroundColor(on ? .lagoon:.paperInk)
                        .fixedSize().frame(width:layout.tabWidth,height:32)
                        .background {
                            if on {
                                SelectionLens()
                                    .matchedGeometryEffect(id:"tab",in:cursor)
                            }
                        }.contentShape(Rectangle())
                }.accessibilityLabel(layout.rawValue).accessibilityAddTraits(on ? .isSelected:[])
                    .help(layout == .wall ? "封面墙  ⌘R":layout.rawValue).musicTarget("layout."+layout.tag)
            }
        }.padding(ShelfTools.inset).seaControl(19)
         .buttonStyle(.plain).fixedSize().layoutPriority(3)
         .animation(still || m.quietGraphics ? nil:.spring(response:0.29,dampingFraction:0.82),value:m.shelfLayout)
    }
}

struct ShelfImport:View {
    @ObservedObject var m:Home
    let inWall:Bool
    var body:some View {
        Button{m.setDialog(.importPanel)}label:{
            HStack(spacing:6) {
                Glyph("plus",13)
                Text("导入音乐").font(.system(size:13,weight:.medium))
            }.frame(width:ShelfTools.importWidth,height:38).seaControl(19).fixedSize()
        }.help("导入音乐  ⌘O  ·  导入文件夹  ⇧⌘O")
            .disabled(m.importing).musicTarget(inWall ? "wall.import":"library.import")
    }
}

struct WallBookmark {
    let page,query,anchor:String
    let revision:Int
    let delta:CGPoint
    let zoom:CGFloat
}

struct WallPane:View {
    @ObservedObject var m:Home
    let narrow:Bool
    let smallHeader:Bool
    // Keep the outgoing view intact during a transition to the player.
    // Consulting Home.usingRow here could start a Metal wall for one frame.
    let row:Bool
    @FocusState private var searching:Bool
    private var ui:ListenState {m.listening}
    private var place:ListenSection {ui.page}
    var body:some View {
        let songs=m.playlistRows
        return VStack(spacing:0) {
            HStack(spacing:8) {
                DirectoryButton(m: m, compact: narrow)
                MusicHomeButton(m:m)
                Rectangle().fill(Color.tideLine).frame(width:1,height:20)
                chooseList(count:songs.count)
                Spacer(minLength:2)
                search
                Tool("scope","定位正在播放的歌",15){m.focusPlaying()}
                    .foregroundColor(.paperDim).musicTarget("wall.locate")
                ShelfTools.reserve(m)
            }.padding(.horizontal,smallHeader ? 14:20).frame(height:54)
            if m.importing {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(m.importText);Spacer()
                    Button("停止导入"){m.cancelImport()}
                }.font(.system(size:12)).padding(.horizontal,18).frame(height:30)
            }
            if songs.isEmpty {
                VStack(spacing:13) {
                    MusicCover(side:68,number:m.library.coverNumber(place.key))
                    Text(ui.query.isEmpty ? "还没有唱片":"没找到匹配的歌曲").font(.system(size:16,weight:.medium))
                    if ui.scope != .all {
                        Button("清除筛选"){m.scopeSongs(.all)}.foregroundColor(.lagoon)
                    } else if ui.query.isEmpty {
                        Button("导入音乐…"){m.setDialog(.importPanel)}.foregroundColor(.lagoon)
                    } else {
                        Button("搜索全部歌曲"){m.searchWholeLibrary()}.foregroundColor(.lagoon)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if row {
                CoverStrip(m:m,lines:songs).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                WallCanvas(m:m,lines:songs)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.onAppear {focusSearch()}.onChange(of:ui.search){_ in focusSearch()}
    }
    private func focusSearch() {
        if ui.search>0 {DispatchQueue.main.async {
            guard m.usingWall && m.listening.search>0 else {return}
            searching=true;m.listening.search=0
        }}
    }
    private func chooseList(count:Int)->some View {
        HStack(spacing:9) {
            if !narrow { MusicCover(side:36,number:m.library.coverNumber(place.key)) }
            VStack(alignment:.leading,spacing:3) {
                Menu {
                    Button("随机播放当前歌单"){m.playGroup(true)}.disabled(!m.playlistRows.contains{$0.canPlay})
                    if !row {
                        Menu("封面大小") {
                            Button("放大"){m.activeWall?.zoomStep(1)}
                            Button("缩小"){m.activeWall?.zoomStep(-1)}
                            Button("还原大小"){m.activeWall?.zoomStep(0)}
                        }
                    }
                    Divider()
                    if ui.scope != .all {
                        Button("清除「"+ui.scope.rawValue+"」筛选"){m.scopeSongs(.all)}
                        Divider()
                    }
                    ForEach([ListenSection.local,.likes,.recent,.queue,.catalog],id:\.key){page in choice(page)}
                    if !m.data.collection.lists.isEmpty {
                        Divider()
                        ForEach(m.data.collection.lists){list in choice(.list(list.id))}
                    }
                }label:{
                    HStack(spacing:6) {
                        Text(m.library.name(place)).lineLimit(1).truncationMode(.tail)
                            .font(.system(size:narrow ? 15:17,weight:.semibold)).foregroundColor(.paperInk)
                        Glyph("chevron.down",10).foregroundColor(.paperDim)
                        Spacer(minLength:0)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                Text("\(count) 首"+(ui.scope != .all ? "  ·  仅"+ui.scope.rawValue:(count>1 ? (row ? "  ·  左右挑选":"  ·  双指滑动"):""))).font(.system(size:11,weight:.medium))
                    .foregroundColor(.paperDim).monospacedDigit().lineLimit(1)
            }.frame(minWidth:82,maxWidth:narrow ? 166:225,alignment:.leading)
        }.help(row ? "选择歌单或随机播放，左右滑动挑歌":"选择歌单、随机播放或调整封面大小")
        .accessibilityHint(row ? "左右键挑歌，回车播放，右键管理歌曲。":"双指滑动，捏合缩放。点封面播放，右键管理歌曲。")
    }
    private func choice(_ page:ListenSection)->some View {
        Button((page==place ? "✓  ":"")+m.library.name(page)+"  ·  "+String(m.library.idList(page).count)){m.go(page)}
    }
    private var search:some View {
        HStack(spacing:7) {
            Glyph("magnifyingglass",12).foregroundColor(.paperDim)
            TextField("",text:Binding(get:{ui.query},set:m.searchWall)).textFieldStyle(.plain).focused($searching)
                .roomPrompt(narrow ? "搜索歌曲":"搜歌名、歌手或拼音",visible:ui.query.isEmpty)
                .font(.system(size:12.5))
                .onSubmit{if let first=m.playlistRows.first(where:{$0.canPlay}) {m.playLine(first);searching=false}}
            if !ui.query.isEmpty {
                Button {m.searchWall("")}label:{Glyph("xmark.circle.fill",13)}.foregroundColor(.paperDim)
            } else {Text("⌘F").font(.system(size:11)).foregroundColor(.paperDim)}
        }.padding(.horizontal,11).frame(width:narrow ? 134:194,height:38).seaControl(19,focused:searching)
    }
}

private struct WallCanvas:NSViewRepresentable {
    // The order need not change when the playhead, favourite state or
    // locate request changes. Those commands must still reach AppKit.
    @ObservedObject var m:Home
    let lines:[SongLine]
    func makeNSView(context:Context)->AlbumCanvas {
        let view=AlbumCanvas(m)
        m.activeWall=view
        return view
    }
    func updateNSView(_ view:AlbumCanvas,context:Context) {view.synchronize(lines)}
    static func dismantleNSView(_ view:AlbumCanvas,coordinator:()) {view.stop()}
}
