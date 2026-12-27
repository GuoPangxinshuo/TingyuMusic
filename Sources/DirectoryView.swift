import SwiftUI

struct DirectoryButton: View {
    @ObservedObject var m: Home
    var compact = false

    var body: some View {
        if !m.sidebarPresented && !m.immersiveRequested {
            Button(action: m.toggleDirectory) {
                HStack(spacing: 6) {
                    Glyph("sidebar.left", 15)
                    if !compact {Text("功能列表").font(.system(size: 13, weight: .medium))}
                }
                .fixedSize().padding(.horizontal, compact ? 6 : 9).frame(height: 30)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("展开功能列表")
            .help("展开功能列表  ⇧⌘K")
            .musicTarget("directory.open")
            // Enter from the open edge instead of fading over the adjacent title.
            .transition(.move(edge:.leading).combined(with:.opacity))
        }
    }
}

final class DirectorySearch: ObservableObject {
    @Published var query = ""
    @Published var focused = false
    @Published var libraryOpen = true
    @Published var expanded: DirectoryGroup?
    var isSearching:Bool {focused || !query.isEmpty}
    func endSearch() {
        if !query.isEmpty {query=""}
        if focused {focused=false}
    }
}

private extension DirectoryGroup {
    var symbol:String {
        switch self {
        case .library: return "as.library"
        case .playlists: return "music.note.list"
        case .listening: return "headphones"
        case .playback: return "quote.bubble"
        case .manage: return "folder"
        }
    }
}

struct DirectoryView: View {
    @ObservedObject var m: Home
    let narrow:Bool
    @ObservedObject private var search:DirectorySearch
    @FocusState private var editing:Bool
    @Environment(\.accessibilityReduceMotion) private var still
    private let accent=Color(0xbef8ef)
    private let muted=Color(0xd7eef8)
    private var height:CGFloat {narrow ? 32:36}
    private var motion:Animation? {still || m.quietGraphics ? nil:.easeOut(duration:0.18)}
    private var query:String {search.query.trimmingCharacters(in:.whitespacesAndNewlines)}
    private var searching:Bool {!query.isEmpty}
    private var current:DirectoryItem {m.currentDirectoryItem}
    private static let groups:[DirectoryGroup]=[.playlists,.listening,.playback,.manage]
    private static let primary=[DirectoryGroup.home,DirectoryGroup.player]
    private var matching:[DirectoryLink] {
        guard searching else {return []}
        var matches=Self.primary.filter{$0.terms.localizedStandardContains(query)}
        for group in DirectoryGroup.allCases {
            let all=group.title.localizedCaseInsensitiveCompare(query) == .orderedSame
            matches += group.links.filter{all || $0.terms.localizedStandardContains(query)}
        }
        if DirectoryGroup.settings.terms.localizedStandardContains(query) {
            matches.append(DirectoryGroup.settings)
        }
        if let exact=matches.firstIndex(where:{$0.title==query}),exact != 0 {
            matches.insert(matches.remove(at:exact),at:0)
        }
        return matches
    }
    private var foundLists:[AlbumList] {
        if !searching {return []}
        let lists=m.data.collection.lists
        if query=="我的歌单" {return lists}
        return lists.filter{$0.name.localizedStandardContains(query)}
    }
    private var organizerMatches:Bool {
        searching && "整理音乐 自动整理 自动导入 桌面 2 文件夹".localizedStandardContains(query)
    }
    init(m:Home,narrow:Bool) {
        self.m=m
        self.narrow=narrow
        self.search=m.directorySearch
    }

    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            MusicTitleStrip().frame(height:20)
            header.frame(height:36).padding(.horizontal,8).padding(.bottom,narrow ? 4:8)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators:false) {
                    VStack(alignment:.leading,spacing:0) {
                        Color.clear.frame(height:0).id("first")
                        if searching {results} else {directory}
                    }
                    .padding(.horizontal,8)
                }
                .task(id:revealKey) {
                    // Ventura updates NSScrollView's document size after the
                    // disclosure transaction. Cancel stale reveals on quick taps.
                    let key=revealKey
                    do {try await Task.sleep(nanoseconds:55_000_000)} catch {return}
                    guard !Task.isCancelled,m.sidebarPresented,key==revealKey else {return}
                    withAnimation(motion) {
                        proxy.scrollTo(searching ? "first":search.expanded?.id ?? "first",anchor:.top)
                    }
                }
            }
            ShelfFooter(m:m,highlight:organizerMatches)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .foregroundColor(.white).accentColor(accent)
        .background(SidebarGlass())
        .environment(\.colorScheme,.dark).environment(\.coastalPaper,false)
        .buttonStyle(PressStyle(radius:8))
    }

    // Scroll only after a disclosure or search. Changing songs must not move
    // the navigation, particularly while a playlist is being dragged over.
    private var revealKey:String {
        searching ? "query-"+query : "section-"+(search.expanded?.id ?? "first")
    }
    @ViewBuilder private var header:some View {
        if search.isSearching {
            HStack(spacing:4) {
                Button {editing=false;search.endSearch()} label:{
                    Glyph("chevron.left",12).frame(width:24,height:32).contentShape(Rectangle())
                }.help("退出搜索  Esc").accessibilityLabel("退出搜索").musicTarget("directory.endSearch")
                HStack(spacing:2) {
                    TextField("",text:$search.query).focused($editing)
                        .textFieldStyle(.plain).font(.system(size:13))
                        .overlay(alignment:.leading) {
                            if search.query.isEmpty {
                                Text("搜功能或歌单").font(.system(size:13)).foregroundColor(muted).allowsHitTesting(false)
                            }
                        }
                        .accessibilityLabel("搜功能或歌单").musicTarget("directory.searchField")
                        .onSubmit {
                            if let link=matching.first {visit(link)}
                            else if let list=foundLists.first {
                                search.expanded = .playlists
                                m.scene?.window?.makeFirstResponder(nil)
                                search.endSearch()
                                m.open(.music)
                                m.go(.list(list.id))
                            }
                        }
                    if !search.query.isEmpty {
                        Button {search.focused=true;search.query="";editing=true} label:{
                            Glyph("xmark.circle.fill",13).frame(width:22,height:26)
                        }.accessibilityLabel("清空搜索")
                    }
                }.padding(.leading,8).padding(.trailing,4).frame(height:32)
                .background(RoundedRectangle(cornerRadius:8).fill(Color(0x001933).opacity(0.28)))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(editing ? accent:.white.opacity(0.28)))
            }.onAppear {if search.focused {editing=true}}
        } else {
            HStack(spacing:0) {
                Button(action:m.closeDirectory) {
                    HStack(spacing:8) {
                        Glyph("sidebar.left",15).frame(width:20).foregroundColor(muted)
                        Text("听屿音乐").font(.system(size:15,weight:.semibold)).fixedSize()
                        Spacer(minLength:0)
                    }.padding(.leading,8).frame(height:36).contentShape(Rectangle())
                }.help("收起侧边栏  ⇧⌘K").accessibilityLabel("收起侧边栏").musicTarget("directory.close")
                Button {
                    search.focused=true
                } label:{
                    Glyph("magnifyingglass",14).frame(width:32,height:32).contentShape(Rectangle())
                }.help("搜功能或歌单").accessibilityLabel("搜功能或歌单").musicTarget("directory.search")
            }
        }
    }

    @ViewBuilder private var directory:some View {
        VStack(spacing:narrow ? 2:4) {
            ForEach(Self.primary) {link in row(link)}
        }
        Button {
            withAnimation(motion) {search.libraryOpen.toggle()}
        } label:{
            HStack {
                Text("音乐库").font(.system(size:12,weight:.medium))
                Spacer()
                chevron(search.libraryOpen)
            }.foregroundColor(muted)
                .padding(.horizontal,8).frame(height:narrow ? 24:28).contentShape(Rectangle())
        }
        .accessibilityValue(search.libraryOpen ? "已展开":"已收起")
        .musicTarget("directory.group.library").padding(.top,narrow ? 6:14)
        if search.libraryOpen {
            layoutSelector.padding(.top,narrow ? 2:4).padding(.bottom,narrow ? 4:8)
            VStack(spacing:narrow ? 2:4) {
                ForEach(DirectoryGroup.library.links.dropFirst(3)) {link in row(link)}
            }
        }
        Rectangle().fill(Color.white.opacity(0.17)).frame(height:1)
            .padding(.horizontal,8).padding(.vertical,narrow ? 5:12)
        VStack(spacing:narrow ? 2:4) {
            ForEach(Self.groups) {group in section(group)}
        }
    }

    private var layoutSelector:some View {
        let browsing=m.panel == .music && m.lounge==nil && !m.listening.showingPlayer &&
            !m.listening.studio && m.listening.page != .trash
        let selected:DirectoryItem=m.usingRow ? .row:(m.usingWall ? .wall:.list)
        return HStack(spacing:0) {
            ForEach(DirectoryGroup.library.links.prefix(3)) {link in
                let active=browsing && link.id==selected
                Button {visit(link)} label:{
                    VStack(spacing:4) {
                        Glyph(link.icon,15).frame(height:17)
                        Text(link.title).font(.system(size:narrow ? 12:12.5,weight:active ? .semibold:.regular))
                            .lineLimit(1).fixedSize()
                    }
                    .foregroundColor(active ? accent:.white)
                    .frame(maxWidth:.infinity).frame(height:narrow ? 44:52)
                    .background(RoundedRectangle(cornerRadius:8,style:.continuous).fill(active ? accent.opacity(0.17):.clear))
                    .contentShape(Rectangle())
                }.help(link.detail).accessibilityLabel(link.title).accessibilityAddTraits(active ? .isSelected:[])
                    .musicTarget("directory.item."+link.id.rawValue)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius:10,style:.continuous).fill(Color(0x001c34).opacity(0.24)))
        .animation(motion,value:selected)
    }

    private func containsSelection(_ group:DirectoryGroup)->Bool {
        if group == .playlists,case .list=m.listening.page {
            return m.panel == .music && !m.listening.showingPlayer && m.lounge==nil
        }
        return group.links.contains{$0.id==current}
    }
    private func chevron(_ expanded:Bool)->some View {
        Glyph("chevron.right",10).frame(width:14)
            .rotationEffect(.degrees(expanded ? 90:0)).animation(motion,value:expanded)
    }
    private func section(_ group:DirectoryGroup)->some View {
        let expanded=search.expanded==group
        let active=containsSelection(group) && !expanded
        return VStack(alignment:.leading,spacing:2) {
            Button {
                search.expanded=expanded ? nil:group
            } label:{
                HStack(spacing:8) {
                    Glyph(group.symbol,14).frame(width:20).foregroundColor(active ? accent:muted)
                    Text(group.title).font(.system(size:13.5,weight:active || expanded ? .semibold:.regular))
                        .lineLimit(1)
                    Spacer(minLength:0)
                    chevron(expanded).foregroundColor(muted)
                }.padding(.horizontal,8).frame(height:height)
                    .background(selection(active)).contentShape(Rectangle())
            }.accessibilityLabel(group.title).accessibilityValue(expanded ? "已展开":"已收起")
                .musicTarget(group == .playlists ? "directory.playlists":"directory.group."+group.id)
                .id(group.id)
            if expanded {
                VStack(alignment:.leading,spacing:2) {
                    ForEach(group.links) {link in row(link,child:true)}
                    if group == .playlists {
                        ForEach(m.data.collection.lists) {list in playlist(list)}
                    }
                }.padding(.bottom,4).transition(.opacity)
            }
        }
    }
    private func playlist(_ list:AlbumList)->some View {
        MusicRail(m:m,narrow:true).item(.list(list.id),"",fromSidebar:true)
    }
    @ViewBuilder private var results:some View {
        let links=matching
        let lists=foundLists
        VStack(alignment:.leading,spacing:2) {
            ForEach(links) {link in row(link)}
            if !lists.isEmpty {
                Text("我的歌单").font(.system(size:12,weight:.medium)).foregroundColor(muted)
                    .padding(.horizontal,8).padding(.top,8)
                ForEach(lists) {list in playlist(list)}
            }
            if organizerMatches {
                Text("点下方「整理音乐」开始整理并导入。")
                    .font(.system(size:13)).lineSpacing(3).foregroundColor(muted).padding(8)
            } else if links.isEmpty && lists.isEmpty {
                Text("没有匹配的功能或歌单").font(.system(size:13)).foregroundColor(muted).padding(8)
                    .musicTarget("directory.noResults")
            }
        }
    }
    private func visit(_ link:DirectoryLink) {
        if searching, m.directoryRestriction(link.id)==nil {
            search.expanded=Self.groups.first{$0.links.contains(where:{$0.id==link.id})}
            if DirectoryGroup.library.links.contains(where:{$0.id==link.id}) {search.libraryOpen=true}
        }
        m.visit(link.id)
    }
    private func selection(_ active:Bool)->some View {
        RoundedRectangle(cornerRadius:8,style:.continuous)
            .fill(active ? Color.white.opacity(0.14):.clear)
            .overlay(alignment:.leading) {
                if active {Capsule().fill(accent).frame(width:3,height:14)}
            }
    }
    private func row(_ link:DirectoryLink,child:Bool=false)->some View {
        let active=current==link.id
        let reason=m.directoryRestriction(link.id)
        let hint=link.detail+(link.shortcut.isEmpty ? "":"  "+link.shortcut)
        let label=link.id == .likes && !searching ? "我喜欢":link.title
        return Button {visit(link)} label:{
            HStack(spacing:8) {
                Glyph(link.icon,child ? 13:14).frame(width:20).foregroundColor(active ? accent:muted)
                Text(label).font(.system(size:child ? 13:13.5,weight:active ? .semibold:.regular))
                    .lineLimit(1).minimumScaleFactor(0.94)
                Spacer(minLength:0)
            }
            .padding(.leading,child ? 22:8).padding(.trailing,6)
            .frame(height:child ? 32:height)
            .background(selection(active)).contentShape(Rectangle())
        }.help(reason ?? hint).accessibilityLabel(link.title)
            .disabled(reason != nil).opacity(reason == nil ? 1:0.50)
            .accessibilityAddTraits(active ? .isSelected:[])
            .modifier(PlaylistDrop(m:m,page:link.id == .likes ? .likes:.local))
            .musicTarget("directory.item."+link.id.rawValue)
    }
}

private struct ShelfFooter:View {
    @ObservedObject var m:Home
    @ObservedObject private var job=ShelfOrganizer.shared
    let highlight:Bool
    var body:some View {
        VStack(spacing:8) {
            Rectangle().fill(Color.white.opacity(0.17)).frame(height:1).padding(.horizontal,8)
            HStack(spacing:8) {
                OrganizeSidebarButton(m:m)
                    .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(highlight ? Color(0xbef8ef):.clear).allowsHitTesting(false))
                if job.phase == .idle {
                    Button {m.visit(.preferences)} label:{
                        Glyph("gearshape",15).frame(width:32,height:32)
                            .background(RoundedRectangle(cornerRadius:8).fill(.white.opacity(m.panel == .settings ? 0.16:0.05)))
                            .contentShape(Rectangle())
                    }.help("播放设置  ⌘,").accessibilityLabel("播放设置")
                        .musicTarget("directory.settings")
                }
            }
        }.padding(.horizontal,8).padding(.bottom,8)
    }
}



// Only a stationary edge sample and a tint. Scrolling does not invalidate
// the sample. Each tone changes the tint without touching the cached lens.
struct SidebarGlass: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.sceneryGlass) private var source
    @AppStorage("navigation.depth") private var tone = 1
    private let radius:CGFloat=21
    var body:some View {
        let opaque=solid || contrast == .increased
        let shape=RoundedRectangle(cornerRadius:radius,style:.continuous)
        let bias = tone == 0 ? -0.075:(tone == 2 ? 0.105:0)
        let tint=Color(0x051e38)
        let level=source?.sidebarShade ?? [0.42,0.54,0.6,0.48,0.5]
        return ZStack {
            if opaque {
                shape.fill(tint)
            } else {
                shape.fill(LinearGradient(colors:level.map {tint.opacity($0+bias)},
                                          startPoint:.top,endPoint:.bottom))
                RefractedGlass(radius:radius,depth:.sheet)
            }
            GlassRim(radius:radius,amount:opaque ? 0.50:0.94)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

