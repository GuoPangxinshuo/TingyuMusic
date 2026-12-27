import SwiftUI
import AppKit
import AVFoundation

// The artwork extends through the title bar. Leave the traffic lights to
// AppKit and let a drag on the otherwise empty strip move the main window.
struct MusicTitleStrip:NSViewRepresentable {
    final class Strip:NSView {
        override func mouseDown(with event:NSEvent) {
            guard let window=window,!window.styleMask.contains(.fullScreen) else {return}
            window.performDrag(with:event)
        }
    }
    func makeNSView(context:Context)->Strip {Strip(frame:.zero)}
    func updateNSView(_ view:Strip,context:Context) {}
}

struct MusicHomeButton:View {
    let m:Home
    var body:some View {
        Button {m.open(nil)} label:{
            HStack(spacing:4) {
                Glyph("chevron.left",12)
                Text("首页").font(.system(size:13,weight:.medium))
            }.padding(.horizontal,7).frame(height:30).fixedSize()
        }.accessibilityLabel("回到首页").help("回到首页").musicTarget("music.home")
    }
}

struct MusicPanel:View {
    @ObservedObject var m:Home
    let space:CGSize
    static let top:CGFloat=24
    static func deckHeight(_ height:CGFloat)->CGFloat {height<574 ? 79:90}
    var width:CGFloat {space.width}
    var height:CGFloat {space.height}
    var side:CGFloat {width<850 ? 173:(width<960 ? 184:203)}
    var compact:Bool {height<574}
    @State private var photo:ScenePhoto?
    @State private var shelfPhoto:ScenePhoto?
    @State private var bay:SceneryGlass?
    @State private var studio:ScenePhoto?
    private var studioArtwork:String? {
        guard player,m.listening.studio else {return nil}
        let id=m.currentTrack.id
        return id+"|"+String(m.artworkVersions[id] ?? 0)
    }
    private var pointOfView:SceneryGlass? {
        if !player {return shelfPhoto?.glass}
        if m.listening.studio {return studio?.glass}
        return m.scenery.scene == .bay ? bay:photo?.glass
    }
    private var bayIndex:Int? {
        guard player,!m.listening.studio,m.scenery.scene == .bay else {return nil}
        return RecordArt.bay(RecordArt.number(m.currentTrack.id))
    }
    private var sceneryRequest:SceneRequest? {
        guard player,!m.listening.studio else {return nil}
        return m.scenery.request(m.scenery.scene,folder:m.folder)
    }
    var player:Bool {
        m.listening.showingPlayer && (m.library.rows[m.currentTrack.id]?.canPlay==true ||
            (m.listening.studio && m.listening.studioPage == .history))
    }
    var body:some View {
        ZStack {
            // A stable opaque base also protects the edges while the sleeve
            // fades in and out. Only the content above the transport moves.
            Color.paper
            if !player,let backdrop=shelfPhoto {
                Image(decorative:backdrop.image,scale:1).resizable().interpolation(.medium)
                    .frame(width:width,height:height).allowsHitTesting(false).accessibilityHidden(true)
            }
            if player && m.listening.studio {StudioBackdrop(photo:studio).transition(.opacity)}
            else if player {
                PlayerScenery(photo:photo,style:m.scenery,seed:m.currentTrack.id,
                              gallery:m.listening.choosingScene,panorama:m.listening.panorama || m.immersiveMusic,
                              low:m.quietGraphics,immersive:m.immersiveMusic,controls:m.fullControls,playing:m.playing && !m.opening && m.liveGraphics)
                    .transition(.opacity)
            }
            VStack(spacing:0) {
                ZStack {
                    if m.immersiveMusic {
                        if m.data.extras.cinema {CinemaLyrics(m:m).transition(.opacity)}
                        if m.fullControls {
                            VStack(spacing:0) {
                                HStack(spacing:12) {
                                    Spacer(minLength:0)
                                    HStack(spacing:8) {
                                        SceneryMotionButton(m:m)
                                        CinemaButton(m:m)
                                        SceneryButton(m:m)
                                        PlayerFullButton(m:m)
                                    }.floatingTools()
                                }.padding(.horizontal,24).padding(.top,28)
                                Spacer(minLength:0)
                            }.foregroundColor(.waterText).transition(.opacity)
                        }
                    } else if player && m.listening.studio {
                        SoundStudio(m:m,compact:compact)
                            .padding(.top,Self.top)
                            .transition(.opacity.combined(with:.offset(y:12)))
                    } else if player {
                        NowPlaying(m:m,compact:compact)
                            .padding(.top,Self.top)
                            .transition(.opacity.combined(with:.offset(y:22)))
                    } else if m.usingWall {
                        WallPane(m:m,narrow:width<970,smallHeader:width<850,row:m.usingRow).paperTheme(.dark)
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                            .padding(.top,Self.top)
                            .transition(.opacity)
                    } else {
                        HStack(spacing:0) {
                            if !m.sidebarPresented {
                                MusicRail(m:m,narrow:width<850).frame(width:side)
                                Rectangle().fill(Color.tideLine).frame(width:1)
                            }
                            MusicBrowser(m:m,compact:compact,narrow:width<850).frame(maxWidth:.infinity,maxHeight:.infinity)
                        }.paperTheme().transition(.opacity)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
                .overlay(alignment:.topTrailing) {
                    if !player {
                        ShelfTools(m:m).paperTheme(.dark).padding(.trailing,width<850 ? 14:20)
                            .padding(.top,Self.top+8).transition(.opacity)
                    }
                }
                if !m.immersiveMusic || m.fullControls {
                    MusicTransport(m:m,narrow:width<900)
                        .padding(.horizontal,compact ? 12:16).padding(.vertical,compact ? 5:7)
                        .frame(height:Self.deckHeight(height)).transition(.opacity)
                }
            }
            .opacity(m.listening.dialog==nil ? 1:0)
            .allowsHitTesting(m.listening.dialog==nil)
            .accessibilityHidden(m.listening.dialog != nil)
            #if TEST_ROOM
            .opacity(m.qaBackgroundOnly ? 0:1)
            #endif
            if let dialog=m.listening.dialog {
                Color(0x071624).opacity(0.59).contentShape(Rectangle()).onTapGesture{m.setDialog(nil)}
                MusicPop(m:m,dialog:dialog,height:height-Self.top).id(String(describing:dialog))
                    .transition(.opacity)
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .overlay(alignment:.top) {
            if !m.immersiveMusic {
                MusicTitleStrip().frame(height:Self.top).padding(.leading,80).accessibilityHidden(true)
            }
        }
        .musicTarget("music.page")
        .onChange(of:m.listening.showingPlayer){ show in
            if !show && m.immersiveRequested {m.endLandscape?()}
        }
        .onDisappear {if m.immersiveRequested {m.endLandscape?()}}
        .environment(\.sceneryGlass,pointOfView)
        .task(id:player) {
            guard !player,shelfPhoto==nil else {return}
            let scene=await SceneryStore.shared.shelfScene()
            if !Task.isCancelled {shelfPhoto=scene}
        }
        .task(id:bayIndex) {
            guard let i=bayIndex else {bay=nil;return}
            let glass=await SceneryStore.shared.bayGlass(i)
            if !Task.isCancelled {bay=glass}
        }
        .task(id:sceneryRequest) {
            guard let job=sceneryRequest else {photo=nil;return}
            if photo?.key==job.key {return}
            if photo != nil {
                // Skip intermediate full-size loads when holding an arrow key.
                do {try await Task.sleep(nanoseconds:45_000_000)} catch {return}
            }
            let next=await SceneryStore.shared.photo(job)
            guard !Task.isCancelled,job==sceneryRequest else {return}
            guard let next=next else {m.missingScene(job);return}
            m.changeMusicView(photo==nil ? 0.18:0.35){photo=next}
        }
        .task(id:studioArtwork) {
            guard let key=studioArtwork else {studio=nil;return}
            let id=m.currentTrack.id
            let art=await m.notesFor(id).cover(side:52)
            guard !Task.isCancelled,m.currentTrack.id==id else {return}
            let picture=art?.cgImage(forProposedRect:nil,context:nil,hints:nil) ?? RecordArt.sleeves[RecordArt.number(id)]
            let scene=await SceneryStore.shared.studioScene(AlbumLight.sample(picture))
            if !Task.isCancelled,key==studioArtwork {studio=scene}
        }
        .task(id:m.importing ? nil:ObjectIdentifier(m.library)) {
            guard !m.importing,!m.library.spellingReady else {return}
            let index=m.library
            let spelling=await SongSpelling.build(index.rows,bins:index.bins)
            guard !Task.isCancelled,index===m.libraryIndex else {return}
            index.acceptSpelling(spelling)
            if !m.listening.query.isEmpty || m.listening.dialog != nil {m.objectWillChange.send()}
        }
        .contentShape(Rectangle())
    }
}
struct MusicRail:View {
    @ObservedObject var m:Home
    let narrow:Bool
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:3) {
                if !m.sidebarPresented {
                    DirectoryButton(m: m, compact: true)
                    Rectangle().fill(Color.tideLine).frame(width:1,height:18)
                }
                MusicHomeButton(m:m)
                Spacer(minLength:0)
                Tool("info.circle","音乐库概况与导出清单",14){m.setDialog(.inventory)}
                    .foregroundColor(.paperDim).musicTarget("library.info")
            }.padding(.horizontal,narrow ? 4:7).frame(height:narrow ? 48:54)
                .padding(.top,MusicPanel.top)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators:false) {
                    VStack(alignment:.leading,spacing:3) {
                        item(.local,"as.library")
                        item(.likes,"as.liked")
                        item(.catalog,"as.stack")
                        Group {
                            item(.recent,"clock")
                            item(.queue,"as.queue")
                            loungeEntry
                            history
                        }
                        if !m.data.collection.deleted.isEmpty {item(.trash,"trash")}
                        head("我的歌单",add:true)
                        let sheets=m.data.collection.lists
                        let mine=sheets.filter{$0.source==nil}
                        if mine.isEmpty {
                            ListAction {m.setDialog(.newList([]))} label:{
                                HStack(spacing:7){Glyph("plus.circle",13);Text("新建歌单").font(.system(size:13))}
                                    .frame(maxWidth:.infinity,alignment:.leading).padding(.leading,11).frame(height:32).contentShape(Rectangle())
                            }.foregroundColor(.paperDim)
                        }
                        ForEach(mine){list in item(.list(list.id),"")}
                        let online=sheets.filter{$0.source != nil}
                        if !online.isEmpty {
                            head("网易云歌单",add:false)
                            ForEach(online){list in item(.list(list.id),"")}
                        }
                    }.padding(.horizontal,9).padding(.bottom,13)
                }.task(id:m.listening.page.key){
                    let key=m.listening.page.key
                    await Task.yield()
                    guard !Task.isCancelled,key==m.listening.page.key else {return}
                    proxy.scrollTo(key)
                }
            }
        }.frame(maxHeight:.infinity,alignment:.top)
            .foregroundColor(.paperInk)
            .shadow(color:solid ? .clear:.black.opacity(0.95),radius:1.2,y:0.7)
            .background {
                if solid {Color.paper}
                else {
                    // One continuous shade for the sidebar keeps the white labels
                    // readable across clouds and birds as the playlists scroll.
                    LinearGradient(colors:[Color(0x061c31).opacity(0.10),Color(0x061c31).opacity(0.55),
                                           Color(0x061c31).opacity(0.48),Color(0x061c31).opacity(0.22)],
                                   startPoint:.top,endPoint:.bottom)
                }
            }
            .environment(\.colorScheme,.dark)
    }
    private var loungeEntry:some View {
        ListAction {m.showLounge()} label:{
            HStack(spacing:narrow ? 6:8) {
                Glyph("headphones",16).foregroundColor(.paperDim).frame(width:23)
                Text("听歌室").font(.system(size:narrow ? 12.5:13.5)).lineLimit(1)
                Spacer(minLength:0)
                Text("⌘8").font(.system(size:11,weight:.medium)).foregroundColor(.paperDim)
            }.foregroundColor(.paperInk).padding(.horizontal,8).frame(maxWidth:.infinity)
                .frame(height:narrow ? 32:36).contentShape(Rectangle())
        }.help("私人电台、听歌日历、调音台与桌面歌词  ⌘8").musicTarget("rail.lounge")
    }
    private var history:some View {
        ListAction {m.showStudio(.history)} label:{
            HStack(spacing:narrow ? 6:8) {
                Glyph("as.history",16).foregroundColor(.paperDim).frame(width:23)
                Text("听歌记录").font(.system(size:narrow ? 12.5:13.5)).lineLimit(1)
                Spacer(minLength:0)
                Text("⌘7").font(.system(size:11,weight:.medium)).foregroundColor(Color.paperDim)
            }.foregroundColor(.paperInk).padding(.horizontal,8).frame(maxWidth:.infinity)
                .frame(height:narrow ? 32:36).contentShape(Rectangle())
        }.help("听歌时长与歌曲排行  ⌘7").musicTarget("rail.history")
    }
    func head(_ title:String,add:Bool)->some View {
        HStack(spacing:0) {
            Text(title).font(.system(size:11.5,weight:.medium)).foregroundColor(Color.paperDim)
            Spacer()
            if add {ListTool("plus","新建一个歌单",12){m.setDialog(.newList([]))}.foregroundColor(.paperDim)}
        }.padding(.leading,11).padding(.trailing,3).frame(height:29).padding(.top,7)
    }
    func item(_ place:ListenSection,_ glyph:String,fromSidebar:Bool=false)->some View {
        func revealList() {
            if fromSidebar {
                m.scene?.window?.makeFirstResponder(nil)
                m.directorySearch.endSearch()
                if m.panel != .music || m.lounge != nil {m.open(.music)}
                if m.listening.showingPlayer {m.showPlayer(false)}
            }
        }
        func present(_ dialog:MusicDialog) {
            revealList()
            m.setDialog(dialog)
        }
        let active=m.listening.page==place && (!fromSidebar || (m.panel == .music && m.lounge == nil && !m.listening.showingPlayer))
        let count=m.library.idList(place).count
        let name=m.library.name(place)
        return ListAction{
            revealList()
            if fromSidebar {m.directorySearch.expanded = .playlists}
            m.go(place)
        }label:{
            HStack(spacing:narrow ? 6:8) {
                if glyph.isEmpty { MusicCover(side:25,number:m.library.coverNumber(place.key)) }
                else {Glyph(glyph,16).foregroundColor(place == .likes ? Color(0xffadac):(active ? .lagoon:.paperDim)).frame(width:23)}
                Text(name).font(.system(size:narrow ? 12.5:13.5,weight:active ? .semibold:.regular)).lineLimit(1)
                    .truncationMode(.tail).minimumScaleFactor(glyph.isEmpty ? 1:0.89)
                Spacer(minLength:0)
                Text("\(count)").font(.system(size:11,weight:.medium)).monospacedDigit().fixedSize().foregroundColor(active ? .lagoon:.paperDim)
            }
            .foregroundColor(active ? .lagoon:.paperInk)
            .padding(.horizontal,8).frame(maxWidth:.infinity).frame(height:narrow ? 32:36)
            .background {
                if active {
                    RoundedRectangle(cornerRadius:10,style:.continuous)
                        .fill(Color.lagoon.opacity(0.11))
                        .overlay(RoundedRectangle(cornerRadius:10,style:.continuous)
                            .strokeBorder(Color.white.opacity(0.12),lineWidth:0.8))
                        .overlay(alignment:.leading){Capsule().fill(Color.lagoon).frame(width:2,height:16).padding(.leading,1)}
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }.id(place.key).help(name+" · \(count) 首")
            .contextMenu {
                if case .list(let key)=place {
                    Button("添加歌曲…"){present(.addSongs(key))}
                    Button("更换歌单封面…"){present(.artwork(key))}
                    Button("重命名…"){present(.rename(key))}
                    Button("导出歌单…"){m.exportPlaylist(place)}
                    if let linked=m.library.lists[key]?.source {Button("在网易云查看原歌单"){m.openNetEasePage(linked,playlist:true)}}
                    Divider()
                    Button("删除此歌单…",role:.destructive){present(.deleteList(key))}
                } else {
                    Button("更换封面…"){present(.artwork(place.key))}
                }
            }
            .modifier(PlaylistDrop(m:m,page:place))
            .musicTarget("rail."+place.key)
    }
}

private struct MusicBrowser:View {
    @ObservedObject var m:Home
    let compact:Bool
    let narrow:Bool
    @FocusState private var focusedPage:String?
    private var ui:ListenState {m.listening}
    private var place:ListenSection {ui.page}
    private var isBin:Bool {place == .trash}
    var body:some View {
        let rows=m.playlistRows
        let availability=rows.reduce(0){ $0+($1.canPlay ? 1:0) }
        return VStack(alignment:.leading,spacing:0) {
            VStack(spacing:0) {
                tools.paperTheme(.dark)
                if m.importing {importStatus}
                if ui.selecting {selectionBar}
                else {banner(availability)}
            }.padding(.top,MusicPanel.top)

            SongHeader(m:m)
            if rows.isEmpty {emptyState.background(Color.paper)}
            else {
                SongTable(m:m,lines:rows,compact:compact)
                    .frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.paper)
                    .overlay(alignment:.bottom) {
                        LinearGradient(colors:[.clear,Color.paper.opacity(0.82)],startPoint:.top,endPoint:.bottom)
                            .frame(height:9).allowsHitTesting(false)
                    }
            }
        }.onChange(of:ui.search){_ in focusQueryIfNeeded()}
            .onAppear{focusQueryIfNeeded()}
    }
    private func focusQueryIfNeeded() {
        guard ui.search>0 else {return}
        DispatchQueue.main.async {
            guard m.listening.search>0,m.listening.dialog==nil else {return}
            focusedPage=m.listening.page.key
            m.listening.search=0
        }
    }
    var tools:some View {
        HStack(spacing:8) {
            if m.sidebarPresented {
                Tool("info.circle","音乐库概况与导出清单",15){m.setDialog(.inventory)}
                    .musicTarget("library.info")
            }
            HStack(spacing:8) {
                Glyph("magnifyingglass",13).foregroundColor(.paperDim)
                TextField("",text:Binding(get:{ui.query},set:{value in
                    var u=ui;u.query=String(value.prefix(160));u.marked=[];u.location=nil;m.listening=u
                })).textFieldStyle(.plain).focused($focusedPage,equals:place.key).id(place.key+"-search")
                    .roomPrompt(narrow ? "搜索歌曲或歌手":"搜歌名、歌手或拼音",visible:ui.query.isEmpty)
                    .help("也能搜专辑和拼音首字母，用空格分隔关键词")
                    .font(.system(size:13)).onSubmit{if let song=m.playlistRows.first(where:{$0.canPlay}) {m.playLine(song)}}
                if !ui.query.isEmpty {
                    Button{m.listening.query=""}label:{Glyph("xmark.circle.fill",13)}.foregroundColor(.paperDim)
                } else {Text("⌘F").font(.system(size:11)).foregroundColor(.paperDim)}
            }.padding(.horizontal,11).frame(minWidth:143,maxWidth:narrow ? 220:280).frame(height:38)
                .seaControl(19,focused:focusedPage==place.key)
            Spacer(minLength:4)
            if m.importSummary.hasResults && !m.importing {
                if m.importSummary.onlinePending>0 {
                    Button{m.setDialog(.report)}label:{
                        HStack(spacing:4) {ProgressView().controlSize(.mini);Text(String(m.importSummary.onlinePending)).monospacedDigit()}
                    }.help("正在匹配封面和歌词，点按查看").musicTarget("lookup.progress")
                } else {
                    Tool("list.clipboard","上次导入结果",13){m.setDialog(.report)}.foregroundColor(.paperDim)
                }
            }
            ShelfTools.reserve(m)
        }.padding(.horizontal,narrow ? 14:20).frame(height:54)
    }
    var importStatus:some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(m.importText).lineLimit(1)
            Spacer()
            Button("停止导入"){m.cancelImport()}
        }.font(.system(size:12)).foregroundColor(.lagoon).padding(.horizontal,20)
            .frame(height:30).background(Color.lagoon.opacity(0.07))
    }
    func description(_ count:Int)->String {
        let ids=m.library.idList(place)
        if !ui.query.isEmpty {return "找到 \(m.playlistRows.count) 首 · 当前列表"}

        if place == .trash {return "只影响本地副本，可恢复到音乐库"}
        let expected=m.library.lists[place.key]?.expected ?? 0
        let partial=m.library.lists[place.key]?.partial==true && m.library.lists[place.key]?.downloadedCount==ids.count
        if count==ids.count && !partial {
            let sec=ids.reduce(0.0){$0+(m.library.rows[$1]?.seconds ?? 0)}
            let length=Int(sec/60)
            if ids.isEmpty {return "还没有添加歌曲"}
            let text=length>=60 ? "\(length/60) 小时 \(length%60) 分":"\(length) 分钟"
            return (place == .likes ? "\(count) 首本地可播  ·  ":"\(count) 首  ·  ")+text
        }
        return (partial ? "已收录 \(ids.count)/\(expected) 首":"\(ids.count) 首")+"  ·  本地可播 \(count) 首"
    }
    var filters:some View {
        let total=m.library.count(place,.all)
        let expected=m.library.lists[place.key]?.expected ?? 0
        let partial=m.library.lists[place.key]?.partial==true && m.library.lists[place.key]?.downloadedCount==total
        return HStack(spacing:narrow ? 6:9) {
            ForEach(SongScope.allCases,id:\.self){scope in
                let count=m.library.count(place,scope)
                let active=scope==ui.scope
                if count>0 || active {
                    let label=scope == .all && partial ? "已读 \(count)/\(expected)":scope.rawValue+" \(count)"
                    Button{m.scopeSongs(scope)}label:{
                        Text(label).lineLimit(1).font(.system(size:narrow ? 11.5:12.5,weight:active ? .semibold:.medium))
                            .foregroundColor(active ? Color.lagoon:Color.paperDim).minimumScaleFactor(0.84).frame(height:20)
                            .overlay(alignment:.bottom){if active {Capsule().fill(Color.lagoon).frame(height:2)}}
                    }.musicTarget("scope."+scope.rawValue)
                    .help(scope == .all && partial ? "本机仅保存了部分曲目，更新网易云本地音乐可以补齐已载入的歌名":scope.help)
                }
            }
        }
    }
    func banner(_ count:Int)->some View {
        let size:CGFloat=compact ? 58:70
        let showPlay = !isBin && (count>0 || place == .local || m.library.idList(place).isEmpty)
        return HStack(spacing:narrow ? 11:15) {
            Button{m.setDialog(.artwork(place.key))}label:{
                ZStack(alignment:.leading) {
                    GlassRecord().frame(width:size*0.95,height:size*0.95).offset(x:size*0.34)
                    MusicCover(side:size,number:m.library.coverNumber(place.key))
                }.frame(width:size*1.30,height:size,alignment:.leading)
            }.help("更换歌单封面").accessibilityLabel("更换歌单封面").musicTarget("library.art")
            VStack(alignment:.leading,spacing:6) {
                Text(m.library.name(place)).font(.system(size:compact ? 20:23,weight:.bold)).lineLimit(1).minimumScaleFactor(0.82)
                    .foregroundColor(Color.paperInk)
                    .help(m.library.name(place))
                    .layoutPriority(0.5)
                if !isBin && m.library.count(place,.all)>m.library.count(place,.room) && ui.query.isEmpty {
                    filters
                } else {
                    HStack(spacing:5) {
                        if place == .likes && ui.query.isEmpty && count>0 {
                            Glyph("checkmark.circle.fill",12).foregroundColor(Color.lagoon)
                                .help("整张歌单都能在本机播放")
                        }
                        Text(description(count)).font(.system(size:12.5,weight:.medium)).foregroundColor(Color.paperDim).lineLimit(1).minimumScaleFactor(0.84)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading)

            HStack(spacing:narrow ? 4:7) {
                if showPlay {
                    if count==0 && place != .local && place != .recent && place != .queue && place != .catalog {
                        Button{m.setDialog(.addSongs(place.key))}label:{action("添加歌曲","plus")}
                    } else {
                        let mixed=count>0 && count<m.playlistRows.count
                        Button{focusedPage=nil;m.playGroup()}label:{action(mixed ? "播放 \(count) 首":(ui.query.isEmpty ? "播放全部":"播放结果"),"play.fill")}
                            .musicTarget("library.play").disabled(count==0).help(mixed ? "连续播放有本机音频的歌曲":"播放当前列表")
                        Tool("as.mix","随机播放",16){m.playGroup(true)}.skyButton().disabled(count<1)
                    }
                }
                if isBin {
                    Button{m.restoreSongs(m.playlistRows.map(\.id))}label:{action("全部恢复","arrow.uturn.backward")}
                }
                Tool("checklist","批量选择",15){m.listening.selecting=true}.skyButton().musicTarget("library.select")
                listMenu
            }
        }.padding(.horizontal,narrow ? 15:22).frame(height:compact ? 83:100)
    }
    func action(_ label:String,_ symbol:String)->some View {
        HStack(spacing:6){Glyph(symbol,12);Text(label).font(.system(size:13,weight:.semibold))}
            .padding(.horizontal,narrow ? 11:14).frame(height:33)
            .background(Capsule().fill(Color.lagoon))
            .foregroundColor(.white)
    }
    var listMenu:some View {
        Menu {
            Button("更换歌单封面…"){m.setDialog(.artwork(place.key))}
            if case .list(let id)=place {
                Button("添加歌曲…"){m.setDialog(.addSongs(id))}
                Button("重命名歌单…"){m.setDialog(.rename(id))}
                if let cloud=m.library.lists[id]?.source {Button("在网易云查看原歌单"){m.openNetEasePage(cloud,playlist:true)}}
                Divider()
            }
            if place == .likes {Button("添加喜欢的歌曲…"){m.setDialog(.addSongs("likes"))}}
            if isBin && m.data.collection.deleted.contains(where:{$0.file != nil}) {
                Button("将已删除的导入副本移到废纸篓…",role:.destructive){m.setDialog(.recycle(m.playlistRows.map(\.id)))}
                Divider()
            }
            if place == .recent {Button("清空播放记录…"){m.setDialog(.clearHistory)}}
            if !isBin {
                Button("导出歌单…"){m.exportPlaylist(place)}
                if place != .local {Button(ui.scope == .room ? "显示所有歌曲":"只看本地可播"){m.scopeSongs(ui.scope == .room ? .all:.room)}}
                Divider()
            }
            ForEach(SongOrder.allCases,id:\.self){mode in
                Button((mode==ui.order ? "✓  ":"") + mode.rawValue){m.selectOrdering(mode)}
            }
            if case .list(let id)=place {
                Divider()
                Button("删除此歌单…",role:.destructive){m.setDialog(.deleteList(id))}
            }
        } label:{
            Glyph("ellipsis",16).frame(width:31,height:30).foregroundColor(.paperInk)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width:33,height:33).skyButton()
            .help("歌单管理与排序")
    }

    var selectionBar:some View {
        let selected=ui.marked.count
        let total=m.playlistRows.count
        let all=selected==total && total>0
        return VStack(alignment:.leading,spacing:compact ? 7:10) {
            HStack(spacing:10) {
                Text(m.library.name(place)).font(.system(size:compact ? 16:18,weight:.semibold)).lineLimit(1)
                Text("已选 \(selected) / \(total) 首").font(.system(size:12.5,weight:.medium)).monospacedDigit()
                    .foregroundColor(.lagoon).fixedSize()
                Spacer(minLength:1)
            }
            HStack(spacing:9) {
                Button{m.listening.marked=all ? []:Set(m.playlistRows.map(\.id))}label:{
                    HStack(spacing:7){
                        Glyph(all ? "checkmark.circle.fill":(selected>0 ? "minus.circle.fill":"circle"),15)
                        Text(all ? "取消全选":"全选")
                    }.padding(.horizontal,10).frame(height:31).skyButton(9)
                }.foregroundColor(.lagoon).disabled(total==0)
                Spacer(minLength:1)
                if isBin {
                    chip("恢复"){m.restoreSongs(m.chosenSongs)}.disabled(selected==0)
                    chip("移到废纸篓"){m.setDialog(.recycle(m.chosenSongs))}
                        .disabled(!m.data.collection.deleted.contains{$0.file != nil && ui.marked.contains($0.id)})
                } else {
                    chip("加入歌单"){m.setDialog(.addTo(m.chosenSongs))}.disabled(selected==0).musicTarget("library.add")
                    if place != .catalog {
                        chip(place == .local ? "删除歌曲":"移出列表"){m.requestRemove(m.chosenSongs)}.disabled(selected==0)
                    }
                    if place != .local && (place == .catalog || !narrow) {
                        chip("从库删除"){m.setDialog(.deleteSongs(m.chosenSongs))}.disabled(selected==0)
                    }
                }
                chip("取消"){m.clearSelection()}
            }.font(.system(size:13,weight:.medium))
        }.padding(.horizontal,16).frame(height:compact ? 83:100)
    }
    func chip(_ title:String,_ action:@escaping ()->Void)->some View {
        Button(action:action){Text(title).padding(.horizontal,12).frame(height:31).skyButton(9)}
    }
    var emptyState:some View {
        VStack(spacing:10) {
            Glyph(!ui.query.isEmpty ? "magnifyingglass":"music.note",23).foregroundColor(.lagoon)
            Text(emptyMessage).font(.system(size:15,weight:.medium))
            if !ui.query.isEmpty {
                HStack(spacing:9) {
                    if place != .catalog || ui.scope != .all {chip("在全部歌曲中搜索"){m.searchWholeLibrary()}}
                    chip("清空搜索"){m.listening.query=""}
                }
            }
            else if ui.scope != .all {chip("显示全部"){m.scopeSongs(.all)}}
            else if case .list(let id)=place {chip("从音乐库选择"){m.setDialog(.addSongs(id))}}
            else if place == .local {chip("导入音乐"){m.setDialog(.importPanel)}}
            else if place == .likes {Text("点歌曲旁边的爱心，收进这里。").foregroundColor(.paperDim)}
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    var emptyMessage:String {
        if !ui.query.isEmpty {return "没有找到匹配的歌曲"}
        if ui.scope != .all {return "这个分类里还没有歌曲"}
        switch place {
        case .recent:return "最近听过的歌曲会出现在这里"
        case .catalog:return "音乐库还是空的"
        case .trash:return "最近删除是空的"
        case .likes:return "还没有喜欢的歌曲"
        default:return "这里还没有歌曲"
        }
    }
}

// Keep the pointer timestamp local to this narrow strip. Previewing on
// hover must never make a seek request or re-evaluate the whole catalog.
private struct MusicTimeline:View {
    let duration:Double
    let position:Double
    let rate:Double
    let seek:(Double)->Void
    @State private var scratch:Double?
    @State private var scrubbing=false
    @State private var preview:Int?
    var body:some View {
        HStack(spacing:4) {
            let emphasis=preview != nil || scrubbing
            Text(DayKey.timer(preview ?? Int(scratch ?? position))).frame(width:43,height:18)
                .foregroundColor(emphasis ? .waterLight:.waterSoft)
                .background(Capsule().fill(Color.white.opacity(emphasis ? 0.12:0)))
            AmberSlider("播放进度",value:Binding(get:{scratch ?? position},set:{value in
                if scrubbing {scratch=value} else {seek(value)}
            }),in:0...duration,playRate:scrubbing ? 0:rate,preview:{second in preview=second},onEditingChanged:{on in
                scrubbing=on
                if !on,let target=scratch {scratch=nil;seek(target)}
            })
                .frame(maxWidth:.infinity).frame(height:18)
                .accessibilityValue(DayKey.timer(Int(scratch ?? position))+" / "+DayKey.timer(Int(duration)))
            Text(DayKey.timer(Int(duration))).frame(width:43)
        }.font(.system(size:11,weight:.medium)).monospacedDigit().foregroundColor(.waterSoft)
    }
}

private struct MusicTransport:View {
    @ObservedObject var m:Home
    let narrow:Bool
    var mode:String {m.data.repeatOne ? "as.one":(m.data.collection.shuffle ? "as.mix":"as.repeat")}
    var modeHint:String {m.data.repeatOne ? "单曲循环":(m.data.collection.shuffle ? "随机播放":"列表循环")}
    private var width:CGFloat {narrow ? 184:216}
    private var showing:Bool {m.library.rows[m.currentTrack.id]?.canPlay==true}

    var body:some View {
        let radius:CGFloat=narrow ? 32:36
        return HStack(spacing:narrow ? 16:20) {
            identity.frame(width:width,alignment:.leading)
            VStack(spacing:2) {
                controls.frame(height:narrow ? 38:42)
                MusicTimeline(duration:max(1,m.soundDuration),position:m.soundPosition,
                              rate:m.quietGraphics ? 0:m.visualRate,seek:m.seek)
                    .disabled(!showing || m.listening.dialog != nil)
                    .id(m.currentTrack.id)
            }.frame(maxWidth:.infinity)
            utilities.frame(width:width)
        }.foregroundColor(.waterText).accentColor(.waterLight)
            .padding(.horizontal,narrow ? 16:20).frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(DeckGlass(radius:radius))
            .modifier(LensResponse(radius:radius))
            .buttonStyle(DeckTap())
    }

    private var identity:some View {
        HStack(spacing:narrow ? 8:12) {
            if showing {
                Button{m.showPlayer(!m.listening.showingPlayer)}label:{
                    Sleeve(notes:m.notesFor(m.currentTrack.id),side:narrow ? 40:48)
                }.help(m.listening.showingPlayer ? ("回到"+m.shelfName+"  ⌘Y"):"正在播放与歌词  ⌘Y")
                    .accessibilityLabel(m.listening.showingPlayer ? "返回曲库":"打开正在播放")
                    .musicTarget("transport.cover")
                VStack(alignment:.leading,spacing:4) {
                    Button {m.focusPlaying()} label:{
                        Text(m.currentTrack.title).font(.system(size:14,weight:.medium)).lineLimit(1)
                    }.help(m.currentTrack.title+" · 定位当前歌曲")
                    if m.opening {
                        Text("正在读取 FLAC…").font(.system(size:12)).foregroundColor(.waterLight)
                    } else {
                        ArtistLink(m:m,name:m.currentTrack.artist).font(.system(size:12)).foregroundColor(.waterSoft).lineLimit(1)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).frame(height:44)
                let liked=m.library.liked.contains(m.currentTrack.id)
                TideHeart(liked:liked,side:16,idle:.waterSoft,tint:Color(0xffb6b0),quiet:m.quietGraphics,
                          title:liked ? "取消喜欢  ⇧⌘L":"喜欢这首歌  ⇧⌘L") {m.toggleLike(m.currentTrack.id)}
                    .id(m.currentTrack.id).transition(.identity).musicTarget("transport.like")
            } else {
                Text("没有选择歌曲").foregroundColor(.waterSoft)
            }
        }
    }

    private var controls:some View {
        HStack(spacing:narrow ? 12:16) {
            if m.phrase != nil {
                Button{m.clearPhrase()}label:{
                    Text(m.activePhrase == nil ? "A·":"AB")
                        .font(.system(size:12,weight:.semibold)).foregroundColor(.waterLight)
                        .frame(width:33,height:32)
                }.help("取消标记或片段循环").musicTarget("transport.clearLoop")
            } else {
                Tool(mode,modeHint+" · 点按切换",16){m.toggleMode()}.musicTarget("transport.mode")
                    .foregroundColor(m.data.repeatOne || m.data.collection.shuffle ? .waterLight:.waterSoft)
            }
            Tool("backward.end.fill","上一首  ←  或  ⌘[",18){m.skip(-1)}.musicTarget("transport.previous")
            LiquidPlay(m:m,compact:narrow).musicTarget("transport.play")
            Tool("forward.end.fill","下一首  →  或  ⌘]",18){m.skip(1)}.musicTarget("transport.next")
            sleepOptions
        }
    }

    private var utilities:some View {
        let percent=Int((m.data.volume*100).rounded())
        return HStack(spacing:narrow ? 4:6) {
            Button{
                if m.listening.studio && m.listening.studioPage == .meter {m.closeStudio()}
                else {m.showStudio()}
            }label:{
                Glyph("as.meter",17).frame(width:34,height:34)
                    .foregroundColor(m.listening.studio ? .waterLight:.waterSoft)
            }.help("声谱台  ⌘U").accessibilityLabel("声谱台")
             .musicTarget("transport.studio")
             .contextMenu {
                 Button("打开声谱台"){m.showStudio()}
                 Button("恢复原速  ⌘0"){m.setSpeed(1)}.disabled(m.playbackRate==1)
             }
            Tool(m.data.isMuted || m.data.volume==0 ? "as.mute":"as.volume",
                 m.data.isMuted ? "取消静音  M":"静音  M",16){m.toggleMute()}
                .foregroundColor(m.data.isMuted ? .waterLight:.waterSoft).musicTarget("transport.mute")
            AmberSlider("唱片音量",value:$m.data.volume,in:0...1,volume:true)
                .frame(maxWidth:.infinity).frame(height:20)
                .accessibilityLabel("唱片音量").help("音量 \(percent)%　↑ 提高　↓ 降低")
            if !narrow {
                Text("\(percent)%").frame(width:36).font(.system(size:11))
                    .monospacedDigit().foregroundColor(.waterSoft)
            }
            Tool("as.queue","查看播放队列  ⇧⌘Y",16){m.go(.queue,locate:m.currentTrack.id)}
                .foregroundColor(m.listening.page == .queue ? .waterLight:.waterSoft).musicTarget("transport.queue")
        }
    }

    var sleepOptions:some View {
        Menu {
            if let until=m.musicDeadline {Button("取消 \(DayKey.clock(until)) 暂停"){m.musicDeadline=nil};Divider()}
            ForEach([15,30,45,60],id:\.self){n in
                Button("\(n) 分钟后暂停"){m.musicDeadline=Date().addingTimeInterval(Double(60*n));m.toast("\(n) 分钟后暂停播放")}
            }
        }label:{
            // Ventura converts a Menu label to an NSMenuItem. A custom
            // SwiftUI Path there disappears, so draw it over the hit area.
            Text(verbatim:"　")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width:33,height:32)
            .overlay {
                Glyph("as.sleep",16)
                    .foregroundColor(m.musicDeadline != nil ? .waterLight:.waterSoft)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .accessibilityLabel("定时暂停音乐")
            .help(m.musicDeadline.map{DayKey.clock($0)+" 暂停"} ?? "定时暂停音乐")
            .musicTarget("transport.sleep")
    }
}
