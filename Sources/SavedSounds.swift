import SwiftUI

struct SavedSounds:View {
    @ObservedObject var m:Home
    let compact:Bool
    @State private var current=false
    @State private var query=""
    @State private var editing:UUID?
    @State private var draft=""
    @FocusState private var focused:Bool
    private let mint=Color(0x99eadf)
    private var trimmed:String {query.trimmingCharacters(in:.whitespacesAndNewlines)}
    private var entries:[SoundMark] {
        let find=trimmed
        let words=find.split(whereSeparator:{$0.isWhitespace})
        let index=m.library
        return m.visibleMarks.filter{ item in
            if current && item.track != m.currentTrack.id {return false}
            guard !find.isEmpty,let line=index.rows[item.track] else {return true}
            let source=[line.title,line.artist,item.title,item.times].joined(separator:" ")
            return words.allSatisfy{source.localizedCaseInsensitiveContains(String($0))}
        }
    }
    var body:some View {
        let items=entries
        VStack(spacing:compact ? 9:16) {
            HStack(spacing:10) {
                HStack(spacing:8) {
                    Glyph("magnifyingglass",13).foregroundColor(.muted)
                    TextField("",text:$query).textFieldStyle(.plain)
                        .roomPrompt("搜片段名、歌曲或歌手",visible:query.isEmpty)
                        .accessibilityLabel("搜索片段")
                    if !query.isEmpty {Tool("xmark.circle.fill","清空搜索",11){query=""}}
                }.padding(.horizontal,12).frame(width:compact ? 224:280,height:33)
                .insetGlass(16)
                Button{current.toggle()}label:{
                    Text(current ? "✓  只看这首":"只看这首").frame(width:90,height:31)
                        .foregroundColor(current ? mint:.muted).insetGlass(15,selected:current)
                }.musicTarget("marks.filter")
                Text("\(items.count) 条").font(.system(size:12)).foregroundColor(.muted)
                Spacer()
                if m.removedMark != nil {
                    Button{m.undoRemoveMark()}label:{
                        HStack(spacing:5){Glyph("arrow.uturn.backward",12);Text("撤销移除")}.padding(6)
                    }.musicTarget("marks.undo")
                }
                Button{current=false;query="";m.saveMoment()}label:{
                    HStack(spacing:6) {
                        Glyph("bookmark",12);Text(m.activePhrase==nil ? "收藏此刻":"收藏片段")
                    }.padding(.horizontal,14).frame(height:31).foregroundColor(mint).insetGlass(15)
                }.help("收藏播放位置或选段  ⌘B").musicTarget("marks.save")
            }.padding(.top,compact ? 5:12)
            if items.isEmpty {
                VStack(spacing:14) {
                    Glyph("bookmark",30).foregroundColor(mint)
                    Text(trimmed.isEmpty ? (current ? "这首歌还没有片段":"把喜欢的几秒留在这里"):"没有找到匹配的片段")
                        .font(.system(size:compact ? 20:23,weight:.semibold))
                    Text(trimmed.isEmpty ? "听歌时按 ⌘B 标记此刻，也可以在声谱台拖出一段收藏。":"试试其他歌名，或清除筛选。")
                        .foregroundColor(.muted)
                    if current || !trimmed.isEmpty {Button("显示全部"){query="";current=false}.foregroundColor(mint)}
                    else {Button("去声谱台"){m.listening.studioPage = .meter}.foregroundColor(mint)}
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:2){
                        ForEach(items) { item in
                            if let song=m.library.rows[item.track] {
                                row(item,song,first:item.id==items.first?.id)
                            }
                        }
                    }
                }
            }
        }.font(.system(size:13,weight:.medium))
            .onChange(of:query){_ in editing=nil}
            .onChange(of:current){_ in editing=nil}
    }
    @ViewBuilder private func row(_ mark:SoundMark,_ song:SongLine,first:Bool)->some View {
        let selected=song.id==m.currentTrack.id
        HStack(spacing:9){
            Sleeve(notes:m.notesFor(song.id),side:compact ? 42:50)
            if editing==mark.id {
                TextField("片段名",text:$draft).focused($focused).textFieldStyle(.plain)
                    .onSubmit {commit(mark.id)}.padding(9).insetGlass(11,selected:true)
                    .musicTarget("marks.input")
                ListAction {focused=false;editing=nil} label:{
                    Text("取消").frame(width:48,height:30).contentShape(Rectangle())
                }.musicTarget("marks.cancel")
                ListAction {commit(mark.id)} label:{
                    Text("保存").frame(width:53,height:30).foregroundColor(mint).insetGlass(13,selected:true)
                }.musicTarget("marks.confirm")
            } else {
                ListAction {
                    m.playMark(mark)
                } label:{
                    HStack(spacing:15){
                        VStack(alignment:.leading,spacing:4) {
                            Text(mark.name.isEmpty ? song.title:mark.name).lineLimit(1)
                                .font(.system(size:compact ? 15:17,weight:.semibold))
                                .foregroundColor(selected ? mint:.milk)
                            Text((mark.name.isEmpty ? "":song.title+"  ·  ")+song.artist)
                                .font(.system(size:12)).lineLimit(1).foregroundColor(.muted)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        HStack(spacing:9){
                            Glyph(mark.end==nil ? "bookmark":"repeat",13)
                            Text(mark.times).font(.system(size:12,weight:.medium,design:.monospaced))
                        }.foregroundColor(mark.end==nil ? mint:.peach)
                        Glyph("play.fill",13).foregroundColor(.milk).frame(width:26)
                    }.padding(.horizontal,7).frame(height:compact ? 50:57).contentShape(Rectangle())
                }.help(mark.end==nil ? "从此刻播放":"循环这一段").musicTarget(first ? "marks.first":"marks.row")
                ListTool("pencil","给这个片段起名",14){
                    draft=mark.name;editing=mark.id
                    DispatchQueue.main.async {focused=true}
                }.musicTarget(first ? "marks.edit":"marks.rename")
                ListTool("minus.circle","只移除这个标记，可以撤销",14){m.removeMark(mark.id)}
                    .foregroundColor(.muted).musicTarget(first ? "marks.remove":"marks.discard")
            }
        }.padding(.horizontal,8).padding(.vertical,compact ? 4:8)
        .background(alignment:.bottom){Rectangle().fill(Color.white.opacity(0.10)).frame(height:0.65).allowsHitTesting(false)}
    }
    private func commit(_ id:UUID) {focused=false;m.renameMark(id,draft);editing=nil}
}
