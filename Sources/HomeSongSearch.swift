import SwiftUI
import AppKit

// This is window state only. A quick search must never edit a playlist's
// filters, the sidebar query or the saved playback queue.
final class HomeSongSearch: ObservableObject {
    @Published var focusRequest=0
    @Published var text="" {
        didSet { if oldValue != text {cursor=0} }
    }
    @Published var cursor=0
    var editing=false

    func dismiss(_ m:Home) {
        guard editing || !text.isEmpty else {return}
        if editing {m.scene?.window?.makeFirstResponder(nil)}
        editing=false
        text=""
    }

    func choose(_ song:SongLine,in m:Home) {
        guard m.library.rows[song.id]?.canPlay == true else {return}
        dismiss(m)
        m.playID(song.id)
    }

    func handle(_ event:NSEvent,in m:Home)->Bool {
        guard !event.modifierFlags.contains(.shift) else {return false}
        switch event.keyCode {
        case 53:
            dismiss(m)
        case 125,126:
            let count=m.library.homeMatches(text).count
            guard count>0 else {return false}
            cursor=max(0,min(count-1,cursor+(event.keyCode == 125 ? 1:-1)))
        case 36,76:
            let rows=m.library.homeMatches(text)
            if !event.isARepeat,rows.indices.contains(cursor) {choose(rows[cursor],in:m)}
        default:return false
        }
        return true
    }
}

struct HomeSearchBar:View {
    @ObservedObject var m:Home
    @ObservedObject var search:HomeSongSearch
    @Binding var showing:Bool
    let limit:Int
    let compact:Bool
    @FocusState private var focused:Bool
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var still
    private let tint=Color(0xc3f5ff)
    private let navy=Color(0x052947)
    private let secondary=Color(0xdbf4ff)
    private var expanded:Bool {focused && !search.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}

    var body:some View {
        HStack(spacing:9) {
            Glyph("magnifyingglass",15).foregroundColor(tint)
            TextField("",text:$search.text)
                .textFieldStyle(.plain).font(.system(size:14,weight:.medium))
                .foregroundColor(.white).tint(tint).focused($focused)
                .overlay(alignment:.leading) {
                    if search.text.isEmpty {
                        Text("搜索歌曲或歌手").font(.system(size:14)).foregroundColor(secondary)
                            .lineLimit(1).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("搜索歌曲或歌手")
                .onSubmit {
                    let rows=m.library.homeMatches(search.text)
                    if rows.indices.contains(search.cursor) {search.choose(rows[search.cursor],in:m)}
                }
            if search.text.isEmpty {
                Text("⌘F").font(.system(size:12,weight:.medium))
                    .foregroundColor(secondary).accessibilityHidden(true)
            } else {
                Button {
                    search.text=""
                    focused=true
                } label:{
                    Glyph("xmark.circle.fill",15).frame(width:23,height:29).contentShape(Rectangle())
                }.accessibilityLabel("清空搜索").buttonStyle(.plain)
            }
        }
        .padding(.horizontal,14).frame(height:37)
        .contentShape(Capsule())
        .background(Capsule().fill(navy.opacity(solid ? 1:0.40)))
        .seaControl(18.5)
        .overlay {
            if focused {Capsule().strokeBorder(tint.opacity(0.9),lineWidth:1.4).allowsHitTesting(false)}
        }
        .environment(\.colorScheme,.dark)
        .onTapGesture {focused=true}
        .help("搜索本地歌曲、歌手或拼音首字母  ⌘F")
        .onChange(of:search.focusRequest) { _ in
            if focused,let editor=m.scene?.window?.firstResponder as? NSTextView {
                editor.selectAll(nil)
            } else {focused=true}
        }
        .onChange(of:focused) { value in
            search.editing=value
            if !value {search.text=""}
        }
        .onChange(of:expanded) {value in showing=value}
        .onDisappear {search.editing=false;search.text=""}
        .onChange(of:m.lounge) {page in if page != nil {search.dismiss(m)}}
        .overlay(alignment:.top) {
            if expanded {
                results(m.library.homeMatches(search.text))
                    .fixedSize(horizontal:false,vertical:true).offset(y:44)
                    .transition(.opacity)
            }
        }
        .animation(still || m.quietGraphics ? nil:.easeOut(duration:0.13),value:expanded)
        .task(id:expanded && !m.importing ? ObjectIdentifier(m.library):nil) {
            guard expanded,!m.importing,!m.library.spellingReady else {return}
            let index=m.library
            let spelling=await SongSpelling.build(index.rows,bins:index.bins)
            guard !Task.isCancelled,index===m.libraryIndex else {return}
            index.acceptSpelling(spelling)
            search.objectWillChange.send()
        }
    }

    private func results(_ rows:[SongLine])->some View {
        let shape=RoundedRectangle(cornerRadius:17,style:.continuous)
        return VStack(spacing:0) {
            if rows.isEmpty {
                Text("没有找到可播放的歌曲").font(.system(size:13))
                    .foregroundColor(secondary).frame(maxWidth:.infinity,minHeight:53)
            } else {
                HStack {
                    Text("本地可播 · \(rows.count) 首")
                    Spacer()
                    Text("↑ ↓ 选择   ↩ 播放")
                }.font(.system(size:11.5,weight:.medium)).foregroundColor(secondary)
                    .padding(.horizontal,11).frame(height:29)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(rows.indices,id:\.self) { i in
                                row(rows[i],selected:i==search.cursor).id(i)
                            }
                        }
                    }.frame(height:CGFloat(min(limit,rows.count))*52)
                    .onChange(of:search.cursor) {pos in proxy.scrollTo(pos)}
                    .onChange(of:search.text) {_ in proxy.scrollTo(0,anchor:.top)}
                }
            }
        }
        .padding(6)
        .background(shape.fill(navy.opacity(solid ? 1:0.77)))
        .overlay(shape.strokeBorder(Color.white.opacity(0.35),lineWidth:1).allowsHitTesting(false))
        .background(shape.fill(navy.opacity(0.22)).shadow(color:navy.opacity(0.44),radius:10,y:5))
        .onChange(of:rows.count) {n in if search.cursor>=n {search.cursor=0}}
    }

    private func row(_ song:SongLine,selected:Bool)->some View {
        Button {search.choose(song,in:m)} label:{
            HStack(spacing:10) {
                Sleeve(notes:m.notesFor(song.id),side:36).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:3) {
                    Text(song.title).font(.system(size:14,weight:.semibold)).foregroundColor(.white)
                    Text(song.artist).font(.system(size:12)).foregroundColor(secondary)
                }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                if !compact {
                    Text(DayKey.timer(Int(song.seconds))).monospacedDigit()
                        .font(.system(size:12)).foregroundColor(secondary)
                }
                Glyph("play.fill",11).foregroundColor(tint)
            }
            .padding(.horizontal,9).frame(height:52)
            .background(RoundedRectangle(cornerRadius:11).fill(tint.opacity(selected ? 0.18:0)))
            .contentShape(Rectangle())
        }.buttonStyle(PressStyle(radius:11))
         .help(song.title+" · "+song.artist)
         .accessibilityLabel("播放 \(song.title)，\(song.artist)")
         .accessibilityAddTraits(selected ? .isSelected:[])
    }
}
