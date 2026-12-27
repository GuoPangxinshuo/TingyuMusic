import SwiftUI

// The listener can pick a release when a title has several live / studio
// versions. Selecting a result still installs only the missing items.
struct SongLookupPanel:View {
    @ObservedObject var m:Home
    let id:String
    let room:CGFloat
    @State private var query=""
    @State private var songs=[OnlineSong]()
    @State private var selection:OnlineSong?
    @State private var busy=false
    @State private var message=""
    @State private var revision=0
    private var record:LocalRecord? {m.data.customMusic?.first{$0.id.uuidString==id}}
    private func find() {
        guard !busy,!query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return}
        selection=nil;revision &+= 1
    }
    var body:some View {
        VStack(alignment:.leading,spacing:11) {
            if let track=record {
                HStack(spacing:11) {
                    Sleeve(notes:m.notesFor(id),side:40)
                    VStack(alignment:.leading,spacing:4) {
                        Text(track.title).font(.system(size:15,weight:.semibold)).lineLimit(1)
                        Text(track.artist ?? "本地歌曲").font(.system(size:12)).foregroundColor(.paperDim).lineLimit(1)
                    }
                    Spacer(minLength:4)
                    Text(DayKey.timer(Int(track.duration))).foregroundColor(.paperDim).monospacedDigit()
                }
                HStack(spacing:9) {
                    HStack(spacing:7) {
                        Glyph("magnifyingglass",12).foregroundColor(.paperDim)
                        TextField("输入歌名或歌手",text:$query).textFieldStyle(.plain)
                            .onSubmit{find()}.disabled(busy)
                    }.padding(.horizontal,10).frame(height:32).insetGlass(12)
                    ListAction{find()}label:{
                        Text("搜索").foregroundColor(.lagoon).padding(.horizontal,9).frame(height:32).tile(10)
                    }.disabled(busy).musicTarget("lookup.search")
                }
                ZStack {
                    if busy {
                        HStack(spacing:9) {
                            ProgressView().controlSize(.small)
                            Text(selection==nil ? "正在搜索网易云":"正在保存封面和歌词")
                        }.foregroundColor(.paperDim)
                    } else if !message.isEmpty {
                        Text(message).multilineTextAlignment(.center).lineSpacing(3).foregroundColor(.paperDim)
                            .padding(12).musicTarget("lookup.message")
                    } else {
                        ScrollView {
                            LazyVStack(spacing:4) {
                                ForEach(songs){song in
                                    ListAction{selection=song;revision &+= 1}label:{
                                        HStack(spacing:8) {
                                            VStack(alignment:.leading,spacing:3) {
                                                Text(song.title).font(.system(size:13.5,weight:.medium)).lineLimit(1)
                                                Text([song.artist,song.album].filter{!$0.isEmpty}.joined(separator:" · "))
                                                    .font(.system(size:12)).foregroundColor(.paperDim).lineLimit(1)
                                            }
                                            Spacer(minLength:3)
                                            Text(DayKey.timer(Int(song.seconds))).monospacedDigit()
                                                .foregroundColor(abs(song.seconds-track.duration)<=3 ? .lagoon:.paperDim)
                                            Glyph("arrow.down.circle",14).foregroundColor(.lagoon)
                                        }.padding(.horizontal,10).frame(height:48).tile(10)
                                    }.help("选择这个版本，只补齐缺少的封面或歌词").musicTarget("lookup.result."+song.id)
                                }
                            }.padding(.trailing,4)
                        }
                    }
                }.frame(maxWidth:.infinity).frame(height:max(96,room-102))
                Text("点选对应版本，只补缺少的封面和歌词。音频留在本机。")
                    .font(.system(size:12)).foregroundColor(.paperDim).fixedSize(horizontal:false,vertical:true)
            } else {Text("该曲目已移出本地曲库。").foregroundColor(.paperDim)}
        }.font(.system(size:13)).foregroundColor(.paperInk).task(id:revision){await perform()}
    }
    @MainActor private func perform() async {
        guard let track=record,m.onlinePermitted else {message="此时无法访问网易云";return}
        if revision==0 {query=OnlineCatalog.keywords(track)}
        busy=true;message=""
        defer {if !Task.isCancelled {busy=false}}
        do {
            if let chosen=selection {
                let receipt=try await m.matchMaterials(track,chosen:chosen)
                guard !Task.isCancelled else {return}
                if receipt.changed {
                    m.recordSelection(id,receipt)
                    m.setDialog(nil);m.toast(receipt.message,seconds:3.5)
                } else {message=receipt.message}
            } else {
                let list=try await m.onlineCatalog.search(query)
                guard !Task.isCancelled else {return}
                songs=list.sorted {first,second in
                    if first.agrees(track) != second.agrees(track) {return first.agrees(track)}
                    return abs(first.seconds-track.duration)<abs(second.seconds-track.duration)
                }
                if songs.isEmpty {message="没有找到歌曲，试试只搜歌名。"}
            }
        } catch {if !Task.isCancelled {message=LookupIssue.note(error)}}
    }
}

extension Home {
    func recordSelection(_ id:String,_ receipt:MatchReceipt) {
        var result=importSummary
        guard let index=result.chooseVersion.first(where:{$0.value==id})?.key,
              result.notes.indices.contains(index),let song=library.rows[id] else {return}
        result.notes[index]=song.title+" · "+receipt.message
        if receipt.note==nil {result.chooseVersion[index]=nil}
        result.record(receipt,for:id)
        importSummary=result
    }
}
