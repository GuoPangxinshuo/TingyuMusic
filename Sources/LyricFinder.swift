import SwiftUI

struct LyricHit:Identifiable {
    let id:Int
    let song:String
    let time:Double?
    let text:String
    let lines:[[Part]]
    struct Part {
        let text:String
        let marked:Bool
    }
    func position(delay:Double,duration:Double)->Double? {
        time.map {min(max(0,duration-0.05),max(0,$0+delay))}
    }
}

private struct LyricTerms {
    let words:[String]
    private let options:String.CompareOptions=[.caseInsensitive,.diacriticInsensitive,.widthInsensitive]
    init(_ query:String) {
        words=query.split(whereSeparator:{$0.isWhitespace}).map(String.init)
    }

    // Keep ranges in the original spelling. A folded copy may have different
    // character boundaries, e.g. combining accents or a full-width letter.
    func match(_ text:String)->[[LyricHit.Part]]? {
        guard words.allSatisfy({text.range(of:$0,options:options) != nil}) else {return nil}
        let lines=text.split(separator:"\n").map(String.init)
        let matched=lines.indices.filter {i in words.contains {lines[i].range(of:$0,options:options) != nil}}
        // A timestamp can include a third translation. Keep a matching
        // translation visible even when it is the last of three lines.
        let shown=matched.count==1 && matched[0]>0 ? [0,matched[0]]:Array((matched.count>1 ? matched:Array(lines.indices)).prefix(2))
        return shown.map{excerpt(lines[$0])}
    }

    private func excerpt(_ line:String)->[LyricHit.Part] {
        let start=words.compactMap{line.range(of:$0,options:options)?.lowerBound}.min() ?? line.startIndex
        let from=line.index(start,offsetBy:-8,limitedBy:line.startIndex) ?? line.startIndex
        let sample=String(line[from...].prefix(76))
        var spans=[Range<String.Index>]()
        for word in words {
            var cursor=sample.startIndex
            while cursor<sample.endIndex,
                  let span=sample.range(of:word,options:options,range:cursor..<sample.endIndex),
                  !span.isEmpty {
                spans.append(span)
                cursor=span.upperBound
            }
        }
        var pieces=[LyricHit.Part]()
        if from>line.startIndex {pieces.append(.init(text:"…",marked:false))}
        var cursor=sample.startIndex
        for span in spans.sorted(by:{$0.lowerBound<$1.lowerBound}) where span.upperBound>cursor {
            if cursor<span.lowerBound {pieces.append(.init(text:String(sample[cursor..<span.lowerBound]),marked:false))}
            pieces.append(.init(text:String(sample[max(cursor,span.lowerBound)..<span.upperBound]),marked:true))
            cursor=span.upperBound
        }
        if cursor<sample.endIndex {pieces.append(.init(text:String(sample[cursor...]),marked:false))}
        return pieces
    }
}

struct LyricResults {
    var hits=[LyricHit]()
    var more=false
    var needsReturn=false
    var hasLyrics=false
}

// One serial reader per mounted page. Keep both parsed sheets and misses,
// charging for the decoded text and the expanded timestamp rows. Once the
// cache fills, finish the current pass and require Return for later disk scans.
actor LyricFinderIndex {
    private var cache=[String:LyricSheet]()
    private var lastRevision:Int?
    private var used=0
    private var full=false
    private let budget:Int
    init(budget:Int=24*1024*1024) {self.budget=budget}

    func find(_ query:String,ids:[String],revision:Int,submitted:Bool=false,
              load:@Sendable (String)->LyricSheet) throws ->LyricResults {
        try Task.checkCancellation()
        let terms=LyricTerms(query)
        guard !terms.words.isEmpty else {return LyricResults()}
        if revision != lastRevision {
            cache.removeAll();used=0;full=false;lastRevision=revision
        }
        if full && !submitted {return LyricResults(needsReturn:true)}
        var result=LyricResults()
        for id in ids {
            try Task.checkCancellation()
            let sheet:LyricSheet
            if let saved=cache[id] {sheet=saved}
            else {
                sheet=autoreleasepool {load(id)}
                if !full {
                    let cues=sheet.cues.reduce(0) {$0+96+$1.text.utf8.count}
                    let lines=sheet.staticLines.reduce(0) {$0+72+$1.utf8.count}
                    used+=256+cues+lines
                    if used<=budget {cache[id]=sheet} else {full=true}
                }
            }
            if sheet.hasText {result.hasLyrics=true}
            for i in 0..<(sheet.cues.count+sheet.staticLines.count) {
                if i%32==0 {try Task.checkCancellation()}
                let cue=sheet.cues.indices.contains(i) ? sheet.cues[i]:nil
                let text=cue?.text ?? sheet.staticLines[i-sheet.cues.count]
                guard let lines=terms.match(text) else {continue}
                if result.hits.count==100 {result.more=true;return result}
                result.hits.append(LyricHit(id:result.hits.count,song:id,time:cue?.time,text:text,lines:lines))
            }
        }
        try Task.checkCancellation()
        return result
    }
}

private let finderMint=Color(0x8ceade)
private let finderHighlight=Color(0xafe5ff)
private let finderSoft=Color(0xc4dedd)

private struct FinderRequest:Equatable {
    let text:String
    let ids:[String]
    let revision:Int
    var submitted=false
}

struct LyricFinder:View {
    @ObservedObject var m:Home
    let compact:Bool
    let space:CGSize
    let onPick:(String,Double?)->Void

    @State private var index=LyricFinderIndex()
    @State private var query=""
    @State private var submitted:FinderRequest?
    @State private var answer:(FinderRequest,LyricResults)?
    @FocusState private var focused:Bool

    private var request:FinderRequest {
        var job=FinderRequest(text:query.trimmingCharacters(in:.whitespacesAndNewlines),
                              ids:m.library.local,revision:m.listening.notesRevision)
        job.submitted=(submitted==job)
        return job
    }
    private var visible:Bool {
        m.panel == .music && m.listening.studio && m.listening.studioPage == .words && m.listening.dialog==nil
    }
    var body:some View {
        let job=request
        return VStack(spacing:0) {
            field.padding(.top,compact ? 5:13)
            if job.text.isEmpty {
                message("text.quote","还记得哪一句？","原文和译文都能搜，用空格隔开几个词。",examples:true)
            } else if let (key,result)=answer,key==job {
                if result.needsReturn {
                    message("return","按回车搜索并播放第一句","本地歌词较多，输入完成后再搜索。")
                } else if !result.hits.isEmpty {
                    list(result,job)
                } else if !result.hasLyrics {
                    message("music.note.list","还没有关联本地歌词","在歌曲播放页点「导入歌词」，就能在这里搜到。")
                } else {
                    message("magnifyingglass","没找到这一句","试试更短的片段，或去掉标点。只搜索已关联的本地歌词。")
                }
            } else {
                ProgressView("正在搜本地歌词").controlSize(.small)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .frame(width:max(1,min(1060,space.width-48)),height:space.height)
        .frame(width:space.width,height:space.height)
        .foregroundColor(.white)
        .onAppear{focus()}
        .onChange(of:m.listening.search){if $0>0 {focus()}}
        .onDisappear {focused=false;submitted=nil;answer=nil}
        .task(id:job,priority:.utility) {await search(job)}
    }

    private func focus() {
        guard visible else {return}
        focused=true
        if m.listening.search>0 {m.listening.search=0}
    }
    private func edit(_ value:String) {
        let text=String(value.prefix(160))
        if text.trimmingCharacters(in:.whitespacesAndNewlines) != request.text {
            // Keep the last keyed answer through coalesced edits (A → B → A).
            submitted=nil
        }
        query=text
    }
    private func submit() {
        let job=request
        guard !job.text.isEmpty,visible else {return}
        if let (key,result)=answer,key==job,!result.needsReturn {
            if let first=result.hits.first {pick(first,job)}
        } else if !job.submitted {submitted=job}
    }
    private func pick(_ hit:LyricHit,_ job:FinderRequest) {
        guard visible,job==request,let song=m.library.rows[hit.song],song.canPlay else {return}
        focused=false
        onPick(song.id,hit.position(delay:m.data.collection.delays?[song.id] ?? 0,duration:song.seconds))
    }

    @MainActor private func search(_ job:FinderRequest) async {
        guard !job.text.isEmpty,answer?.0 != job else {return}
        do {
            if !job.submitted {try await Task.sleep(nanoseconds:220_000_000)}
            let media=m.mix.media
            let result=try await index.find(job.text,ids:job.ids,revision:job.revision,submitted:job.submitted) {id in
                let notes=SongNotes(id:id,cloudID:nil,source:nil,media:media)
                guard let file=notes.attached else {return LyricSheet()}
                return SongNotes.loadLRC(file)
            }
            guard !Task.isCancelled,job==request else {return}
            answer=(job,result)
            if job.submitted,let first=result.hits.first {pick(first,job)}
        } catch {return} // Cancellation from the debounce or the reader.
    }

    private var field:some View {
        HStack(spacing:11) {
            Glyph("magnifyingglass",17).foregroundColor(finderMint)
            TextField("",text:Binding(get:{query},set:edit))
                .textFieldStyle(.plain).focused($focused)
                .roomPrompt("搜一句歌词",visible:query.isEmpty)
                .font(.system(size:16)).onSubmit(submit)
                .musicTarget("finder.query")
            if !query.isEmpty {
                ListTool("xmark.circle.fill","清空歌词搜索",15){edit("");focus()}
                    .foregroundColor(finderSoft).musicTarget("finder.clear")
            }
            Rectangle().fill(.white.opacity(0.16)).frame(width:1,height:16)
            Text("本地歌词").font(.system(size:12,weight:.medium)).foregroundColor(finderSoft)
        }
        .padding(.horizontal,17).frame(maxWidth:670).frame(height:compact ? 42:49)
        .background(Capsule().fill(Color(0x071d26).opacity(0.48)))
        .overlay(Capsule().strokeBorder(focused ? finderMint.opacity(0.69):.white.opacity(0.22),lineWidth:1))
    }

    private func message(_ icon:String,_ title:String,_ note:String,examples:Bool=false)->some View {
        VStack(spacing:compact ? 9:13) {
            Glyph(icon,compact ? 27:33).foregroundColor(finderMint).padding(.bottom,3)
            Text(title).font(.system(size:compact ? 21:25,weight:.semibold))
            Text(note).font(.system(size:14)).foregroundColor(finderSoft)
            if examples {
                HStack(spacing:15) {
                    ForEach(["晚风","夏天","星星","海边"],id:\.self) {word in
                        ListAction {edit(word);focus()} label:{
                            Text(word).font(.system(size:14,weight:.medium))
                                .padding(.horizontal,13).frame(height:30)
                                .background(Capsule().fill(finderHighlight.opacity(0.09)))
                        }.foregroundColor(finderHighlight).help("搜索「"+word+"」")
                    }
                }.padding(.top,compact ? 2:9)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    private func list(_ result:LyricResults,_ job:FinderRequest)->some View {
        VStack(spacing:0) {
            HStack {
                Text(result.more ? "前 100 句":"找到 \(result.hits.count) 句").foregroundColor(finderMint)
                Spacer()
                Text("点击播放 · 回车播放第一句").foregroundColor(finderSoft)
            }.font(.system(size:12,weight:.medium)).padding(.horizontal,15).frame(height:compact ? 36:45)
            Rectangle().fill(.white.opacity(0.12)).frame(height:1)
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(result.hits) {hit in
                        if let song=m.library.rows[hit.song] {
                            let notes=SongNotes(id:song.id,cloudID:nil,source:nil,media:m.mix.media)
                            FinderRow(hit:hit,song:song,notes:notes,compact:compact,width:space.width,
                                      delay:m.data.collection.delays?[song.id] ?? 0) {pick(hit,job)}
                                .musicTarget(hit.id==0 ? "finder.first":"finder.row.\(hit.id)")
                        }
                    }
                }.padding(.vertical,4)
            }.id(job.text)
        }
    }
}

private struct FinderRow:View {
    let hit:LyricHit
    let song:SongLine
    let notes:SongNotes
    let compact:Bool
    let width:CGFloat
    let delay:Double
    let play:()->Void
    @State private var hover=false

    private func line(_ pieces:[LyricHit.Part])->Text {
        pieces.reduce(Text("")) {result,piece in
            let value=Text(verbatim:piece.text)
            return result+(piece.marked ? value.foregroundColor(finderHighlight).bold():value)
        }
    }

    var body:some View {
        let seconds=hit.position(delay:delay,duration:song.seconds)
        let stamp=seconds.map{DayKey.timer(Int($0))} ?? "全文"
        return ListAction(action:play) {
            HStack(spacing:12) {
                Sleeve(notes:notes,side:compact ? 36:42)
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:song.title).font(.system(size:14,weight:.medium))
                    Text(verbatim:song.artist.isEmpty ? "未知歌手":song.artist)
                        .font(.system(size:12)).foregroundColor(finderSoft)
                }.lineLimit(1).frame(width:min(218,width*0.205),alignment:.leading)
                VStack(alignment:.leading,spacing:4) {
                    if let first=hit.lines.first {line(first).font(.system(size:compact ? 15:16))}
                    if hit.lines.count>1 {line(hit.lines[1]).font(.system(size:13)).foregroundColor(finderSoft)}
                }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                Text(stamp).font(.system(size:13,weight:.medium)).monospacedDigit()
                    .foregroundColor(seconds==nil ? finderSoft:finderMint)
                Glyph("play.fill",12).foregroundColor(hover ? finderMint:finderSoft.opacity(0.72))
            }
            .padding(.horizontal,15).frame(height:compact ? 57:68)
            .background(RoundedRectangle(cornerRadius:11).fill(.white.opacity(hover ? 0.09:0)))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover=$0}
            .help(song.title+" · "+stamp+"\n"+hit.text)
    }
}
