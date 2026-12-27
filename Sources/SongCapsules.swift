import SwiftUI
import AppKit

// A stable track id is the key. The snapshot keeps the letter identifiable
// even after renaming the song or removing the recording from the library.
struct SongCapsule: Codable, Identifiable, Equatable {
    let id:UUID
    let track:String
    let title:String
    let artist:String
    let message:String
    let written:Date
    let delivery:Date
    var opened:Date?

    static func anniversary(of date:Date) -> Date {
        let calendar=Calendar.current
        return calendar.startOfDay(for:calendar.date(byAdding:.year,value:1,to:date) ?? date)
    }
    static func stamp(_ date:Date) -> String {
        date.formatted(.dateTime.year().month().day().locale(Locale(identifier:"zh_CN")))
    }
    func ready(_ date:Date) -> Bool {date >= delivery}
}

// Only sealed letters enter the save file. A draft survives switching pages,
// and the first keystroke pins it to the song even when autoplay advances.
final class CapsuleDraft:ObservableObject {
    @Published private(set) var song:Tune?
    @Published private(set) var text=""
    @Published var delivery=SongCapsule.anniversary(of:Date())
    @Published var custom=false
    func write(_ newValue:String,for song:Tune) {
        if newValue.isEmpty {self.song=nil}
        else if self.song==nil {self.song=song}
        text=String(newValue.prefix(2000))
    }
    func reset() {
        text="";song=nil;custom=false
        delivery=SongCapsule.anniversary(of:Date())
    }
}

extension Home {
    var letters:[SongCapsule] {data.songCapsules ?? []}

    @discardableResult
    func sealCapsule(now:Date=Date()) -> Bool {
        let draft=capsuleDraft
        let message=draft.text.trimmingCharacters(in:.whitespacesAndNewlines)
        let day=Calendar.current.startOfDay(for:draft.custom ? draft.delivery:SongCapsule.anniversary(of:now))
        guard !message.isEmpty,let song=draft.song,day>now else {return false}
        let letter=SongCapsule(id:UUID(),track:song.id,title:song.title,artist:song.artist,
                               message:message,written:now,delivery:day)
        data.songCapsules=[letter]+letters
        draft.reset()
        return true
    }

    // Only called by successful playback, including crossfades. No background
    // timer, notification service, external text or message preview.
    func checkSongCapsules(now:Date=Date()) {
        guard playing,capsuleReminder==nil,let all=data.songCapsules else {return}
        let track=currentTrack.id
        guard let letter=all.last(where:{$0.track==track && $0.opened==nil &&
            $0.ready(now) && !remindedCapsules.contains($0.id)}) else {return}
        capsuleReminder=letter.id
    }
    func dismissCapsule(_ id:UUID) {
        guard capsuleReminder==id else {return}
        remindedCapsules.insert(id)
        capsuleReminder=nil
    }
    func readCapsule(_ id:UUID,now:Date=Date()) {
        guard listening.dialog==nil,let index=letters.firstIndex(where:{$0.id==id}),
              letters[index].ready(now) else {return}
        if letters[index].opened==nil {data.songCapsules?[index].opened=now}
        dismissCapsule(id)
        if lounge != .capsule {showLounge(.capsule)}
        capsuleReading=id
    }
    func removeCapsule(_ id:UUID) {
        dismissCapsule(id)
        if capsuleReading==id {capsuleReading=nil}
        let next=letters.filter{$0.id != id}
        data.songCapsules=next.isEmpty ? nil:next
    }
}

struct CapsuleNotice:View {
    @ObservedObject var m:Home
    let id:UUID
    @State private var active=NSApp.isActive
    var body:some View {
        ZStack {
        if active,let letter=m.letters.first(where:{$0.id==id}) {
            HStack(spacing:8) {
                Button {m.readCapsule(id)} label:{
                    HStack(spacing:12) {
                        Image(systemName:"envelope.open").font(.system(size:19)).foregroundColor(Color(0xb4f2df))
                        VStack(alignment:.leading,spacing:3) {
                            Text("这首歌里，有一封你写的信").font(.system(size:14,weight:.semibold))
                            Text(letter.title+" · "+SongCapsule.stamp(letter.written))
                                .font(.system(size:12)).opacity(0.85).lineLimit(1).frame(maxWidth:234,alignment:.leading)
                        }
                        Text("拆开").font(.system(size:14,weight:.semibold)).foregroundColor(Color(0xb4f2df))
                    }.contentShape(Rectangle())
                }.musicTarget("capsule.notice")
                Button {m.dismissCapsule(id)} label:{
                    Image(systemName:"xmark").font(.system(size:12)).frame(width:26,height:30).contentShape(Rectangle())
                }.help("稍后去时光胶囊查看")
            }
            .buttonStyle(.plain).padding(.leading,18).padding(.trailing,9).padding(.vertical,11)
            .foregroundColor(.white).background(Color(0x103743).opacity(0.97),in:RoundedRectangle(cornerRadius:18))
            .shadow(color:.black.opacity(0.12),radius:8,y:3)
            .task {
                do {try await Task.sleep(nanoseconds:12_000_000_000)} catch {return}
                if !Task.isCancelled {m.dismissCapsule(id)}
            }
        }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) {_ in active=true}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)) {_ in active=false}
    }
}

struct SongCapsulePage:View {
    @EnvironmentObject private var m:Home
    @EnvironmentObject private var draft:CapsuleDraft
    @State private var removing:SongCapsule?
    @State private var today=Date()
    @State private var discarding=false
    @State private var sent:UUID?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var reading:SongCapsule? {
        guard let id=m.capsuleReading else {return nil}
        return m.letters.first{$0.id==id && $0.opened != nil}
    }
    private var writing:Tune {draft.song ?? m.currentTrack}
    private var tomorrow:Date {
        let cal=Calendar.current
        return cal.startOfDay(for:cal.date(byAdding:.day,value:1,to:today) ?? today)
    }
    private var valid:Bool {
        !draft.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        (!draft.custom || draft.delivery>=tomorrow)
    }

    var body:some View {
        GeometryReader { geo in
            let tight=geo.size.height<460
            VStack(alignment:.leading,spacing:tight ? 12:22) {
                HStack(alignment:.firstTextBaseline,spacing:14) {
                    LagoonHeading(title:"时光胶囊")
                    Text("给未来听这首歌的自己").foregroundColor(Lagoon.dim)
                    Spacer()
                    Label("仅保存在这台 Mac",systemImage:"internaldrive")
                        .font(.system(size:12)).foregroundColor(Lagoon.dim)
                }
                HStack(alignment:.top,spacing:geo.size.width<900 ? 22:36) {
                    VStack(alignment:.leading,spacing:tight ? 12:18) {
                        if let letter=reading {reader(letter,tight:tight)}
                        else {composer(tight:tight)}
                    }.padding(tight ? 18:24).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                        .background(Color.white.opacity(0.66),in:RoundedRectangle(cornerRadius:18,style:.continuous))
                        .overlay(RoundedRectangle(cornerRadius:18,style:.continuous).strokeBorder(Lagoon.line))
                    archive.frame(width:min(370,max(257,geo.size.width*0.355)))
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:.NSCalendarDayChanged)) {_ in today=Date()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) {_ in today=Date()}
        .onDisappear {m.capsuleReading=nil}
        .alert("删除这封信？",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing=nil}}),presenting:removing) { letter in
            Button("删除",role:.destructive) {m.removeCapsule(letter.id)}
            Button("取消",role:.cancel) {}
        } message:{_ in Text("删除后无法恢复，歌曲会保留。")}
        .alert("放弃这封草稿？",isPresented:$discarding) {
            Button("放弃草稿",role:.destructive) { draft.reset() }
            Button("取消",role:.cancel) {}
        }
        .overlayPreferenceValue(LetterAnchors.self) { anchors in
            if let sent=sent,let origin=anchors["seal"],let target=anchors["inbox"],
               !reduced,!m.quietGraphics {
                GeometryReader { area in
                    LetterFlight(start:area[origin],end:area[target]).id(sent).musicTarget("capsule.flight")
                }.allowsHitTesting(false)
            }
        }
        .task(id:sent) {
            guard let flight=sent else {return}
            do {try await Task.sleep(nanoseconds:850_000_000)} catch {return}
            if !Task.isCancelled && sent==flight {sent=nil}
        }
        .musicTarget("capsule.page")
    }

    private func heading(_ id:String,_ title:String,_ artist:String,small:Bool)->some View {
        HStack(spacing:14) {
            Sleeve(notes:m.notesFor(id),side:small ? 46:60)
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:small ? 17:20,weight:.semibold)).lineLimit(1).help(title)
                Text(artist).font(.system(size:13)).foregroundColor(Lagoon.dim).lineLimit(1)
            }
            Spacer(minLength:0)
            if m.library.rows[id]?.canPlay==true {
                let playing=m.currentTrack.id==id && m.playing
                Button {
                    if m.currentTrack.id==id {m.togglePlay()} else {m.playID(id)}
                } label:{
                    Image(systemName:playing ? "pause.fill":"play.fill")
                        .frame(width:35,height:35).background(Lagoon.sea.opacity(0.09),in:Circle())
                }.foregroundColor(Lagoon.sea).help(playing ? "暂停":"听这首歌")
            }
        }
    }

    @ViewBuilder private func composer(tight:Bool)->some View {
        heading(writing.id,writing.title,writing.artist,small:tight)
        HStack {
            Text("写给未来的我").font(.system(size:14,weight:.semibold))
            Spacer()
            if !draft.text.isEmpty {
                Button("放弃草稿") {discarding=true}.foregroundColor(Lagoon.dim)
            }
        }
        ZStack(alignment:.topLeading) {
            if draft.text.isEmpty {
                Text("此刻在哪里？为什么会想起这首歌？")
                    .foregroundColor(Lagoon.dim.opacity(0.8)).padding(.horizontal,5).padding(.vertical,2)
                    .allowsHitTesting(false)
            }
            TextEditor(text:Binding(get:{draft.text},set:{draft.write($0,for:m.currentTrack)}))
                .scrollContentBackground(.hidden).foregroundColor(Lagoon.ink)
                .accessibilityLabel("给未来的留言").musicTarget("capsule.text")
        }.font(.system(size:16)).lineSpacing(5).frame(minHeight:54,maxHeight:.infinity)
        HStack(spacing:8) {
            if draft.song?.id != nil && draft.song?.id != m.currentTrack.id {
                Text("草稿仍留给上面的歌").lineLimit(1)
            }
            Spacer()
            Text("\(draft.text.count) / 2000").monospacedDigit()
        }.foregroundColor(Lagoon.dim).font(.system(size:12))
        Rectangle().fill(Lagoon.line).frame(height:1)
        HStack(spacing:9) {
            Menu {
                Button("一年后") {draft.custom=false}
                Button("指定日期…") {
                    draft.delivery=max(tomorrow,draft.delivery)
                    draft.custom=true
                }
            } label:{Text(draft.custom ? "指定日期":"一年后")}
                .menuStyle(.borderlessButton).fixedSize()
            if draft.custom {
                DatePicker("拆信日期",selection:$draft.delivery,in:tomorrow...,displayedComponents:.date)
                    .labelsHidden().datePickerStyle(.field).fixedSize()
            } else {
                Text(SongCapsule.stamp(SongCapsule.anniversary(of:today)))
                    .font(.system(size:13)).foregroundColor(Lagoon.dim).lineLimit(1)
            }
            Spacer(minLength:0)
            Button {
                if m.sealCapsule() {
                    if !reduced && !m.quietGraphics {sent=m.letters.first?.id}
                    else {m.toast("信已封存")}
                }
                else {today=Date();m.toast("请填写留言，选择明天或以后的日期")}
            } label:{Label("封存",systemImage:"envelope")}
                .buttonStyle(LagoonChip(selected:true)).disabled(!valid).opacity(valid ? 1:0.5)
                .anchorPreference(key:LetterAnchors.self,value:.center) {["seal":$0]}
                .musicTarget("capsule.seal")
        }
        Text("到期后再听这首歌，会提醒你拆信。").font(.system(size:12)).foregroundColor(Lagoon.dim)
    }

    @ViewBuilder private func reader(_ letter:SongCapsule,tight:Bool)->some View {
        heading(letter.track,letter.title,letter.artist,small:tight)
        Text(SongCapsule.stamp(letter.written)+" 写给我的信").font(.system(size:14,weight:.semibold))
        ScrollView {
            Text(letter.message).font(.system(size:16)).lineSpacing(6).textSelection(.enabled)
                .frame(maxWidth:.infinity,alignment:.leading).musicTarget("capsule.message")
        }.id(letter.id)
        Spacer(minLength:0)
        HStack {
            Text("拆于 "+SongCapsule.stamp(letter.opened ?? today)).font(.system(size:12)).foregroundColor(Lagoon.dim)
            Spacer()
            Button(draft.text.isEmpty ? "写封新信":"继续草稿") {m.capsuleReading=nil}
                .buttonStyle(LagoonChip(selected:true))
        }
    }

    private var archive:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Image(systemName:"tray").font(.system(size:16,weight:.medium))
                    .foregroundColor(Lagoon.sea)
                    .anchorPreference(key:LetterAnchors.self,value:.center) {["inbox":$0]}
                Text("我的信").font(.system(size:16,weight:.semibold))
                Spacer()
                Text("\(m.letters.count) 封").foregroundColor(Lagoon.dim).monospacedDigit()
            }
            Rectangle().fill(Lagoon.line).frame(height:1)
            if m.letters.isEmpty {
                VStack(spacing:14) {
                    Image(systemName:"paperplane").font(.system(size:30,weight:.light)).foregroundColor(Lagoon.sea)
                    Text("还没有封存的信").font(.system(size:15,weight:.medium))
                    Text("到期后，也可以在这里直接拆开。")
                        .font(.system(size:13)).foregroundColor(Lagoon.dim)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:6) {
                        ForEach(ordered) { letter in row(letter) }
                    }.padding(.trailing,4)
                }
            }
        }.padding(.vertical,8)
    }
    private var ordered:[SongCapsule] {
        let letters=m.letters
        return letters.filter{pending($0)}+letters.filter{!pending($0)}
    }
    private func pending(_ letter:SongCapsule)->Bool {letter.opened==nil && letter.ready(today)}
    private func row(_ letter:SongCapsule)->some View {
        let ready=letter.ready(today) || letter.opened != nil
        let status=letter.opened != nil ? "已拆":(ready ? "拆信":"封存中")
        return HStack(spacing:5) {
            Button {
                m.readCapsule(letter.id)
            } label:{
                HStack(spacing:10) {
                    Image(systemName:letter.opened != nil ? "envelope.open":(ready ? "envelope.badge":"envelope"))
                        .font(.system(size:17)).frame(width:23).foregroundColor(Lagoon.sea)
                    VStack(alignment:.leading,spacing:6) {
                        Text(letter.title).font(.system(size:14,weight:.medium)).lineLimit(1)
                        Text(SongCapsule.stamp(letter.delivery)).font(.system(size:12)).foregroundColor(Lagoon.dim)
                    }
                    Spacer(minLength:1)
                    Text(status).font(.system(size:12,weight:pending(letter) ? .bold:.regular))
                        .foregroundColor(pending(letter) ? Lagoon.sea:Lagoon.dim).fixedSize()
                }.contentShape(Rectangle())
            }.disabled(!ready).help(ready ? "打开这封信":"到日期后才能拆信")
            Button {removing=letter} label:{
                Image(systemName:"trash").font(.system(size:13)).frame(width:25,height:32).contentShape(Rectangle())
            }.help("删除这封信").foregroundColor(Lagoon.dim)
        }.padding(.vertical,10).padding(.leading,8).padding(.trailing,5)
            .background(Lagoon.sea.opacity(letter.id==m.capsuleReading ? 0.11:0),in:RoundedRectangle(cornerRadius:12))
    }
}

