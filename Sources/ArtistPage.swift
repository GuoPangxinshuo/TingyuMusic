import AppKit
import SwiftUI
import ImageIO

enum ArtistName {
    static func members(_ credits:String)->[String] {
        let line=credits.trimmingCharacters(in:.whitespacesAndNewlines)
        if line.uppercased()=="AC/DC" {return [line]}
        var seen=Set<String>()
        return line.components(separatedBy:CharacterSet(charactersIn:"/、;；"))
            .map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}
            .filter{!$0.isEmpty && !["本地唱片","未知歌手","未知艺术家","未知艺人","unknown artist","—"].contains($0.lowercased()) && seen.insert($0.lowercased()).inserted}
    }
}

extension Home {
    func openArtist(_ credits:String) {
        guard listening.dialog==nil else {return}
        if immersiveRequested {endLandscape?()}
        scene?.window?.makeFirstResponder(nil)
        homeSearch.dismiss(self)
        if lounge != .artist {artistFromHome=panel==nil}
        if panel != .music {open(.music)}
        if lounge == nil {activeRow?.park();rememberMusicPage()}
        artistName=credits
        changeMusicView(0.18){lounge = .artist}
    }
}

struct ArtistLink:View {
    let m:Home
    let name:String
    @State private var hover=false
    var body:some View {
        if ArtistName.members(name).isEmpty {Text(name)}
        else {
            Button {m.openArtist(name)} label:{
                HStack(spacing:4) {
                    Text(name).underline(hover).lineLimit(1)
                    Glyph("chevron.right",10).opacity(hover ? 1:0.76)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).onHover {hover=$0}
             .help("查看歌手主页 · "+name).accessibilityLabel("歌手主页，"+name)
             .musicTarget("artist.open")
        }
    }
}

// Resolve images only for visible items. No web view, player or cookies.
private enum ArtistPhotoCache {
    static let cache:NSCache<NSString,NSImage> = {
        let c=NSCache<NSString,NSImage>()
        c.countLimit=70;c.totalCostLimit=12*1024*1024
        return c
    }()
    static func picture(_ source:URL,pixels:Int) async ->NSImage? {
        guard !runQA,var parts=URLComponents(url:source,resolvingAgainstBaseURL:false) else {return nil}
        parts.queryItems=[URLQueryItem(name:"param",value:"\(pixels)y\(pixels)")]
        guard let url=parts.url else {return nil}
        let key=url.absoluteString as NSString
        if let saved=cache.object(forKey:key) {return saved}
        do {
            try await Task.sleep(nanoseconds:75_000_000)
            let data=try await OnlineCatalog().fetch(url,3*1024*1024)
            try Task.checkCancellation()
            let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceThumbnailMaxPixelSize:pixels,kCGImageSourceShouldCacheImmediately:true,
                kCGImageSourceCreateThumbnailWithTransform:true]
            guard let src=CGImageSourceCreateWithData(data as CFData,nil),
                  let cg=CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary) else {return nil}
            let photo=NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))
            cache.setObject(photo,forKey:key,cost:cg.bytesPerRow*cg.height)
            return photo
        } catch {return nil}
    }
}

private struct ArtistPicture:View {
    let url:URL?
    let size:CGFloat
    var round=false
    @State private var image:NSImage?
    var body:some View {
        let shape=RoundedRectangle(cornerRadius:round ? size/2:min(13,size*0.17),style:.circular)
        ZStack {
            Color(0x224f70)
            if let photo=image {
                Image(nsImage:photo).resizable().scaledToFill()
            } else {
                Glyph(round ? "person.fill":"opticaldisc",size*0.42).foregroundColor(Color(0xaad9e8))
            }
        }.frame(width:size,height:size).clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(round ? 0.55:0.2),lineWidth:round ? 1.5:0.75))
            .accessibilityHidden(true)
            .task(id:url) {
                image=nil
                guard let address=url else {return}
                let photo=await ArtistPhotoCache.picture(address,pixels:size<=56 ? 110:320)
                if !Task.isCancelled {image=photo}
            }
    }
}

private enum ArtistSection:String,CaseIterable {case local="本地歌曲",hot="热门歌曲",albums="专辑"}
private struct ArtistRequest:Hashable {
    var name:String
    var id:Int?
    var attempt=0
}

struct ArtistPage:View {
    @ObservedObject var m:Home
    @State private var request:ArtistRequest
    @State private var query=""
    @FocusState private var editing:Bool
    @State private var profile:ArtistProfile?
    @State private var choices=[ArtistHit]()
    @State private var message=""
    @State private var busy=false
    @State private var section:ArtistSection = .local
    @State private var expanded=false
    @State private var locals=[SongLine]()
    @State private var backdrop:CGImage?
    private let ice=Color(0xbef3fa)
    private let soft=Color(0xd6ebf6)
    private var tight:Bool {m.parentSize.height<630}
    private var title:String {profile?.artist.name ?? request.name}
    private var padding:CGFloat {m.parentSize.width<950 ? 30:46}

    init(m:Home) {
        self.m=m
        _request=State(initialValue:ArtistRequest(name:ArtistName.members(m.artistName).first ?? ""))
    }

    var body:some View {
        VStack(spacing:0) {
            MusicTitleStrip().frame(height:24).padding(.leading,80)
            navigation.frame(height:50).padding(.bottom,tight ? 4:12)
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    identity.padding(.top,6).padding(.bottom,tight ? 16:24)
                    if !choices.isEmpty {suggestions.padding(.bottom,16)}
                    tabs
                    content.padding(.top,9)
                }.padding(.horizontal,padding).padding(.bottom,30)
            }.id(request)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background {background}
        .buttonStyle(PressStyle(radius:9)).foregroundColor(.white)
        .environment(\.colorScheme,.dark).tint(ice)
        .onChange(of:m.artistFocus) {_ in editing=true}
        .onChange(of:ObjectIdentifier(m.library)) {_ in refreshLocal()}
        .task {
            guard let scene=m.homeStyle.request else {return}
            let photo=await SceneryStore.shared.photo(scene)
            if !Task.isCancelled {backdrop=photo?.image}
        }
        .task(id:request) {await load(request)}
        .musicTarget("artist.page")
    }

    private var background:some View {
        GeometryReader { geo in
            ZStack {
                Color(0x07233c)
                if let background=backdrop {
                    Image(decorative:background,scale:1).resizable().interpolation(.medium)
                        .scaledToFill().frame(width:geo.size.width,height:geo.size.height,alignment:.trailing).clipped()
                }
                LinearGradient(colors:[Color(0x052744).opacity(0.47),Color(0x062843).opacity(0.83),
                    Color(0x062039).opacity(0.96)],startPoint:.top,endPoint:.bottom)
                LinearGradient(colors:[Color(0x031e37).opacity(0.55),.clear],startPoint:.leading,endPoint:.trailing)
            }
        }.allowsHitTesting(false)
    }

    private var navigation:some View {
        HStack(spacing:15) {
            DirectoryButton(m:m,compact:true)
            Button {m.closeLounge()} label:{
                HStack(spacing:5) {
                    Glyph("chevron.left",12)
                    Text(m.artistFromHome ? "首页":m.musicReturnTitle).lineLimit(1).frame(maxWidth:132,alignment:.leading)
                }.frame(height:33).contentShape(Rectangle())
            }.help("返回  Esc").musicTarget("artist.back")
            Spacer(minLength:2)
            HStack(spacing:8) {
                Glyph("magnifyingglass",14)
                TextField("",text:$query)
                    .textFieldStyle(.plain).focused($editing).onSubmit(submit)
                    .overlay(alignment:.leading) {
                        if query.isEmpty {
                            Text("在网易云音乐搜歌手").foregroundColor(soft).font(.system(size:13))
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel("在网易云音乐搜歌手")
                if query.isEmpty {Text("⌘F").font(.system(size:12)).foregroundColor(soft)}
                else {
                    Button(action:submit){Glyph("arrow.right.circle.fill",17)}
                        .help("搜索歌手").buttonStyle(.plain)
                }
            }.padding(.horizontal,13).frame(width:min(330,m.parentSize.width*0.35),height:35)
             .background(Capsule().fill(Color(0x01233e).opacity(0.56)))
             .overlay(Capsule().strokeBorder(editing ? ice:.white.opacity(0.46),lineWidth:editing ? 1.5:1).allowsHitTesting(false))
            Spacer(minLength:4)
            Button {m.open(.music);m.showPlayer(true)} label:{
                Sleeve(notes:m.notesFor(m.currentTrack.id),side:32)
            }.help("正在播放 · "+m.currentTrack.title)
            Tool("backward.end.fill","上一首",14){m.skip(-1)}
            Tool(m.playSymbol,m.playAction,17){m.togglePlay()}
            Tool("forward.end.fill","下一首",14){m.skip(1)}
        }.padding(.horizontal,padding)
    }

    private func submit() {
        let name=String(query.trimmingCharacters(in:.whitespacesAndNewlines).prefix(128))
        guard !name.isEmpty else {return}
        editing=false;query=""
        request=ArtistRequest(name:name,attempt:request.attempt+1)
    }

    private var identity:some View {
        HStack(alignment:.top,spacing:24) {
            ArtistPicture(url:profile?.artist.image,size:tight ? 114:142,round:true)
            VStack(alignment:.leading,spacing:8) {
                HStack(spacing:9) {
                    Text("歌手主页").font(.system(size:12,weight:.medium)).tracking(1.4).foregroundColor(ice)
                    if busy {Text("正在查询网易云音乐…").font(.system(size:12)).foregroundColor(soft)}
                    if let p=profile {
                        Button {open(p.artist.url)} label:{
                            HStack(spacing:4) {Text("网易云音乐");Glyph("arrow.up.right",10)}
                        }.font(.system(size:12,weight:.medium)).foregroundColor(soft)
                        if !p.alternatives.isEmpty {
                            Menu("换一位") {
                                ForEach(p.alternatives) {hit in
                                    Button(label(hit)){select(hit)}
                                }
                            }.menuStyle(.borderlessButton).fixedSize().font(.system(size:12))
                        }
                    }
                    Spacer(minLength:0)
                    let members=ArtistName.members(m.artistName)
                    if members.count>1 {
                        Menu("合作歌手") {
                            ForEach(members,id:\.self) {name in
                                Button(name){request=ArtistRequest(name:name)}
                            }
                        }.menuStyle(.borderlessButton).fixedSize()
                    }
                }
                Text(title.isEmpty ? "搜索你喜欢的歌手":title)
                    .font(.system(size:tight ? 29:35,weight:.bold)).lineLimit(1).minimumScaleFactor(0.68)
                if let p=profile,!p.bio.isEmpty {
                    Button {expanded.toggle()} label:{
                        HStack(alignment:.bottom,spacing:8) {
                            Text(p.bio).font(.system(size:13)).lineSpacing(3).lineLimit(expanded ? nil:2)
                                .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                            if p.bio.count>70 {Glyph(expanded ? "chevron.up":"chevron.down",10)}
                        }.foregroundColor(soft).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(expanded ? "收起简介":"展开简介")
                }
                if !message.isEmpty {
                    HStack(spacing:12) {
                        Text(message).font(.system(size:13)).foregroundColor(soft)
                        if !request.name.isEmpty {
                            Button("重试"){request.attempt+=1}
                            Button("在网易云查找 ↗"){open(ArtistCatalog.searchURL(request.name))}
                        }
                    }.foregroundColor(ice).font(.system(size:13,weight:.medium))
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    private func label(_ hit:ArtistHit)->String {
        "\(hit.name)  ·  \(hit.songCount) 首歌  ·  \(hit.albumCount) 张专辑"
    }
    private func select(_ hit:ArtistHit) {request.id=hit.id}
    private var suggestions:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("你找的是哪位歌手？").font(.system(size:15,weight:.semibold))
            LazyVGrid(columns:[GridItem(.adaptive(minimum:225),spacing:12)],spacing:10) {
                ForEach(choices) {hit in
                    Button {select(hit)} label:{
                        HStack(spacing:10) {
                            ArtistPicture(url:hit.image,size:42,round:true)
                            VStack(alignment:.leading,spacing:4) {
                                Text(hit.name).font(.system(size:14,weight:.medium))
                                Text("\(hit.songCount) 首歌 · \(hit.albumCount) 张专辑").font(.system(size:12)).foregroundColor(soft)
                            }.lineLimit(1)
                            Spacer(minLength:0)
                        }.padding(7).contentShape(Rectangle())
                    }
                }
            }
        }
    }

    private var tabs:some View {
        HStack(spacing:25) {
            ForEach(ArtistSection.allCases,id:\.self) {item in
                Button {section=item} label:{
                    VStack(spacing:9) {
                        Text(item.rawValue+(item == .local ? "  \(locals.count)":""))
                            .font(.system(size:16,weight:item==section ? .semibold:.medium))
                            .foregroundColor(item==section ? .white:soft)
                        Capsule().fill(ice).frame(width:25,height:2.5).opacity(item==section ? 1:0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).musicTarget("artist.tab."+item.rawValue)
                 .accessibilityAddTraits(item==section ? .isSelected:[])
            }
            Spacer()
            if section == .local,let song=locals.first {
                Button {play(song)} label:{
                    HStack(spacing:6) {Glyph("play.fill",12);Text("播放全部")}
                        .font(.system(size:13,weight:.semibold)).padding(.horizontal,15).frame(height:32)
                        .foregroundColor(Color(0x073351)).background(Capsule().fill(ice))
                }.buttonStyle(.plain).padding(.bottom,7)
            }
        }.overlay(alignment:.bottom){Rectangle().fill(.white.opacity(0.2)).frame(height:1)}
    }

    @ViewBuilder private var content:some View {
        switch section {
        case .local:
            if locals.isEmpty {empty("本地曲库暂无这位歌手的歌曲")}
            else {
                LazyVStack(spacing:1) {
                    ForEach(locals) {song in
                        Button {play(song)} label:{
                            HStack(spacing:13) {
                                Sleeve(notes:m.notesFor(song.id),side:39)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(song.title).font(.system(size:15,weight:.semibold))
                                    Text(song.artist).font(.system(size:12)).foregroundColor(soft)
                                }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                                Text(song.album).lineLimit(1).font(.system(size:13)).foregroundColor(soft)
                                    .frame(width:m.parentSize.width*0.24,alignment:.leading)
                                Text(song.format).font(.system(size:11,weight:.medium)).foregroundColor(ice).frame(width:48)
                                Text(DayKey.timer(Int(song.seconds))).monospacedDigit().font(.system(size:13))
                                Glyph("play.fill",12).foregroundColor(ice)
                            }.padding(.horizontal,10).frame(height:55).contentShape(Rectangle())
                        }.musicTarget("artist.play."+song.id)
                    }
                }
            }
        case .hot:
            if let list=profile?.songs,!list.isEmpty {
                LazyVStack(spacing:0) {
                    ForEach(list) {song in
                        Button {open(song.url)} label:{
                            HStack(spacing:13) {
                                ArtistPicture(url:song.image,size:38)
                                Text(song.title).font(.system(size:14,weight:.semibold)).lineLimit(1)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                                Text(song.album).lineLimit(1).foregroundColor(soft).frame(width:m.parentSize.width*0.30,alignment:.leading)
                                Text("网易云 ↗").font(.system(size:12)).foregroundColor(ice)
                            }.padding(.horizontal,10).frame(height:53).contentShape(Rectangle())
                        }.help("在网易云音乐打开歌曲页").musicTarget("artist.online."+String(song.id))
                    }
                }
            } else {empty(onlineEmpty)}
        case .albums:
            if let list=profile?.albums,!list.isEmpty {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:134),spacing:18)],spacing:21) {
                    ForEach(list) {album in
                        Button {open(album.url)} label:{
                            VStack(alignment:.leading,spacing:6) {
                                ArtistPicture(url:album.image,size:134)
                                Text(album.title).font(.system(size:14,weight:.semibold)).lineLimit(1).frame(width:134,alignment:.leading)
                                Text(album.year+"   ↗").font(.system(size:12)).foregroundColor(soft)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help(album.title+" · 在网易云音乐打开专辑页").musicTarget("artist.album."+String(album.id))
                    }
                }.padding(.top,9)
            } else {empty(onlineEmpty)}
        }
    }

    private var onlineEmpty:String {
        if busy {return "正在查询网易云音乐…"}
        return choices.isEmpty ? "暂无可显示的资料":"请先选择歌手"
    }
    private func empty(_ note:String)->some View {
        Text(note).foregroundColor(soft).frame(maxWidth:.infinity).padding(.top,40)
    }
    private func play(_ row:SongLine) {
        m.playID(row.id,queue:locals.map(\.id),source:"artist")
    }
    private func open(_ url:URL) {
        guard !runQA,url.scheme=="https",url.host=="music.163.com" else {return}
        if !NSWorkspace.shared.open(url) {m.toast("无法打开网易云音乐页面")}
    }

    private func refreshLocal() {
        var names=Set([TrackMatch.key(title)])
        if let hit=profile?.artist {names.formUnion(hit.aliases.map(TrackMatch.key))}
        names.remove("")
        let library=m.library
        locals=names.isEmpty ? []:library.local.compactMap{library.rows[$0]}.filter {song in
            ArtistName.members(song.artist).contains{names.contains(TrackMatch.key($0))}
        }
    }

    @MainActor private func load(_ key:ArtistRequest) async {
        profile=nil;choices=[];message="";expanded=false;busy=false
        refreshLocal()
        section=locals.isEmpty ? .hot:.local
        guard !key.name.isEmpty else {message="在上方输入歌手名，按回车查询。";editing=true;return}
        busy=true
        defer {if !Task.isCancelled,key==request {busy=false}}
        do {
            let result:ArtistProfile
            #if TEST_ROOM
            if runQA {
                guard let sample=m.qaArtistProfile else {throw ArtistCatalog.Failure(note:"未联网，仍可播放本地歌曲")}
                result=sample
            } else {result=try await ArtistCatalog.shared.profile(name:key.name,id:key.id)}
            #else
            result=try await ArtistCatalog.shared.profile(name:key.name,id:key.id)
            #endif
            guard !Task.isCancelled,key==request else {return}
            profile=result
            refreshLocal()
            if result.partial {message="部分网易云资料暂时不可用"}
        } catch let pick as ArtistCatalog.ChoiceRequired {
            guard !Task.isCancelled,key==request else {return}
            choices=pick.candidates
        } catch {
            guard !Task.isCancelled,key==request else {return}
            message=error.localizedDescription
        }
    }
}
