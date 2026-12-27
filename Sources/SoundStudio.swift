import AppKit
import SwiftUI
import AVFoundation

// A listening tool inside the music page. Keep the existing transport
// mounted while moving between the record, its analysis, and the library.
private let seaGlass=Color(0x96efdf)
private let ice=Color(0xc9e1e2)

// Keep the faint dial grid and the two album colours in a single still.
// The spectrum can advance without compositing a full-screen canvas mask.
struct StudioBackdrop:View {
    let photo:ScenePhoto?
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body:some View {
        if !solid,let photo=photo {
            Image(decorative:photo.image,scale:1).resizable().interpolation(.medium)
                .allowsHitTesting(false).accessibilityHidden(true)
        } else {
            Color(0x121d29).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct SoundStudio:View {
    @ObservedObject var m:Home
    let compact:Bool
    var page:StudioPage {m.listening.studioPage}
    var body:some View {
        GeometryReader { bounds in
            let w=bounds.size.width,h=bounds.size.height
            let head:CGFloat=compact ? 47:55
            let space=CGSize(width:max(1,min(1310,w*(compact ? 0.915:0.896))),
                             height:max(1,h-head-(compact ? 9:19)))
            VStack(spacing:0) {
                topBar.frame(height:head)
                Group {
                    switch page {
                    case .meter:
                        SoundMeters(m:m,space:space,compact:compact)
                            .id(m.currentTrack.id)
                    case .saved:
                        SavedSounds(m:m,compact:compact)
                    case .history:
                        HistoryPage(m:m,compact:compact,space:space)
                    case .words:
                        LyricFinder(m:m,compact:compact,space:space,onPick:m.playLyric)
                    }
                }.frame(width:space.width,height:space.height)
            }.frame(width:w,height:h,alignment:.top)
        }.musicTarget("studio.page")
    }
    private var topBar:some View {
        HStack(spacing:10){
            DirectoryButton(m: m, compact: m.parentSize.width < 1000)
            Button {m.closeStudio()}label:{
                HStack(spacing:6){Glyph("chevron.left",12);Text(m.studioBackToShelf ? "唱片架":"正在播放")}
                    .padding(.horizontal,7).frame(height:31)
            }.help(m.studioBackToShelf ? "返回唱片架  Esc":"返回正在播放  Esc").musicTarget("studio.back")
            Spacer()
            if page == .history {historyMenu} else {speedMenu}
            Tool("house","回到首页",16){m.open(nil)}
        }.padding(.horizontal,compact ? 15:21).overlay {
            HStack(spacing:1) {
                ForEach(StudioPage.allCases,id:\.rawValue){tab in
                    Button {
                        guard page != tab else {return}
                        m.scene?.window?.makeFirstResponder(nil)
                        m.changeMusicView(0.14) {m.listening.studioPage=tab}
                    } label:{
                        HStack(spacing:6) {
                            Glyph(tab.symbol,16)
                            Text(tab.rawValue).fixedSize()
                        }.frame(height:32).padding(.horizontal,compact ? 12:16).contentShape(Capsule())
                            .foregroundColor(page==tab ? Color(0xd6fff6):ice.opacity(0.83))
                            .background {
                                if page==tab {
                                    Capsule().fill(Color.waterLight.opacity(0.14))
                                        .overlay(Capsule().strokeBorder(Color.waterLight.opacity(0.22),lineWidth:0.8))
                                }
                            }
                    }.disabled(tab != .history && m.library.rows[m.currentTrack.id]?.canPlay != true)
                        .accessibilityAddTraits(page==tab ? .isSelected:[])
                        .musicTarget("studio."+String(describing:tab))
                }
            }.padding(3).background(DeckGlass(radius:19,toolbar:true))
                .modifier(LensResponse(radius:19))
                .buttonStyle(PressStyle(radius:16))
        }.font(.system(size:13,weight:.medium)).foregroundColor(ice)
    }
    private var historyMenu:some View {
        Menu {
            Toggle("记录听歌时长",isOn:Binding(get:{m.recordListening},set:m.setRecording))
            Divider()
            Button("清空听歌统计…",role:.destructive){m.setDialog(.clearListening)}
                .disabled(m.data.listeningLog==nil && !m.listeningClock.counting)
        } label:{
            HStack(spacing:5) {
                Glyph(m.recordListening ? "slider.horizontal.3":"pause.circle",14)
                Text(m.recordListening ? "记录设置":"记录暂停")
                Glyph("chevron.down",9)
            }.frame(width:94,height:28)
            .foregroundColor(m.recordListening ? ice:Color(0xafe5ff))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("暂停记录或清空听歌统计").musicTarget("history.settings")
    }
    private var speedMenu:some View {
        Menu {
            ForEach(Home.speeds,id:\.self){value in
                Button((value==m.playbackRate ? "✓   ":"")+CueClock.speed(value)+(value==1 ? "   原速":"")){
                    m.setSpeed(value)
                }
            }
        }label:{
            HStack(spacing:5) {
                Glyph("speedometer",14);Text(CueClock.speed(m.playbackRate)).monospacedDigit()
                Glyph("chevron.down",9)
            }.frame(width:84,height:28)
            .foregroundColor(m.playbackRate==1 ? ice:seaGlass)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("播放速度  ·  ⌘0 恢复原速").musicTarget("studio.speed")
    }
}

private struct SoundMeters:View {
    @ObservedObject var m:Home
    let space:CGSize
    let compact:Bool
    @StateObject private var scan=SignalScan()
    @State private var visible=true
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var activity
    @State private var unavailable=false
    @State private var generation=0
    private var reduced:Bool {
        still || m.quietGraphics || (!runQA && activity != .key)
    }
    var body:some View {
        let strip=max(136,min(238,space.height*0.37))
        let upper=max(1,space.height-strip)
        let width=space.width
        let left=width*0.403
        let side=max(1,min(upper*(compact ? 0.94:0.95),left*0.92,438))
        let notes=m.notesFor(m.currentTrack.id)
        let duration=m.soundDuration
        let marks=(m.data.passages ?? []).filter{$0.track==notes.id}
        let show=m.liveGraphics && m.playing && visible && !m.opening && (runQA || activity == .key)
        let data=scan.data ?? scan.preview
        let ready=scan.data != nil || (scan.preview?.duration ?? -1)>=m.soundPosition
        let interval=still ? 0.32:(!ready ? 0.25:(reduced ? 0.16:0.06))
        // No global timer and no Home notifications at the graphics rate.
        // SwiftUI invalidates only this instrument, leaving the library untouched.
        TimelineView(.animation(minimumInterval:interval,paused:!show)) { _ in
            let p=m.soundPosition
            let playable=scan.data != nil || (data?.duration ?? -1)>=p
            let f=playable ? data?.frame(at:p):nil
            VStack(spacing:0) {
                HStack(spacing:0) {
                    SignalDial(notes:notes,side:side,frame:f,fraction:p/max(0.01,duration),playing:m.playing)
                        .frame(width:left,height:upper)
                        .accessibilityLabel("当前封面与频谱").musicTarget("studio.dial")
                    VStack(alignment:.leading,spacing:compact ? 6:10) {
                        trackHead(notes,live:playable)
                        if let result=data,playable {
                            SpectralTrail(data:result,position:p,reduced:reduced)
                                .accessibilityLabel("最近一段的音频频谱")
                                .frame(maxHeight:.infinity).musicTarget(scan.data==nil ? "studio.preview":"studio.trail")
                            SignalReadout(frame:f,channels:result.channels)
                                .frame(height:compact ? 17:22)
                        } else {
                            loading.frame(maxWidth:.infinity,maxHeight:.infinity)
                        }
                    }.padding(.leading,space.width*0.023)
                        .padding(.trailing,space.width*0.014)
                        .padding(.top,compact ? 8:upper*0.075)
                        .padding(.bottom,compact ? 9:upper*0.084)
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                }.frame(width:width,height:upper)
                TapeStrip(m:m,peaks:data?.envelope ?? [],duration:duration,position:p,marks:marks,compact:compact)
                    .frame(width:width,height:strip)
            }
        }
        .onAppear {visible=canDraw}
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didChangeOcclusionStateNotification)) {note in
            guard let w=note.object as? NSWindow,w===m.scene?.window else {return}
            visible=canDraw
        }
        .task(id:visible && !m.opening ? generation : -1) {
            if !visible || m.opening {
                // On return, verify the file stamp before reusing the cache.
                scan.cancel()
                return
            }
            guard scan.data==nil else {return}
            do {try await Task.sleep(nanoseconds:170_000_000)} catch {return}
            guard !Task.isCancelled,visible,!m.opening,notes.id==m.currentTrack.id else {return}
            guard let url=m.currentTrack.audioURL(in:m.mix.media) else {unavailable=true;return}
            unavailable=false
            scan.start(url)
        }
        .onDisappear{scan.cancel()}
    }
    private var canDraw:Bool {
        runQA || (m.scene?.window?.occlusionState.contains(.visible)==true && m.scene?.window?.isMiniaturized==false)
    }
    private func trackHead(_ notes:SongNotes,live:Bool)->some View {
        VStack(alignment:.leading,spacing:compact ? 4:7) {
            HStack(spacing:9) {
                if let line=m.library.rows[notes.id] {RecordingQuality(line:line,audio:notes.localAudio)}
                if let channels=(scan.data ?? scan.preview)?.channels {
                    Text(channels==1 ? "单声道":channels==2 ? "立体声":"\(channels) 声道 · 分析前两路")
                        .font(.system(size:11.5,weight:.medium)).foregroundColor(ice.opacity(0.77))
                }
                if live,scan.data==nil,scan.preview != nil {
                    Text("波形 \(Int(100*scan.progress))%").monospacedDigit()
                        .font(.system(size:11.5,weight:.medium)).foregroundColor(seaGlass).lineLimit(1)
                }
            }
            Text(m.currentTrack.title)
                .font(.system(size:min(40,max(24,space.width*0.033)),weight:.semibold))
                .lineLimit(1).minimumScaleFactor(0.64).foregroundColor(Color(0xf7fcfb)).help(m.currentTrack.title)
            Text(m.currentTrack.artist).font(.system(size:compact ? 14:16,weight:.medium))
                .foregroundColor(ice.opacity(0.89)).lineLimit(1).help(m.currentTrack.artist)
        }.fixedSize(horizontal:false,vertical:true)
    }
    private var loading:some View {
        VStack(alignment:.leading,spacing:10) {
            if unavailable || scan.error != nil {
                HStack {
                    Text(scan.error ?? "找不到本地音频")
                    Button("重试"){generation &+= 1}.foregroundColor(seaGlass)
                }
            } else {
                HStack {
                    Text("读取音频波形")
                    Spacer()
                    Text("\(Int(scan.progress*100))%").monospacedDigit()
                }
                ProgressView(value:scan.progress).progressViewStyle(.linear).tint(seaGlass)
            }
        }.font(.system(size:13)).foregroundColor(ice)
    }
}

private struct SignalReadout:View {
    let frame:SignalFrame?
    let channels:Int
    var body:some View {
        HStack(spacing:14) {
            bar(channels>2 ? "1":(channels==1 ? "M":"L"),level:frame?.left ?? 0)
            if channels>1 {bar(channels>2 ? "2":"R",level:frame?.right ?? 0)}
            Spacer(minLength:1)
            let correlation=frame?.correlation ?? 0
            if channels>1 {
                Text("相关度  "+String(format:"%+.2f",correlation))
                    .help("左右声道的相似程度，从反相 −1 到同相 +1")
                    .monospacedDigit().fixedSize()
            }
        }.font(.system(size:11.5,weight:.medium)).foregroundColor(ice.opacity(0.82))
        .accessibilityLabel(channels>2 ? "前两路声道电平":(channels==1 ? "单声道电平":"原始音频左右声道电平"))
    }
    private func bar(_ name:String,level:Float)->some View {
        HStack(spacing:7) {
            Text(name).font(.system(size:11,weight:.semibold,design:.monospaced))
            Canvas { context,area in
                let w=area.width/22
                var path=Path()
                for i in 0..<22 {
                    path.addRoundedRect(in:CGRect(x:CGFloat(i)*w,y:0,width:max(1,w-1.5),height:area.height),cornerSize:CGSize(width:1,height:1))
                }
                context.fill(path,with:.color(ice.opacity(0.17)))
                context.clip(to:Path(CGRect(x:0,y:0,width:area.width*CGFloat(level),height:area.height)))
                context.fill(path,with:.linearGradient(Gradient(colors:[Color(0x5fd3cf),seaGlass,Color.peach]),
                                                       startPoint:.zero,endPoint:CGPoint(x:area.width,y:0)))
            }.frame(maxWidth:144).frame(height:7)
        }
    }
}
