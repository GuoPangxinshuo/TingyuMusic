import SwiftUI
import Combine
import AVFoundation

struct Sleeve:View {
    let notes:SongNotes
    let side:CGFloat
    var jacket=false
    var body:some View {
        // Each song owns its image task. Even several skips in one display
        // refresh cannot display a stale cover on the newly selected row.
        SleeveImage(notes:notes,side:side,jacket:jacket).id(notes.artKey)
    }
}

private struct SleeveImage:View {
    let notes:SongNotes
    let side:CGFloat
    let jacket:Bool
    @State private var picture:NSImage?
    @ViewBuilder private var artwork:some View {
        if let image=picture {
            Image(nsImage:image).resizable().interpolation(.high).scaledToFill()
        } else {
            Image(decorative:RecordArt.sleeves[RecordArt.number(notes.id)],scale:1)
                .interpolation(.none).resizable()
        }
    }
    var body:some View {
        ZStack {
            if jacket {
                // Large sleeves have a folded spine and a fine paper edge.
                // Use the same silhouette for local art and bundled artwork.
                let edge=RoundedRectangle(cornerRadius:side*0.029,style:.continuous)
                artwork.frame(width:side,height:side)
                    .overlay(alignment:.leading) {
                        LinearGradient(colors:[.black.opacity(0.16),.white.opacity(0.17),.clear,
                                               .black.opacity(0.14),.white.opacity(0.09),.clear],
                                       startPoint:.leading,endPoint:.trailing)
                            .frame(width:side*0.036)
                    }
                    .clipShape(edge)
                    .overlay(edge.strokeBorder(LinearGradient(colors:[.white.opacity(0.55),.white.opacity(0.10),
                                                                       .white.opacity(0.30)],
                                                               startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:1))
                    .shadow(color:.black.opacity(0.32),radius:side*0.046,x:side*0.015,y:side*0.03)
                    .shadow(color:.black.opacity(0.24),radius:3,x:2,y:2)
            } else if picture != nil {
                let edge=RoundedRectangle(cornerRadius:min(17,side*0.15),style:.continuous)
                artwork.frame(width:side,height:side)
                    .clipShape(edge)
                    .overlay(edge.stroke(Color.white.opacity(0.21),lineWidth:1))
                    .shadow(color:.black.opacity(0.36),radius:side*0.08,y:side*0.03)
            } else {
                MusicCover(seed:notes.id,side:side)
            }
        }.frame(width:side,height:side)
            .task {
                let result=await notes.cover(side:side)
                guard !Task.isCancelled else {return}
                picture=result
            }.onDisappear{picture=nil}
    }
}

struct SleeveShading:View {
    var body:some View {
        ZStack {
            LinearGradient(stops:[
                .init(color:.clear,location:0),
                .init(color:Color(0x13303c).opacity(0.08),location:0.29),
                .init(color:Color(0x102838).opacity(0.66),location:0.53),
                .init(color:Color(0x142f3d).opacity(0.57),location:1)
            ],startPoint:.leading,endPoint:.trailing)
            LinearGradient(stops:[
                .init(color:Color(0x112a38).opacity(0.45),location:0),
                .init(color:.clear,location:0.30),
                .init(color:.clear,location:0.59),
                .init(color:Color(0x112a38).opacity(0.47),location:1)
            ],startPoint:.top,endPoint:.bottom)
        }.allowsHitTesting(false)
    }
}

struct NowPlaying:View {
    @ObservedObject var m:Home
    let compact:Bool
    @State private var loaded:String?
    @State private var sheet=LyricSheet()
    private var prefersInfo:Bool {m.listening.songDetails}
    var current:SongLine? {m.library.rows[m.currentTrack.id]}
    var key:String {m.currentTrack.id+"-"+String(m.listening.notesRevision)}
    private var hasLyrics:Bool {loaded==key && sheet.hasText}
    private var synced:Bool {hasLyrics && sheet.cues.count>1}
    // Many instrumentals carry a single descriptive line. It belongs
    // with the album details and does not need a synchronised lyric view.
    private var annotation:String? {
        guard hasLyrics,!synced,sheet.staticLines.count<=1,
              let text=sheet.cues.first?.text ?? sheet.staticLines.first,
              text.count<=32,!text.contains("\n") else {return nil}
        return text
    }
    private var canFlip:Bool {hasLyrics && annotation==nil}
    private var showsSheet:Bool {canFlip && !prefersInfo}
    var body:some View {
        ZStack {
            if m.listening.choosingScene {
                SceneryPicker(m:m,compact:compact).transition(.opacity)
            } else if m.listening.panorama {
                PanoramaListening(m:m,compact:compact,sheet:synced ? sheet:LyricSheet(),songKey:key)
                    .transition(.opacity)
            } else {
                recordPage.transition(.opacity)
            }
        }.task(id:key) {
            let id=key,notes=m.notesFor(m.currentTrack.id)
            let track=await notes.lyrics()
            if !Task.isCancelled && id==key {sheet=track;loaded=id}
        }
    }
    private var recordPage:some View {
        GeometryReader {area in
            let width=min(1440,area.size.width)
            let top:CGFloat=compact ? 43:50
            let bottom:CGFloat=compact ? 19:27
            let height=area.size.height-top-bottom
            let available=showsSheet ? height-(compact ? 98:113):height*0.82
            let side=max(1,min(376,width*0.289,available).rounded(.down))
            VStack(spacing:0) {
                head(width>=1000).frame(height:top)
                HStack(spacing:0) {
                    record(side).frame(width:width*0.49)
                    Group {
                        if showsSheet && synced {
                            LyricView(m:m,sheet:sheet,compact:compact).id(key).musicTarget("player.cues")
                        } else if showsSheet {
                            staticLyrics.musicTarget("player.static")
                        } else {
                            songInfo(titleSize:min(43,max(30,width*0.035)),nextWidth:min(390,width*0.36))
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                        .padding(.leading,width*0.026).padding(.trailing,width*0.06)
                }.frame(width:width).padding(.bottom,bottom)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    private var returnTitle:String {m.shelfName}
    private var flipButton:some View {
        let title=showsSheet ? "歌曲信息":"查看歌词"
        let hint=showsSheet ? "查看歌曲信息和下一首":(synced ? "查看同步歌词":"查看歌词全文")
        return Button {
            m.changeMusicView(0.18){m.listening.songDetails.toggle()}
        } label:{
            HStack(spacing:5) {
                Glyph(showsSheet ? "info.circle":"as.lyrics",15)
                Text(title)
            }.padding(.horizontal,7).frame(height:30).fixedSize()
        }.accessibilityLabel(Text(title)).accessibilityHint(Text(hint))
            .help(hint).musicTarget("player.flip")
    }
    func head(_ spacious:Bool)->some View {
        HStack(spacing:8) {
            HStack(spacing:spacious ? 8:4) {
                DirectoryButton(m: m)
                Button{m.showPlayer(false)}label:{
                    HStack(spacing:4){Glyph("chevron.down",12);Text(returnTitle)}
                        .padding(.horizontal,7).frame(height:30)
                }.musicTarget("player.back").help("回到"+returnTitle+"  Esc")
                if canFlip {
                    Rectangle().fill(.white.opacity(0.19)).frame(width:1,height:14).accessibilityHidden(true)
                    flipButton
                }
            }.clipped().floatingTools()
            Spacer(minLength:4)
            HStack(spacing:spacious ? 8:4) {
                SceneryButton(m:m)
                if showsSheet && synced {
                    Menu {
                        Button(m.data.lyricLight == false ? "打开逐字流光":"关闭逐字流光") {
                            m.data.lyricLight = m.data.lyricLight == false
                        }
                        Divider()
                        Button("歌词提前 0.5 秒"){m.setLyricDelay(m.lyricDelay-0.5)}
                        Button("歌词推迟 0.5 秒"){m.setLyricDelay(m.lyricDelay+0.5)}
                        Button("恢复原时间"){m.setLyricDelay(0)}.disabled(m.lyricDelay==0)
                    }label:{
                        HStack(spacing:6){
                            Glyph("timer",13)
                            Text(m.lyricDelay==0 ? "歌词设置":String(format:"%+.1f 秒",m.lyricDelay)).monospacedDigit()
                        }.foregroundColor(.milk).frame(height:29)
                    }.menuStyle(.borderlessButton).frame(width:101).help("开关逐字流光、校准歌词时间")
                }
                Button{m.pickLyrics()}label:{
                    HStack(spacing:6){Glyph("as.lyrics",16);Text(hasLyrics ? "更换歌词":"导入歌词")}
                        .padding(.horizontal,7).frame(height:30)
                }.help("选择本机的 LRC 或 YRC 文件")
                Tool("house","回到首页",16){m.open(nil)}
                PlayerFullButton(m:m)
            }.floatingTools()
        }.font(.system(size:13,weight:.medium)).foregroundColor(.waterText).padding(.horizontal,compact ? 16:20)
            .overlay {
                if spacious {
                    HStack(spacing:8) {
                        Glyph(m.opening ? "hourglass":(m.playing ? "as.record":"pause.fill"),14).foregroundColor(.waterSoft)
                        Text(m.opening ? "正在读取":(m.playing ? "正在播放":"已暂停"))
                            .font(.system(size:12,weight:.medium)).foregroundColor(.waterSoft)
                    }.shadow(color:.black.opacity(0.65),radius:1.4,y:0.7).allowsHitTesting(false)
                }
            }
    }
    func record(_ side:CGFloat)->some View {
        VStack(spacing:compact ? 14:20) {
            ZStack(alignment:.leading) {
                GlassRecord(position:m.soundPosition,duration:m.soundDuration,
                            rate:m.visualRate)
                    .frame(width:side*0.94,height:side*0.94).offset(x:side*0.425)
                Sleeve(notes:m.notesFor(m.currentTrack.id),side:side,jacket:true)
                    .musicTarget("player.jacket")
                    .contextMenu {
                        if current?.status == .local {
                            Button("从网易云匹配封面和歌词…"){m.setDialog(.lookup(m.currentTrack.id))}
                            Divider()
                            Button("选择歌曲封面…"){m.pickSongCover(m.currentTrack.id)}
                        }
                        Button(hasLyrics ? "更换歌词…":"导入歌词…"){m.pickLyrics()}
                    }
            }.frame(width:side*1.365,height:side,alignment:.leading)
            if showsSheet {
                VStack(spacing:5) {
                    Text(m.currentTrack.title).font(.system(size:compact ? 18:21,weight:.semibold)).lineLimit(1)
                        .help(m.currentTrack.title)
                    ArtistLink(m:m,name:m.currentTrack.artist).font(.system(size:13)).foregroundColor(.muted).lineLimit(1)
                    if let line=current {
                        RecordingQuality(line:line,audio:m.notesFor(line.id).localAudio)
                    }
                }.frame(maxWidth:side*1.36)
                    .shadow(color:.black.opacity(0.65),radius:4,y:1)
                    .background {
                        // Keep bright windows in the coastal scene from
                        // washing out the artist name below the sleeve.
                        EllipticalGradient(colors:[Color(0x0e293a).opacity(0.64),.clear],
                                           startRadiusFraction:0.16,endRadiusFraction:0.5)
                            .padding(.horizontal,-24).padding(.vertical,-14)
                            .allowsHitTesting(false)
                    }
            }
        }.padding(.leading,10)
    }
    private var staticLyrics:some View {
        let lines=sheet.cues.isEmpty ? sheet.staticLines:sheet.cues.map(\.text)
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:compact ? 13:17) {
                ForEach(lines.indices,id:\.self) { i in
                    Text(lines[i]).font(.system(size:compact ? 16:18,weight:.medium))
                        .lineSpacing(4).foregroundColor(.milk)
                        .fixedSize(horizontal:false,vertical:true)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }.padding(.horizontal,11).padding(.vertical,18)
        }.id(key)
    }
    var next:SongLine? {
        let ids=m.navigationOrder
        guard !m.data.repeatOne,ids.count>1,let i=ids.firstIndex(of:m.currentTrack.id) else {return nil}
        return m.library.rows[ids[(i+1)%ids.count]]
    }
    func songInfo(titleSize:CGFloat,nextWidth:CGFloat)->some View {
        VStack(alignment:.leading,spacing:compact ? 9:12) {
            if let line=current {
                HStack(spacing:9) {
                    RecordingQuality(line:line,audio:m.notesFor(line.id).localAudio)
                    Text(DayKey.timer(Int(line.seconds))).font(.system(size:12,weight:.medium)).monospacedDigit().foregroundColor(.muted)
                }
                Text(line.title).font(.system(size:titleSize,weight:.semibold)).lineLimit(2).minimumScaleFactor(0.75)
                    .foregroundColor(Color(0xf7fffe)).fixedSize(horizontal:false,vertical:true)
                    .padding(.top,compact ? 3:5).help(line.title)
                ArtistLink(m:m,name:line.artist).font(.system(size:compact ? 16:18,weight:.medium)).lineLimit(2)
                    .foregroundColor(.milk)
                if !line.album.isEmpty && line.album != line.title {
                    Text(line.album).font(.system(size:compact ? 13:14)).lineLimit(1).foregroundColor(.muted).help(line.album)
                }
            }
            if let text=annotation {
                Text(text).font(.system(size:compact ? 13:14)).lineSpacing(2)
                    .foregroundColor(.peach).fixedSize(horizontal:false,vertical:true)
                    .musicTarget("player.static")
            }
            if let item=next {
                VStack(alignment:.leading,spacing:8){
                    Text("接下来").font(.system(size:12,weight:.medium)).foregroundColor(.muted).tracking(1)
                    Button{m.skip(1)}label:{
                        HStack(spacing:11) {
                            Sleeve(notes:m.notesFor(item.id),side:39)
                            VStack(alignment:.leading,spacing:3) {
                                Text(item.title).font(.system(size:14,weight:.medium)).lineLimit(1)
                                Text(item.artist).font(.system(size:12)).lineLimit(1).foregroundColor(.muted)
                            }
                            Spacer(minLength:4)
                            Glyph("forward.end.fill",14).foregroundColor(.waterLight)
                        }.padding(.vertical,10).padding(.leading,10).padding(.trailing,16)
                        .shadow(color:.black.opacity(0.50),radius:1.5,y:0.7)
                        .background(DeckGlass(radius:17,toolbar:true))
                    }.help("播放下一首").musicTarget("player.next")
                }.padding(.top,compact ? 14:22).frame(maxWidth:nextWidth)
            }
        }
    }
}

private struct LyricView:View {
    @ObservedObject var m:Home
    let sheet:LyricSheet
    let compact:Bool
    @State private var cursor:Int?
    @State private var returnToLine=0
    @State private var lastCentered:Int?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var position:Double {m.soundPosition}
    // A translation or second voice can share the same time tag. Keep
    // the entire cue together as a single tap and calibration target.
    private func cue(_ row:LyricCue,active:Bool)->some View {
        let text=row.text
        let parts=text.split(separator:"\n",maxSplits:1,omittingEmptySubsequences:false)
        let primary=String(parts.first ?? "")
        let lit=active && m.data.lyricLight != false && !reduced
        let duration=active ? sheet.sweepLength(row,trackEnd:m.soundDuration-m.lyricDelay):1
        let elapsed=active ? position-row.time-m.lyricDelay:0
        let rate=lit ? m.visualRate:0
        return VStack(alignment:.leading,spacing:3) {
            LyricLight(row:row,text:primary,size:compact ? 17:20,active:active,
                       lit:lit,seconds:elapsed,length:duration,rate:rate,low:m.quietGraphics)
                .frame(maxWidth:.infinity,alignment:.leading).allowsHitTesting(false)
                .accessibilityElement(children:.ignore).accessibilityLabel(Text(primary))
            if parts.count>1 {
                Text(String(parts[1])).font(.system(size:compact ? 14:16))
                    .foregroundColor(active ? Color.milk.opacity(0.92):Color.muted.opacity(0.80))
            }
        }.lineSpacing(3).multilineTextAlignment(.leading)
    }
    var body:some View {
        GeometryReader{area in
            ScrollViewReader{proxy in
                ScrollView(showsIndicators:false) {
                    LazyVStack(alignment:.leading,spacing:4) {
                        ForEach(sheet.cues){line in
                            let active=cursor==line.id
                            // Use the same first-click handling as the other scrollable lists.
                            ListAction{
                                m.seek(line.time+m.lyricDelay)
                                cursor=line.id;returnToLine &+= 1
                            }label:{
                                cue(line,active:active)
                                    .fixedSize(horizontal:false,vertical:true)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                                    .padding(.vertical,compact ? 8:10).padding(.horizontal,11)
                                    .background {
                                        if active {
                                            RoundedRectangle(cornerRadius:12,style:.continuous)
                                                .fill(LinearGradient(colors:[Color(0x98e4d8).opacity(0.15),Color(0xbbece8).opacity(0.034)],startPoint:.leading,endPoint:.trailing))
                                                .allowsHitTesting(false)
                                        }
                                    }.contentShape(Rectangle())
                            }.help("点按跳到 "+DayKey.timer(Int(max(0,line.time+m.lyricDelay)))+"，右键循环、收藏或校准")
                                .contextMenu{
                                    Button("循环听这一句"){m.loopLine(sheet,line)}
                                    Button("收藏这一句"){m.saveLine(sheet,line)}
                                    if m.activePhrase != nil {Button("关闭片段循环"){m.clearPhrase()}}
                                    Divider()
                                    Button("将这句对齐当前进度"){m.setLyricDelay(position-line.time);cursor=line.id}
                                    Button("恢复原时间"){m.setLyricDelay(0)}
                                }
                                #if TEST_ROOM
                                .musicTarget((active ? "cue.current.":"cue.other.")+String(line.id))
                                #endif
                                .id(line.id)
                        }
                    }.padding(.vertical,area.size.height*0.43)
                }
                .mask(LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.white,location:0.16),.init(color:.white,location:0.84),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom))
                .modifier(LyricClock(m:m,sheet:sheet,cursor:$cursor))
                .onChange(of:cursor){value in
                    // Enter at the current verse immediately. Reserve the
                    // short glide for consecutive lines, not long seeks.
                    let near=lastCentered.map{abs($0-(value ?? 0))<4} ?? false
                    lastCentered=value
                    let length=value.flatMap{sheet.cues.indices.contains($0) ? sheet.sweepLength(sheet.cues[$0],trackEnd:m.soundDuration-m.lyricDelay):nil} ?? 1
                    let glide=min(0.46,max(0.12,length*0.48/max(0.5,m.playbackRate)))
                    withAnimation(reduced || !near ? nil:.timingCurve(0.23,0.79,0.28,1,duration:glide)){
                        proxy.scrollTo(value ?? 0,anchor:.center)
                    }
                }
                .onChange(of:returnToLine){_ in proxy.scrollTo(cursor ?? 0,anchor:.center)}
            }
        }
    }
}

// The player, panorama and captions share a timing source. There is no whole-screen
// animation clock, and the inactive presentation owns no running task.
private struct LyricClock:ViewModifier {
    @ObservedObject var m:Home
    let sheet:LyricSheet
    @Binding var cursor:Int?
    var desktop=false
    @State private var restarted=0
    private var visible:Bool {desktop || m.liveGraphics}
    private var rate:Double {visible && m.playing && !m.opening ? m.playbackRate:0}
    var position:Double {m.soundPosition}
    private struct Timing:Equatable {
        let live:Bool
        let restarted:Int
        let seek:Int
        let delay:Double
        let rate:Double
    }
    func body(content:Content)->some View {
        content
            // A single-track repeat publishes playing=true twice in a row,
            // without changing either the file identity or the seek counter.
            .onReceive(m.$playing.dropFirst()) {next in
                if next && m.playing {restarted &+= 1}
            }
            .task(id:Timing(live:visible,restarted:restarted,seek:m.seekRevision,delay:m.lyricDelay,rate:rate)) {
                guard visible else {return}
                cursor=sheet.active(at:position,delay:m.lyricDelay)
                guard m.playing && !m.opening else {return}
                // Sleep towards the next line rather than sampling at 8 Hz.
                // The active line itself is animated by a small Core Animation mask.
                while !Task.isCancelled && visible && m.playing {
                    let next=(cursor ?? -1)+1
                    guard sheet.cues.indices.contains(next) else {break}
                    let left=(sheet.cues[next].time+m.lyricDelay-position)/max(0.5,m.playbackRate)
                    let limit=desktop || m.immersiveMusic ? 30:(m.quietGraphics ? 0.70:0.42)
                    let interval=max(0.025,min(limit,left))
                    do {try await Task.sleep(nanoseconds:UInt64(interval*1e9))} catch {break}
                    guard !Task.isCancelled,visible,m.playing else {break}
                    let active=sheet.active(at:position,delay:m.lyricDelay)
                    if cursor != active {cursor=active}
                }
            }
            .onChange(of:m.data.savedSeconds){_ in if !m.playing {cursor=sheet.active(at:position,delay:m.lyricDelay)}}
    }
}

private struct PanoramaListening:View {
    @ObservedObject var m:Home
    let compact:Bool
    let sheet:LyricSheet
    let songKey:String
    private var hideLine:Bool {!m.listening.panoramaLyrics}
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:18) {
                if !m.sidebarPresented { DirectoryButton(m: m).floatingTools() }
                ListAction {m.showPanorama(false)} label:{
                    HStack(spacing:6) {Glyph("chevron.left",12);Text("返回唱片")}
                        .padding(.horizontal,6).frame(height:30).contentShape(Rectangle())
                }.help("返回唱片和完整歌词  Esc").musicTarget("panorama.back").floatingTools()
                Spacer()
                HStack(spacing:12) {
                    if sheet.cues.count>1 {
                        ListAction {m.changeMusicView(0.18){m.listening.panoramaLyrics.toggle()}} label:{
                            HStack(spacing:6){
                                Glyph("as.lyrics",16)
                                Text(hideLine ? "显示歌词":"隐藏歌词")
                            }.frame(height:30).contentShape(Rectangle())
                        }.musicTarget("panorama.toggle")
                    }
                    SceneryButton(m:m)
                    PlayerFullButton(m:m)
                }.floatingTools()
            }.foregroundColor(.waterText).font(.system(size:13,weight:.medium))
                .padding(.horizontal,compact ? 17:25).frame(height:compact ? 43:50)
            Spacer(minLength:0)
            if !hideLine,sheet.cues.count>1 {
                PanoramaLine(m:m,sheet:sheet,compact:compact).id(songKey)
                    .padding(.horizontal,compact ? 43:76)
                    .padding(.bottom,compact ? 26:40)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).musicTarget("panorama.page")
    }
}

private struct PanoramaLine:View {
    @ObservedObject var m:Home
    let sheet:LyricSheet
    let compact:Bool
    @State private var cursor:Int?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private func phrase(_ row:LyricCue)->some View {
        let parts=row.text.split(separator:"\n",maxSplits:1)
        let text=String(parts.first ?? "")
        let lit=m.data.lyricLight != false && !reduced
        let length=sheet.sweepLength(row,trackEnd:m.soundDuration-m.lyricDelay)
        let elapsed=m.soundPosition-row.time-m.lyricDelay
        let rate=lit ? m.visualRate:0
        let size:CGFloat=text.count>160 ? (compact ? 16:19):(compact ? 22:27)
        return VStack(spacing:5) {
            LyricLight(row:row,text:text,size:size,active:true,lit:lit,
                       seconds:elapsed,length:length,rate:rate,low:m.quietGraphics,centered:true)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityElement(children:.ignore).accessibilityLabel(Text(text))
            if parts.count>1 {
                Text(String(parts[1])).font(.system(size:compact ? 14:17))
                    .lineLimit(2).multilineTextAlignment(.center).foregroundColor(.milk)
            }
        }.shadow(color:.black.opacity(0.70),radius:3,y:1)
            .frame(maxWidth:1040)
            .background {
                EllipticalGradient(colors:[Color(0x08111f).opacity(0.45),.clear],
                                   startRadiusFraction:0.08,endRadiusFraction:0.5)
                    .padding(.vertical,-24).allowsHitTesting(false)
            }.musicTarget("panorama.cue")
    }
    var body:some View {
        ZStack {
            if let i=cursor,sheet.cues.indices.contains(i) {
                phrase(sheet.cues[i]).id(i).transition(.opacity)
            } else {
                Color.clear.frame(height:1)
            }
        }.frame(maxWidth:.infinity)
            .animation(reduced || m.quietGraphics ? nil:.easeOut(duration:0.14),value:cursor)
            .modifier(LyricClock(m:m,sheet:sheet,cursor:$cursor))
    }
}

// Cinema and the floating captions use the same calibrated, local lyric file.
// The second line gives priority to a translation, then the next sung phrase.
struct CinemaButton:View {
    @ObservedObject var m:Home
    var body:some View {
        let on=m.data.extras.cinema
        return ListTool("as.lyrics",on ? "隐藏双行歌词":"显示双行歌词",16) {
            m.configure{$0.cinema.toggle()}
        }
        .foregroundColor(on ? Color(0xbbf3e9):.waterText)
        .musicTarget("cinema.toggle")
    }
}

struct CinemaLyrics:View {
    @ObservedObject var m:Home
    var body:some View {
        GeometryReader {area in
            let size=min(50,max(26,area.size.width*0.028))
            let foot=max(24,area.size.height*0.135-(m.fullControls ? 46:0))
            CaptionSource(m:m,size:size,desktop:false)
                .frame(maxWidth:min(1540,area.size.width*0.84))
                .padding(.bottom,foot)
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom)
        }
        .allowsHitTesting(false)
        .musicTarget("cinema.pair")
    }
}

struct DesktopLyrics:View {
    @ObservedObject var m:Home
    var body:some View {
        CaptionSource(m:m,size:CGFloat(m.data.extras.captionSize),desktop:true)
            .padding(.horizontal,12)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .accessibilityHint(m.data.extras.passClicks ? "已开启鼠标穿透":"拖动调整位置，双击穿透，右键收起")
    }
}

private struct CaptionSource:View {
    @ObservedObject var m:Home
    let size:CGFloat
    let desktop:Bool
    @State private var loaded:String?
    @State private var sheet=LyricSheet()
    private var key:String {m.currentTrack.id+"-"+String(m.listening.notesRevision)}

    var body:some View {
        Group {
            if loaded==key,!sheet.cues.isEmpty {
                TimedPair(m:m,sheet:sheet,size:size,desktop:desktop).id(key)
            } else if loaded==key {
                CaptionCredits(track:m.currentTrack,size:size)
            } else {
                Color.clear.frame(height:1)
            }
        }
        .task(id:key) {
            let token=key
            let notes=m.notesFor(m.currentTrack.id)
            let result=await notes.lyrics()
            guard !Task.isCancelled,token==key else {return}
            sheet=result
            loaded=token
        }
    }
}

private struct CaptionCredits:View {
    let track:Tune
    let size:CGFloat
    var body:some View {
        VStack(spacing:size*0.27) {
            Text(track.title).font(.system(size:size,weight:.semibold)).foregroundColor(.white)
            Text(track.artist).font(.system(size:size*0.65,weight:.medium)).foregroundColor(.white.opacity(0.93))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.52)
        .shadow(color:.black.opacity(0.96),radius:2,y:1)
        .shadow(color:.black.opacity(0.75),radius:4)
    }
}

private struct TimedPair:View {
    @ObservedObject var m:Home
    let sheet:LyricSheet
    let size:CGFloat
    let desktop:Bool
    @State private var cursor:Int?
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func companion(_ row:LyricCue)->String {
        let parts=row.text.split(separator:"\n")
        if parts.count>1 {return String(parts[1])}
        let next=row.id+1
        guard sheet.cues.indices.contains(next) else {return ""}
        return String(sheet.cues[next].text.prefix(while:{$0 != "\n"}))
    }
    private func lines(_ row:LyricCue)->some View {
        let text=String(row.text.prefix(while:{$0 != "\n"}))
        let lit=m.data.lyricLight != false && !reduced
        let length=sheet.sweepLength(row,trackEnd:m.soundDuration-m.lyricDelay)
        let elapsed=m.soundPosition-row.time-m.lyricDelay
        let running=m.playing && !m.opening && (desktop || m.liveGraphics)
        let rate=lit && running ? m.playbackRate:0
        let second=companion(row)
        return VStack(spacing:size*0.17) {
            LyricLight(row:row,text:text,size:size,active:true,lit:lit,
                       seconds:elapsed,length:length,rate:rate,low:m.quietGraphics,
                       centered:true,caption:true)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityElement(children:.ignore).accessibilityLabel(Text(text))
                .musicTarget("cinema.current")
            Text(second)
                .font(.system(size:size*0.66,weight:.medium))
                .lineLimit(1).minimumScaleFactor(0.55)
                .foregroundColor(.white.opacity(desktop ? 0.96:0.84))
                .shadow(color:.black,radius:1.6,y:0.75)
                .shadow(color:.black.opacity(0.88),radius:3)
                .frame(height:size*0.96)
        }
    }
    var body:some View {
        ZStack {
            if let index=cursor,sheet.cues.indices.contains(index) {
                lines(sheet.cues[index]).id(index).transition(.opacity)
            } else {
                CaptionCredits(track:m.currentTrack,size:size).transition(.opacity)
            }
        }
        .frame(maxWidth:.infinity)
        .animation(reduced || m.quietGraphics ? nil:.easeOut(duration:0.13),value:cursor)
        .modifier(LyricClock(m:m,sheet:sheet,cursor:$cursor,desktop:desktop))
    }
}
