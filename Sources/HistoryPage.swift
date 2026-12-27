import AppKit
import SwiftUI

private let historyMint=Color(0x96efdf)
private let historyMist=Color(0xc9e1e2)
private let historySky=Color(0xa3d9ef)

// Playback clocks can wrap at an hour or day. A listening total never does.
private struct ListeningTime {
    let hours:String,minutes:String,seconds:String
    let clock:String
    init(_ duration:Double) {
        let whole=Int(exactly:duration.rounded(.down)) ?? 0
        let t=max(0,whole)
        hours=t<36000 ? "0\(t/3600)":"\(t/3600)"
        minutes=String(format:"%02d",t/60%60)
        seconds=String(format:"%02d",t%60)
        clock=t==0 && duration>0 ? "不足 1 秒":(t<3600 ? "":hours+":")+minutes+":"+seconds
    }
}

struct HistoryPage:View {
    @ObservedObject var m:Home
    let compact:Bool
    let space:CGSize
    @State private var period=ListeningPeriod.week
    @State private var picked:String?
    private var tight:Bool {compact || space.height<410}
    private var narrow:Bool {space.width<900}
    private var header:CGFloat {tight ? 39:49}
    private var title:Font {.system(size:narrow ? 16:19,weight:.semibold)}

    var body:some View {
        let report=m.listeningReport(period)
        let day=(period == .week || period == .month) ? report.bins.first{$0.id==picked}:nil
        let songs=day.flatMap{DayKey.date($0.id)}.map{m.listeningReport(.today,at:$0).songs} ?? report.songs
        let gap=space.width*0.035
        HStack(spacing:gap) {
            overview(report).frame(width:space.width*0.46)
            LinearGradient(colors:[.clear,historyMist.opacity(0.19),historyMist.opacity(0.19),.clear],
                           startPoint:.top,endPoint:.bottom)
                .frame(width:1).accessibilityHidden(true)
            ranking(songs,day:day).frame(maxWidth:.infinity)
        }
        .foregroundColor(historyMist).font(.system(size:13,weight:.medium))
        .padding(.vertical,tight ? 3:min(22,space.height*0.028))
        .frame(width:space.width,height:space.height)
        .musicTarget("history.page")
    }

    private var rule:some View {Rectangle().fill(historyMist.opacity(0.16)).frame(height:1)}
    private var picker:some View {
        HStack(spacing:0) {
            ForEach(ListeningPeriod.allCases,id:\.rawValue) { item in
                let active=period==item
                ListAction {picked=nil;period=item} label:{
                    Text(item.rawValue).font(.system(size:narrow ? 12:13,weight:active ? .semibold:.regular))
                        .foregroundColor(active ? historyMint:historyMist.opacity(0.86))
                        .fixedSize().padding(.horizontal,narrow ? 9:13).frame(height:header)
                        .overlay(alignment:.bottom) {
                            if active {Capsule().fill(historyMint).frame(height:2).padding(.horizontal,6)}
                        }
                }
                .accessibilityAddTraits(active ? .isSelected:[])
                .musicTarget("history."+String(describing:item))
            }
        }
    }

    private func overview(_ report:ListeningSummary)->some View {
        let time=ListeningTime(report.seconds)
        let size=min(96,space.width*0.094,space.height*0.18)
        return VStack(alignment:.leading,spacing:0) {
            HStack(spacing:4) {
                Text("听歌时长").font(title).foregroundColor(.white).fixedSize()
                Spacer(minLength:0)
                picker
            }.frame(height:header).background(alignment:.bottom){rule}
            (number(time.hours,"时",size)+number(time.minutes,"分",size)+number(time.seconds,"秒",size,last:true))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.35)
                .frame(maxWidth:.infinity,alignment:.leading)
                .padding(.top,space.height*0.04)
                .accessibilityLabel("\(period.rawValue)听歌时长，\(time.hours)小时\(time.minutes)分\(time.seconds)秒")
                .musicTarget("history.time")
            HStack(spacing:8) {
                Glyph("headphones",13)
                Text(period == .today ? "今天听了 \(report.songs.count) 首歌":
                        "听歌 \(report.dayCount) 天  ·  共 \(report.songs.count) 首")
                    .monospacedDigit()
                if !m.recordListening {
                    Spacer(minLength:0)
                    Text("已暂停记录").foregroundColor(historySky)
                        .help("在右上角开启「记录听歌时长」，即可继续记录。")
                } else if m.playing && (m.data.isMuted || m.data.volume<=0) {
                    Spacer(minLength:0)
                    Text("静音中，未计时").foregroundColor(historySky)
                }
            }.font(.system(size:tight ? 12:14)).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundColor(historyMist.opacity(0.88)).padding(.top,tight ? 2:6)
            HistoryChart(bins:report.bins,tight:tight,picked:$picked)
                .id(period).padding(.top,min(48,space.height*0.084))
                .padding(.bottom,tight ? 3:10)
        }
    }

    private func number(_ digits:String,_ unit:String,_ size:CGFloat,last:Bool=false)->Text {
        Text(digits).font(.system(size:size,weight:.medium,design:.rounded))
            .foregroundColor(last ? historyMint:Color(0xf3fbfa)) +
        Text(" "+unit+(last ? "":"   ")).font(.system(size:max(14,size*0.23),weight:.medium))
            .foregroundColor(historyMist.opacity(0.88))
    }

    private func ranking(_ songs:[ListeningRank],day:ListeningBin?)->some View {
        let playable=songs.compactMap{m.library.rows[$0.id]?.canPlay==true ? $0.id:nil}
        let first=playable.first
        return VStack(spacing:0) {
            HStack {
                if let day=day {
                    ListAction {picked=nil} label:{
                        HStack(spacing:7) {
                            Text(day.label+"  常听的歌").font(title).foregroundColor(.white)
                            Glyph("xmark.circle.fill",14).foregroundColor(historySky)
                        }
                    }.help("查看"+period.rawValue+"的排行").musicTarget("history.day.clear")
                } else {Text("最常听的歌").font(title).foregroundColor(.white)}
                Spacer(minLength:6)
                if !playable.isEmpty {
                    ListAction {m.setDialog(.newList(playable))} label:{
                        HStack(spacing:5) {
                            Glyph("text.badge.plus",13)
                            Text("存为歌单").font(.system(size:12.5,weight:.medium))
                        }.foregroundColor(historyMint)
                            .padding(.horizontal,10).frame(height:27)
                            .background(Capsule().fill(historyMint.opacity(0.08)))
                            .overlay(Capsule().strokeBorder(historyMint.opacity(0.22),lineWidth:0.75))
                    }.help("按听歌时长把 \(playable.count) 首可播放的歌存到新歌单")
                        .musicTarget("history.playlist")
                }
            }.frame(height:header).background(alignment:.bottom){rule}
            if songs.isEmpty {
                empty(day)
            } else {
                ScrollView {
                    LazyVStack(spacing:1) {
                        ForEach(songs.indices,id:\.self) { i in
                            let item=songs[i]
                            rank(item,i+1,first:item.id==first,peak:songs[0].seconds).id(item.id)
                        }
                    }.padding(.vertical,tight ? 4:9).padding(.trailing,9)
                }.id(day?.id ?? period.rawValue)
            }
        }
    }

    private func empty(_ day:ListeningBin?)->some View {
        VStack(spacing:tight ? 9:14) {
            let side:CGFloat=tight ? 60:82
            ZStack {
                MusicCover(side:side,number:3).rotationEffect(.degrees(-13)).offset(x:-side*0.72,y:6)
                MusicCover(side:side,number:2).rotationEffect(.degrees(13)).offset(x:side*0.72,y:6)
                MusicCover(seed:"local",side:side)
            }.padding(.bottom,tight ? 11:18)
            Text(day != nil ? "这一天没有听歌记录":(m.recordListening ? "还没有听歌记录":"听歌记录已暂停"))
                .font(.system(size:tight ? 17:20,weight:.semibold)).foregroundColor(.white)
            Text(day != nil ? "再点一次选中的柱子，就能回到整段时间的排行。":
                    (m.recordListening ? "放一首喜欢的歌，听过的歌会按时长排在这里。":
                    "从右上角恢复记录，下次播放时就会继续计时。"))
                .foregroundColor(historyMist.opacity(0.84)).multilineTextAlignment(.center)
                .lineSpacing(4).frame(maxWidth:272)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).musicTarget("history.empty")
    }

    private func rank(_ item:ListeningRank,_ position:Int,first:Bool,peak:Double)->some View {
        let song=m.library.rows[item.id] ?? m.library.bins[item.id]
        let playable=song?.canPlay==true
        let name=song?.title ?? "已移除的歌曲"
        let subtitle=details(song)
        let active=playable && m.currentTrack.id==item.id
        let clock=ListeningTime(item.seconds).clock
        let lead=position==1 && song != nil
        let side=min(space.height*0.26,space.width*0.115,145)
        let row=HStack(spacing:narrow ? 8:12) {
            if lead {
                ZStack(alignment:.leading) {
                    Circle().fill(Color(0x102b33)).overlay(GrooveLight())
                        .overlay(Circle().fill(historySky).scaleEffect(0.37))
                        .overlay(Circle().strokeBorder(historyMist.opacity(0.23),lineWidth:0.8))
                        .frame(width:side*0.96,height:side*0.96).offset(x:side*0.43)
                    Sleeve(notes:m.notesFor(item.id),side:side,jacket:true)
                }.frame(width:side*1.41,alignment:.leading)
                .opacity(playable ? 1:0.62)
                VStack(alignment:.leading,spacing:tight ? 4:6) {
                    HStack(spacing:9) {
                        Text("01").font(.system(size:13,weight:.bold,design:.monospaced))
                        Rectangle().fill(historySky.opacity(0.54)).frame(width:22,height:1)
                        Text(clock).font(.system(size:13,weight:.medium,design:.monospaced))
                    }.foregroundColor(historySky).minimumScaleFactor(0.70)
                    Text(name).font(.system(size:narrow ? 17:21,weight:.semibold))
                        .foregroundColor(active ? historyMint:.white).minimumScaleFactor(0.83)
                    Text(subtitle).font(.system(size:narrow ? 12:13))
                        .foregroundColor(historyMist.opacity(0.84))
                }.frame(maxWidth:.infinity,alignment:.leading)
            } else {
                Text(position<10 ? "0\(position)":"\(position)")
                    .font(.system(size:12,weight:.medium,design:.monospaced))
                    .foregroundColor(position==1 ? historySky:historyMist.opacity(0.70))
                    .frame(width:narrow ? 25:32).minimumScaleFactor(0.65)
                if let line=song {
                    Sleeve(notes:m.notesFor(line.id),side:tight ? 38:46).opacity(playable ? 1:0.62)
                } else {
                    Glyph("music.note",16).frame(width:tight ? 38:46,height:tight ? 38:46)
                        .background(historyMist.opacity(0.09),in:RoundedRectangle(cornerRadius:7))
                }
                VStack(alignment:.leading,spacing:tight ? 3:5) {
                    Text(name).font(.system(size:narrow ? 14:16,weight:.semibold))
                        .foregroundColor(active ? historyMint:.white)
                    Text(subtitle).font(.system(size:12)).foregroundColor(historyMist.opacity(0.78))
                }.frame(maxWidth:.infinity,alignment:.leading)
                VStack(alignment:.trailing,spacing:7) {
                    Text(clock).font(.system(size:narrow ? 12:14,weight:.medium,design:.monospaced))
                        .minimumScaleFactor(0.65).foregroundColor(active ? historyMint:historyMist)
                    GeometryReader { box in
                        Capsule().fill(historyMist.opacity(0.13)).overlay(alignment:.trailing) {
                            Capsule().fill(historyMint.opacity(0.72))
                                .frame(width:box.size.width*CGFloat(peak>0 ? min(1,max(0,item.seconds/peak)):0))
                        }
                    }.frame(height:2)
                }.frame(width:narrow ? 65:82)
            }
            Glyph(active ? m.playSymbol:"play.fill",12)
                .foregroundColor(active ? historyMint:historyMist.opacity(0.78))
                .frame(width:lead ? 31:16,height:lead ? 31:16)
                .background(Circle().fill(historyMist.opacity(lead ? 0.10:0)))
                .opacity(playable ? 1:0)
        }.lineLimit(1).padding(.horizontal,narrow ? 4:8)
            .frame(height:lead ? side+(tight ? 18:30):(tight ? 52:66)).contentShape(Rectangle())
        return Group {
            if playable {
                ListAction {m.playHistory(item.id)} label:{row}
                    .accessibilityLabel((active ? m.playAction:"播放")+"\(name)，\(subtitle)，听歌时长 \(clock)")
                    .musicTarget(first ? "history.first":"history.row")
            } else {row}
        }
        .help(name+"  ·  "+subtitle+"  ·  "+clock)
        .contextMenu {
            if let line=song {
                Button("复制歌名") {
                    NSPasteboard.general.clearContents()
                    let written=NSPasteboard.general.setString(line.title,forType:.string)
                    m.toast(written ? "已复制歌名":"无法复制歌名")
                }
            }
        }
    }

    private func details(_ song:SongLine?)->String {
        guard let song=song else {return "已从曲库移除"}
        let status=song.status == .trash ? "最近删除":song.detail
        let parts=[song.canPlay ? "":status,song.artist,song.album].filter{!$0.isEmpty}
        return parts.isEmpty ? "未知歌手":parts.joined(separator:"  ·  ")
    }
}

private struct HistoryChart:View {
    let bins:[ListeningBin]
    let tight:Bool
    @Binding var picked:String?
    @State private var hovered:String?

    var body:some View {
        let peak=bins.max{$0.seconds<$1.seconds}
        let selected=bins.first{$0.id==hovered} ?? bins.first{$0.id==picked} ?? peak
        let active=(peak?.seconds ?? 0)>0 || hovered != nil || picked != nil
        VStack(spacing:tight ? 8:14) {
            HStack(spacing:7) {
                if active,let entry=selected {
                    Circle().fill(historySky).frame(width:6,height:6)
                    if entry.id==peak?.id && entry.seconds>0 {
                        Text("听得最久").foregroundColor(historySky)
                    }
                    Text(entry.detail)
                    Spacer(minLength:2)
                    Text(ListeningTime(entry.seconds).clock)
                        .font(.system(size:13,weight:.medium,design:.monospaced)).foregroundColor(.white)
                } else {
                    Text("听歌分布")
                    Spacer()
                }
            }.font(.system(size:tight ? 12:13)).lineLimit(1).minimumScaleFactor(0.72)
                .frame(height:20).musicTarget("history.detail")
            GeometryReader { area in
                let step=area.size.width/CGFloat(max(1,bins.count))
                let stride=max(1,Int(ceil(47/max(1,step))))
                let height=max(1,area.size.height-25)
                ZStack(alignment:.topLeading) {
                    ForEach(0..<3,id:\.self) { i in
                        Path { path in
                            let y=height*CGFloat(i)/2
                            path.move(to:CGPoint(x:0,y:y))
                            path.addLine(to:CGPoint(x:area.size.width,y:y))
                        }.stroke(historyMist.opacity(0.18),style:StrokeStyle(lineWidth:0.8,dash:i==2 ? []:[3,4]))
                    }
                    HStack(spacing:0) {
                        ForEach(bins.indices,id:\.self) { i in
                            let bin=bins[i]
                            let chosen=active && selected?.id==bin.id
                            ListAction {picked=picked==bin.id ? nil:bin.id} label:{
                                bar(bin.seconds,peak:peak?.seconds ?? 0,width:step,height:height,chosen:chosen)
                                    .frame(width:step,height:area.size.height,alignment:.top)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { over in
                                if over {hovered=bin.id} else if hovered==bin.id {hovered=nil}
                            }
                            .accessibilityLabel(bin.detail+"，"+ListeningTime(bin.seconds).clock)
                            .accessibilityAddTraits(chosen ? .isSelected:[])
                            .musicTarget("history.bin.\(i)")
                        }
                    }
                    ForEach(bins.indices,id:\.self) { i in
                        if i==bins.count-1 || (i%stride==0 && bins.count-1-i>=stride) {
                            Text(bins[i].label).font(.system(size:11,weight:.medium,design:.monospaced))
                                .foregroundColor(active && selected?.id==bins[i].id ? historySky:historyMist.opacity(0.78))
                                .fixedSize()
                                .position(x:min(area.size.width-18,max(18,(CGFloat(i)+0.5)*step)),y:height+16)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }

    private func bar(_ seconds:Double,peak:Double,width:CGFloat,height:CGFloat,chosen:Bool)->some View {
        let w=min(38,width*0.61)
        let color=chosen ? historySky:historyMint
        let fill=peak>0 ? max(3,height*CGFloat(seconds/peak)):0
        let shape=RoundedRectangle(cornerRadius:min(5,w/2),style:.continuous)
        return ZStack(alignment:.bottom) {
            shape.fill(chosen ? color.opacity(0.12):historyMist.opacity(0.048))
            if seconds>0 {
                shape.fill(LinearGradient(colors:[color,color.opacity(0.43)],startPoint:.top,endPoint:.bottom))
                    .frame(height:fill)
            } else {
                Capsule().fill(chosen ? color:historyMist.opacity(0.36)).frame(height:2)
            }
        }.frame(width:w,height:height)
    }
}
