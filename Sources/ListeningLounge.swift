import SwiftUI
import AppKit

extension Home {
    func showLounge(_ page:LoungePage = .radio) {
        guard listening.dialog==nil else {return}
        if page == .artist {openArtist(ArtistName.members(currentTrack.artist).first ?? "");return}
        if immersiveRequested {endLandscape?()}
        if panel != .music {open(.music)}
        if lounge == nil {
            activeRow?.park()
            rememberMusicPage()
        }
        changeMusicView(0.18) {lounge=page}
    }

    func closeLounge() {
        guard lounge != nil else {return}
        if lounge == .artist && artistFromHome {open(nil);return}
        changeMusicView(0.18) {lounge=nil}
    }
}

enum Lagoon {
    static let ink=Color(0x143841)
    static let dim=Color(0x3e6067)
    static let sea=Color(0x006658)
    static let line=Color(0x174d54).opacity(0.18)
}

struct ListeningLounge:View {
    @ObservedObject var m:Home
    let selection:LoungePage
    @State private var landscape:CGImage?
    private var tight:Bool {m.parentSize.width<955}
    var body:some View {
        if selection == .artist {
            ArtistPage(m:m).id(m.artistName)
        } else {standard}
    }
    private var standard:some View {
        VStack(spacing:0) {
            MusicTitleStrip().frame(height:24).padding(.leading,80)
            navigation.frame(height:tight ? 51:65)
            Rectangle().fill(Lagoon.line).frame(height:1)
            Group {
                switch selection {
                case .artist: EmptyView()
                case .radio: LocalRadioPage()
                case .quiz: SongQuizPage()
                case .map: SongMapPage()
                case .capsule: SongCapsulePage().environmentObject(m.capsuleDraft)
                case .calendar: MemoryCalendarPage()
                case .sound: SoundBoard(m:m)
                case .desktop: DesktopPreferences(m:m)
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .padding(.vertical,tight ? 14:22)
            .environmentObject(m)
        }
        .padding(.horizontal,tight ? 26:36)
        .foregroundColor(Lagoon.ink)
        .font(.system(size:14))
        .buttonStyle(.plain).tint(Lagoon.sea)
        .environment(\.colorScheme,.light)
        .background {
            GeometryReader { proxy in
                ZStack {
                    Color(0xe8f4f5)
                    if let image=landscape {
                        Image(decorative:image,scale:1).resizable().scaledToFill()
                            .frame(width:proxy.size.width,height:proxy.size.height)
                            .clipped()
                            .opacity(0.24)
                    }
                    LinearGradient(colors:[Color(0xd8f2f9).opacity(0.32),Color(0xf6fbfa).opacity(0.86),
                                           Color(0xf6fbfa).opacity(0.94),Color(0xeaf6f3).opacity(0.78)],
                                   startPoint:.top,endPoint:.bottom)
                }
            }.allowsHitTesting(false)
        }
        .task {
            if let request=SceneryStyle().request(.coast,folder:m.folder) {
                let photo=await SceneryStore.shared.photo(request)
                if !Task.isCancelled {landscape=photo?.image}
            }
        }
        .musicTarget("lounge.page")
    }
    private var navigation:some View {
        HStack(spacing:tight ? 10:16) {
            DirectoryButton(m: m, compact: tight)
            Button {m.closeLounge()} label:{
                HStack(spacing:6) {
                    Image(systemName:"chevron.left").font(.system(size:13,weight:.semibold))
                    Text(m.musicReturnTitle).font(.system(size:14,weight:.medium)).lineLimit(1).frame(maxWidth:108,alignment:.leading)
                }.padding(.vertical,10).contentShape(Rectangle())
            }.help("返回" + m.musicReturnTitle + "  Esc").musicTarget("lounge.back")
            Rectangle().fill(Lagoon.line).frame(width:1,height:19)
            ViewThatFits(in:.horizontal) {
                HStack(spacing:tight ? 12:16) {
                    ForEach(LoungePage.allCases.filter{$0 != .artist}) { page in
                        Button {m.showLounge(page)} label:{
                            Text(page.rawValue)
                                .font(.system(size:tight ? 14:15,weight:page==selection ? .bold:.medium))
                                .foregroundColor(page==selection ? Lagoon.sea:Lagoon.dim)
                                .fixedSize().padding(.vertical,12)
                                .overlay(alignment:.bottom) {
                                    if page==selection {Capsule().fill(Lagoon.sea).frame(height:2)}
                                }.contentShape(Rectangle())
                        }.accessibilityAddTraits(page==selection ? .isSelected:[])
                            .musicTarget("lounge."+String(describing:page))
                    }
                }.fixedSize()
                Menu {
                    ForEach(LoungePage.allCases.filter{$0 != .artist}) { page in
                        Button {m.showLounge(page)} label:{
                            if page==selection {Label(page.rawValue,systemImage:"checkmark")}
                            else {Text(page.rawValue)}
                        }
                    }
                } label:{
                    Text(selection.rawValue).font(.system(size:15,weight:.semibold)).foregroundColor(Lagoon.sea)
                }.menuStyle(.borderlessButton).fixedSize().help("切换听歌室页面")
            }
            Spacer(minLength:0)
            if selection != .quiz {
            HStack(spacing:tight ? 12:15) {
                Button {
                    m.closeLounge()
                    m.showPlayer(true)
                } label:{
                    HStack(spacing:9) {
                        Sleeve(notes:m.notesFor(m.currentTrack.id),side:32)
                        if m.parentSize.width >= 1090 {
                            Text(m.currentTrack.title).font(.system(size:13,weight:.medium)).lineLimit(1)
                                .frame(maxWidth:130,alignment:.leading)
                        }
                    }.contentShape(Rectangle())
                }.help(m.currentTrack.title+" · 打开播放页")
                Button {m.skip(-1)} label:{Image(systemName:"backward.end.fill")}.help("上一首")
                Button {m.togglePlay()} label:{
                    Image(systemName:m.playSymbol).font(.system(size:18)).frame(width:20,height:32)
                }.help(m.playAction).musicTarget("lounge.play")
                Button {m.skip(1)} label:{Image(systemName:"forward.end.fill")}.help("下一首")
            }.fixedSize(horizontal:true,vertical:false)
            }
        }
    }
}

struct LagoonHeading:View {
    let title:String
    var body:some View {
        Text(title).font(.system(size:22,weight:.semibold)).fixedSize()
    }
}
struct LagoonToggle:View {
    let title:String
    var detail:String=""
    @Binding var value:Bool
    var body:some View {
        HStack(spacing:12) {
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:14,weight:.semibold))
                if !detail.isEmpty {
                    Text(detail).foregroundColor(Lagoon.dim).font(.system(size:12.5))
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            Spacer(minLength:2)
            Toggle(title,isOn:$value).toggleStyle(.switch).labelsHidden().controlSize(.small)
        }.frame(minHeight:42)
    }
}

struct LagoonChip:ButtonStyle {
    var selected=false
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .font(.system(size:13,weight:.medium))
            .foregroundColor(selected ? .white:Lagoon.ink)
            .padding(.horizontal,13).frame(height:31)
            .background {
                if selected {Capsule().fill(Lagoon.sea)}
                else {Capsule().strokeBorder(Lagoon.line,lineWidth:1)}
            }.opacity(configuration.isPressed ? 0.62:1)
            .contentShape(Capsule())
    }
}
