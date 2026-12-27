import SwiftUI
import AppKit

enum HomeCollection:String {
    case recent, likes, inbox, allNew
}

extension Home {
    var inboxIDs:[String] {
        let index=library
        if let batch=data.newSongIDs {
            // Keep the original batch in the save so restoring a deleted
            // track also restores its place. Never surface an unavailable file.
            return batch.filter{index.rows[$0]?.status == .local}
        }
        // Upgrades have no batch history. Show the most recent local additions
        // without writing a synthetic batch to the user's library.
        let latest=index.lines(.local,order:.latest).lazy.filter{$0.status == .local}
        return Array(latest.prefix(20)).map(\.id)
    }
}

struct NewSongInbox:View {
    @ObservedObject var m:Home
    @Environment(\.accessibilityReduceTransparency) private var solid
    private let ice=Color(0xcbf4ff)

    var body:some View {
        let ids=m.inboxIDs
        let shape=RoundedRectangle(cornerRadius:20,style:.continuous)
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:3) {
                    Text("新歌收件箱").font(.system(size:19,weight:.semibold))
                    Text((m.data.newSongIDs == nil ? "最近添加":"上次新增")+" · \(ids.count) 首")
                        .font(.system(size:12)).foregroundColor(ice)
                }
                Spacer()
                if ids.count>1,let first=ids.first {
                    Button {m.playID(first,queue:ids,source:"inbox")} label:{
                        Label("播放全部",systemImage:"play.fill").font(.system(size:13,weight:.medium))
                            .padding(.horizontal,13).frame(height:32).seaControl(16)
                    }.musicTarget("inbox.playAll")
                }
                Button {m.changeMusicView(0.16){m.homeCollection = .inbox}} label:{
                    HStack(spacing:5) {
                        Text("收起").font(.system(size:13,weight:.medium))
                        Glyph("chevron.up",11)
                    }.padding(.horizontal,9).frame(height:32)
                }.help("收起新歌收件箱  Esc").musicTarget("inbox.close")
            }.padding(.horizontal,6)
            Rectangle().fill(Color.white.opacity(0.21)).frame(height:1)
            if ids.isEmpty {
                Button {m.visit(.importMusic)} label:{
                    Label("导入音乐",systemImage:"square.and.arrow.down")
                        .font(.system(size:15,weight:.medium)).padding(12)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:3) {
                        ForEach(ids,id:\.self) {id in
                            if let song=m.library.rows[id] {
                                InboxSong(m:m,song:song,side:41,cardWidth:nil)
                            }
                        }
                    }.padding(.trailing,7)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .padding(16)
        .background(shape.fill(Color(0x052743).opacity(solid ? 1:0.72)))
        .overlay(shape.strokeBorder(Color.white.opacity(0.34),lineWidth:1).allowsHitTesting(false))
        .musicTarget("inbox.list")
    }
}

// Only visible songs load artwork and lyrics. Display the real image used
// for the check, so an embedded cover is read once and never marked missing.
struct InboxSong:View {
    @ObservedObject var m:Home
    let song:SongLine
    let side:CGFloat
    let cardWidth:CGFloat?
    @State private var cover:NSImage?
    @State private var checkedArt=false
    @State private var hasWords:Bool?
    private let ice=Color(0xd9f6ff)
    private var matching:Bool {
        m.matchingID==song.id ||
        (m.importSummary.onlinePending>0 && m.importSummary.onlineRows.values.contains(song.id))
    }
    private var missing:String? {
        guard checkedArt,let words=hasWords else {return nil}
        if cover==nil {return words ? "缺封面":"缺封面和歌词"}
        return words ? nil:"缺歌词"
    }

    var body:some View {
        let notes=m.notesFor(song.id)
        return Group {
            if let width=cardWidth {card(width)}
            else {row}
        }
        .task(id:notes.artKey) {
            checkedArt=false
            let picture=await notes.cover(side:side)
            guard !Task.isCancelled else {return}
            cover=picture
            checkedArt=true
        }
        .task(id:m.listening.notesRevision) {
            guard hasWords != true else {return}
            let ready=await notes.lyrics().hasText
            guard !Task.isCancelled else {return}
            hasWords=ready
        }
    }

    @ViewBuilder private var artwork:some View {
        if let image=cover {
            let shape=RoundedRectangle(cornerRadius:side*0.15,style:.continuous)
            Image(nsImage:image).resizable().interpolation(.high).scaledToFill()
                .frame(width:side,height:side).clipShape(shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.32),lineWidth:1))
        } else {
            MusicCover(seed:song.id,side:side)
        }
    }

    private var info:some View {
        VStack(alignment:.leading,spacing:3) {
            Text(song.title).font(.system(size:14,weight:.semibold))
            Text(song.artist).font(.system(size:12)).foregroundColor(ice)
        }.lineLimit(1)
    }

    private func play() {
        if song.id==m.currentTrack.id && (m.playing || m.opening) {m.togglePlay()}
        else {m.playID(song.id)}
    }

    private func card(_ width:CGFloat)->some View {
        Button(action:play) {
            VStack(alignment:.leading,spacing:8) {
                artwork.overlay(alignment:.bottomLeading) {
                    if let text=missing {
                        Text(matching ? "匹配中":text).font(.system(size:10.5,weight:.medium))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal,5).padding(.vertical,3)
                            .background(Capsule().fill(Color(0x031c31).opacity(0.91)))
                            .padding(3)
                    }
                }
                info
            }.frame(width:width,alignment:.leading).contentShape(Rectangle())
        }
        .help([song.title,song.artist,missing].compactMap{$0}.joined(separator:" · "))
        .musicTarget("coast.track."+song.id)
    }

    private var row:some View {
        let active=song.id==m.currentTrack.id && (m.playing || m.opening)
        return HStack(spacing:10) {
            Button(action:play) {
                HStack(spacing:12) {
                    Glyph(active ? "pause.fill":"play.fill",12).foregroundColor(ice).frame(width:15)
                    artwork
                    info.frame(maxWidth:.infinity,alignment:.leading)
                    Text(song.format).font(.system(size:11.5,weight:.medium)).foregroundColor(ice)
                    Text(DayKey.timer(Int(song.seconds))).monospacedDigit()
                        .font(.system(size:12)).foregroundColor(ice)
                }.padding(.horizontal,8).frame(height:54).contentShape(Rectangle())
            }.help(song.title+" · "+song.artist).musicTarget("inbox.track."+song.id)
            Group {
                if let text=missing,!matching {
                    Button {
                        m.open(.music)
                        m.setDialog(.lookup(song.id))
                    } label:{
                        HStack(spacing:5) {
                            Text(text)
                            Glyph("chevron.right",10)
                        }.frame(width:111,height:30)
                            .background(Capsule().fill(Color.white.opacity(0.15)))
                    }.help("从网易云匹配缺少的封面和歌词").musicTarget("inbox.match."+song.id)
                } else if matching {
                    Text("匹配中").foregroundColor(ice)
                } else if checkedArt && hasWords == true {
                    Text("封面和歌词已齐").foregroundColor(ice)
                } else {
                    Text("正在检查").foregroundColor(ice)
                }
            }.font(.system(size:12,weight:.medium)).frame(width:114)
        }.padding(.horizontal,5)
         .background(RoundedRectangle(cornerRadius:11).fill(ice.opacity(active ? 0.14:0)))
    }
}
