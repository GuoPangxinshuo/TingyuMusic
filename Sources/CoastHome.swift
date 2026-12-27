import SwiftUI
import AppKit

enum HomeStyle:String,CaseIterable {
    case coast, clouds, sunset
    static var initial:HomeStyle {
        if runQA {return .coast}
        return HomeStyle(rawValue:UserDefaults.standard.string(forKey:"home.scenery") ?? "") ?? .coast
    }
    var title:String {
        switch self {
        case .coast:return "晴海灯塔"
        case .clouds:return "山间云海"
        case .sunset:return "落日余温"
        }
    }
    var request:SceneRequest? {
        switch self {
        case .coast:return SceneRequest(key:"home-horizon",file:asset("Horizon.png"),personal:false)
        default:return SceneRequest(key:rawValue,file:asset("Scenery/"+rawValue+".jpg"),personal:false)
        }
    }
}

struct HomeStyleMenu:View {
    @ObservedObject var m:Home
    var body:some View {
        Menu {
            Picker("首页背景",selection:$m.homeStyle) {
                ForEach(HomeStyle.allCases,id:\.self){style in Text(style.title).tag(style)}
            }.pickerStyle(.inline)
        } label:{
            HStack(spacing:5) {
                Glyph("photo",14)
                Text(m.homeStyle.title).font(.system(size:13,weight:.medium))
                Glyph("chevron.down",10)
            }.frame(height:30).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("更换首页背景").accessibilityLabel("首页背景，"+m.homeStyle.title)
    }
}

struct CoastBackdrop:View {
    let photo:ScenePhoto?
    let size:CGSize
    let isHome:Bool
    let pinned:Bool
    private let navy=Color(0x042b4d)
    var body:some View {
        ZStack {
            Color(0x125a84)
            if let image=photo?.image {
                Image(decorative:image,scale:1).resizable().interpolation(.medium)
                    .scaledToFill().frame(width:size.width,height:size.height,alignment:.trailing).clipped()
            }
            // Shade in window coordinates, so the sky and water never have a
            // hard edge beside the sidebar. Keep the left edge clear under glass.
            if isHome {
                LinearGradient(stops:[.init(color:navy.opacity(pinned ? 0:0.41),location:0),
                                      .init(color:navy.opacity(pinned ? 0.06:0.39),location:0.15),
                                      .init(color:navy.opacity(0.41),location:0.25),
                                      .init(color:navy.opacity(0.35),location:0.51),
                                      .init(color:navy.opacity(0.26),location:0.68),
                                      .init(color:.clear,location:0.84)],
                               startPoint:.leading,endPoint:.trailing)
                LinearGradient(stops:[.init(color:navy.opacity(0.44),location:0),
                    .init(color:.clear,location:0.20),.init(color:.clear,location:0.51),
                    .init(color:navy.opacity(0.43),location:0.78),.init(color:navy.opacity(0.61),location:1)],
                               startPoint:.top,endPoint:.bottom)
            }
        }.frame(width:size.width,height:size.height).accessibilityHidden(true)
    }
}

struct CoastHome:View {
    @ObservedObject var m:Home
    let size:CGSize
    @State private var finding=false
    @Environment(\.accessibilityReduceMotion) private var still
    private var finderWidth:CGFloat {
        let available=size.width-(m.sidebarPresented ? 0:109)
        let reserved:CGFloat = 248 + (m.data.isMuted ? 44:0) + (m.musicDeadline == nil ? 0:93)
        return min(414,available*0.50,max(248,available-reserved))
    }
    private var resultLimit:Int {
        let room=size.height-(small ? 348:405)
        return min(5,max(3,Int(room/52)))
    }
    private var track:Tune {m.currentTrack}
    private var small:Bool {size.height<600 || size.width<780}
    private var margin:CGFloat {min(78,max(30,size.width*0.055))}
    private var side:CGFloat {min(215,max(106,min(size.height*0.26,size.width*0.205)))}
    private var playing:Bool {m.playing || m.opening}
    private let navy=Color(0x042b4d)
    private let ice=Color(0xe3fcff)

    var body:some View {
        ZStack {
            VStack(alignment:.leading,spacing:0) {
                MusicTitleStrip().frame(height:24)
                header.zIndex(1)
                VStack(alignment:.leading,spacing:0) {
                    if m.homeCollection == .allNew && !finding {
                        NewSongInbox(m:m)
                            .padding(.horizontal,margin).padding(.top,small ? 10:20)
                    } else {
                        Spacer(minLength:8)
                        feature.padding(.horizontal,margin)
                            .opacity(finding ? 0:1).allowsHitTesting(!finding).accessibilityHidden(finding)
                            .animation(still || m.quietGraphics ? nil:.easeOut(duration:0.13),value:finding)
                        Spacer(minLength:14)
                        collection.padding(.horizontal,margin)
                    }
                    shortcuts.frame(maxWidth:.infinity).padding(.top,small ? 18:26)
                        .padding(.bottom,small ? 14:24)
                }.contentShape(Rectangle())
                 .simultaneousGesture(TapGesture().onEnded {m.homeSearch.dismiss(m)})
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
         .foregroundColor(.white).buttonStyle(PressStyle(radius:10))
         .onDisappear {if m.homeCollection == .allNew {m.homeCollection = .inbox}}
    }

    private var header:some View {
        HStack(spacing:12) {
            if !m.sidebarPresented {
                DirectoryButton(m:m).padding(.horizontal,5).frame(height:35).lightGlass(17)
            }
            HomeSearchBar(m:m,search:m.homeSearch,showing:$finding,limit:resultLimit,compact:finderWidth<308)
                .frame(width:finderWidth)
                .zIndex(1)
            Spacer(minLength:2)
            if m.data.isMuted {
                Tool("speaker.slash.fill","恢复声音  M",15){m.toggleMute()}
            }
            if let deadline=m.musicDeadline {
                Button {m.musicDeadline=nil} label:{
                    Label(DayKey.clock(deadline),systemImage:"moon").padding(.horizontal,10).frame(height:32).lightGlass(16)
                }.help("取消定时暂停")
            }
            HStack(spacing:10) {
                Text(DayKey.label(m.now)).font(.system(size:13,weight:.medium))
                Text(DayKey.clock(m.now)).font(.system(size:18,weight:.semibold,design:.rounded))
                    .monospacedDigit()
            }.shadow(color:navy,radius:1.6,y:1).allowsHitTesting(false)
        }.padding(.leading,m.sidebarPresented ? margin:12).padding(.trailing,23).frame(height:38)
    }

    @ViewBuilder private var feature:some View {
        if track.localID == nil && m.library.rows[track.id] == nil {
            VStack(alignment:.leading,spacing:16) {
                Text("听屿音乐").font(.system(size:small ? 28:41,weight:.bold))
                Button {m.visit(.importMusic)} label:{
                    Label("导入音乐",systemImage:"square.and.arrow.down")
                        .font(.system(size:15,weight:.medium)).padding(.horizontal,16).frame(height:38)
                }.lightGlass(19)
            }.frame(maxWidth:.infinity,alignment:.leading)
        } else {
            featuredTrack
        }
    }
    private var featuredTrack:some View {
        let liked=m.library.liked.contains(track.id)
        let ready=m.library.rows[track.id]?.canPlay == true
        return HStack(alignment:.center,spacing:small ? 22:30) {
            Button {m.visit(ready ? .player:.list)} label:{
                Sleeve(notes:m.notesFor(track.id),side:side,jacket:true)
            }.help(ready ? "进入播放页":"打开音乐库").accessibilityLabel(track.title)
                .musicTarget("coast.player")
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:7) {
                    Glyph("headphones",13)
                    Text(playing ? "正在播放":"继续听").font(.system(size:13,weight:.medium)).tracking(1.1)
                }.foregroundColor(ice).padding(.bottom,small ? 6:11)
                Text(track.title).font(.system(size:small ? 28:min(43,side*0.219),weight:.bold))
                    .lineLimit(1).minimumScaleFactor(0.68).help(track.title)
                ArtistLink(m:m,name:track.artist).font(.system(size:small ? 15:17,weight:.medium))
                    .foregroundColor(ice).lineLimit(1).padding(.top,4)
                HStack(spacing:small ? 9:14) {
                    Tool("backward.end.fill","上一首  ←",17){m.skip(-1)}
                    Button(action:m.togglePlay) {
                        Image(systemName:playing ? "pause.fill":"play.fill")
                            .font(.system(size:small ? 16:19,weight:.semibold))
                            .padding(.leading,playing ? 0:2).foregroundColor(navy)
                            .frame(width:small ? 41:48,height:small ? 41:48)
                            .background(Circle().fill(ice))
                    }.buttonStyle(.plain).accessibilityLabel(playing ? "暂停":"播放")
                        .help(playing ? "暂停  空格":"播放  空格").musicTarget("coast.play")
                    Tool("forward.end.fill","下一首  →",17){m.skip(1)}
                    TideHeart(liked:liked,side:20,idle:.white,tint:Color(0xffb8c3),quiet:m.quietGraphics,
                              title:liked ? "取消喜欢":"喜欢这首歌") {m.toggleLike(track.id)}
                        .id(track.id).transition(.identity).musicTarget("coast.like")
                }.padding(.top,small ? 11:18).padding(.leading,-6)
            }.frame(maxWidth:size.width*0.405,alignment:.leading)
             .shadow(color:navy.opacity(0.82),radius:1.65,y:1)
        }
    }

    private var collection:some View {
        let selected=m.homeCollection
        let recent=m.library.idList(.recent).filter{m.library.rows[$0]?.canPlay == true}
        let section:ListenSection = selected == .likes ? .likes:(recent.isEmpty ? .local:.recent)
        let inbox=selected == .inbox || selected == .allNew
        let ids=inbox ? m.inboxIDs:m.library.idList(section).filter{m.library.rows[$0]?.canPlay == true}
        let columns=min(7,max(4,Int((size.width-2*margin)/141)))
        let gap:CGFloat = small ? 12:18
        let width=floor((size.width-2*margin-gap*CGFloat(columns-1))/CGFloat(columns))
        let art=min(width,small ? 68:min(102,size.height*0.127))
        return VStack(alignment:.leading,spacing:small ? 10:15) {
            HStack(spacing:18) {
                tab(recent.isEmpty ? "本地音乐":"最近播放",.recent)
                tab("我喜欢",.likes)
                tab("新加入",.inbox)
                Spacer()
                Button {
                    if inbox {m.changeMusicView(0.16){m.homeCollection = .allNew}}
                    else {m.visit(selected == .likes ? .likes:(recent.isEmpty ? .local:.recent))}
                } label:{
                    HStack(spacing:3){Text("查看全部");Glyph("chevron.right",11)}
                        .font(.system(size:13,weight:.medium)).frame(height:28)
                }.musicTarget("coast.all")
            }.shadow(color:navy,radius:1.2,y:1)
            HStack(alignment:.top,spacing:gap) {
                if ids.isEmpty {
                    Button {m.visit(inbox ? .importMusic:.list)} label:{
                        Label(inbox ? "导入歌曲后会显示在这里":"去音乐库挑一首喜欢的歌",
                              systemImage:inbox ? "square.and.arrow.down":"heart")
                            .font(.system(size:14,weight:.medium)).padding(.vertical,9)
                    }
                }
                ForEach(Array(ids.prefix(columns)),id:\.self) { id in
                    if let line=m.library.rows[id] {
                        if inbox {
                            InboxSong(m:m,song:line,side:art,cardWidth:width)
                        } else {
                            Button {m.playID(id,queue:ids,source:section.key)} label:{
                                VStack(alignment:.leading,spacing:0) {
                                    Sleeve(notes:m.notesFor(id),side:art)
                                    Text(line.title).font(.system(size:14,weight:.semibold))
                                        .lineLimit(1).padding(.top,8)
                                    Text(line.artist).font(.system(size:12)).foregroundColor(ice)
                                        .lineLimit(1).padding(.top,3)
                                }.frame(width:width,alignment:.leading)
                                .contentShape(Rectangle())
                            }.help(line.title+" · "+line.artist).musicTarget("coast.track."+id)
                        }
                    }
                }
            }.frame(height:art+47,alignment:.topLeading)
        }
    }

    private func tab(_ name:String,_ target:HomeCollection)->some View {
        let active=m.homeCollection == target || (m.homeCollection == .allNew && target == .inbox)
        return Button {m.homeCollection=target} label:{
            VStack(alignment:.leading,spacing:7) {
                Text(name).font(.system(size:small ? 15:17,weight:active ? .semibold:.medium))
                    .foregroundColor(active ? .white:ice.opacity(0.86))
                Capsule().fill(ice).frame(width:25,height:2).opacity(active ? 1:0)
            }.contentShape(Rectangle())
        }.musicTarget("coast."+target.rawValue)
    }

    private func shortcut(_ target:DirectoryItem)->(String,String) {
        switch target {
        case .list:return ("music.note.list","歌曲列表")
        case .wall:return ("square.grid.2x2","封面墙")
        case .radio:return ("radio","私人电台")
        case .history:return ("as.history","听歌记录")
        default:return ("gearshape","设置")
        }
    }
    private var shortcuts:some View {
        HStack(spacing:small ? 5:12) {
            ForEach([DirectoryItem.list,.wall,.radio,.history,.preferences],id:\.self) { target in
                let link=shortcut(target)
                Button {m.visit(target)} label:{
                    HStack(spacing:7) {
                        Glyph(link.0,15)
                        Text(link.1).font(.system(size:13.5,weight:.medium))
                    }.padding(.horizontal,small ? 7:10).frame(height:34)
                }.musicTarget("coast."+target.rawValue)
            }
            Rectangle().fill(.white.opacity(0.36)).frame(width:1,height:17)
            Tool("viewfinder","只看风景  H",15){m.hidden=true}
        }.padding(.horizontal,10).frame(height:small ? 44:50)
            .lightGlass(small ? 22:25)
    }
}

