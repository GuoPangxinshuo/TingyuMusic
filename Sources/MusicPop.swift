import SwiftUI
import AppKit

struct MusicPop:View {
    @ObservedObject var m:Home
    let dialog:MusicDialog
    let height:CGFloat
    @State private var text=""
    @State private var artist=""
    @State private var album=""
    @State private var filter=""
    @State private var picks=Set<String>()
    @FocusState private var editing:Bool
    var room:CGFloat {min(278,height-205)}
    var title:String {
        switch dialog {
        case .artwork:return "选择歌单封面"
        case .newList:return "新建歌单"
        case .rename:return "重命名歌单"
        case .deleteList:return "删除歌单"
        case .addTo:return "加入歌单"
        case .addSongs:return "从音乐库选择"
        case .deleteSongs:return "从音乐库删除"
        case .edit:return "编辑歌曲信息"
        case .details:return "歌曲操作"
        case .lookup:return "匹配封面和歌词"
        case .report:return "导入结果"
        case .clearHistory:return "清空最近播放"
        case .clearListening:return "清空听歌统计"
        case .inventory:return "音乐库概况"
        case .importPanel:return "导入音乐"
        case .recycle:return "移入系统废纸篓"
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(title).font(.system(size:18,weight:.semibold))
                Spacer()
                Tool("xmark","关闭  Esc",14){m.setDialog(nil)}
            }.frame(height:27)
            switch dialog {
            case .artwork(let key):coverGrid(key)
            case .newList(let ids):nameForm(nil,ids)
            case .rename(let id):nameForm(id,[])
            case .deleteList(let id):
                question("删除「\(m.library.lists[id]?.name ?? "歌单")」？","歌曲仍会留在音乐库和其他歌单中。网易云里的原歌单也会保留。","删除歌单"){m.deleteList(id)}
            case .addTo(let songs):listChoices(songs)
            case .addSongs(let list):songChoices(list)
            case .deleteSongs(let ids):removal(ids)
            case .edit(let id):editForm(id)
            case .details(let id):
                if let song=m.library.rows[id] {trackPanel(song)}
                else {Text("这首歌已经不在列表里了。")}
            case .lookup(let id):SongLookupPanel(m:m,id:id,room:room)
            case .report:report
            case .clearListening:
                question("清空所有听歌时长和歌曲排行？","最近播放、歌单、收藏片段和已有备份都会保留。清空后无法撤销。","清空统计"){m.setDialog(nil);m.clearListeningReport()}
            case .clearHistory:
                question("清空本机最近播放的记录？","听歌时长、歌单、喜欢的歌曲和音频文件会保留。","清空记录"){m.data.collection.recent=[];m.setDialog(nil)}
            case .inventory:inventory
            case .importPanel:imports
            case .recycle(let ids):
                let count=ids.filter{key in m.data.collection.deleted.contains{$0.id==key && $0.file != nil}}.count
                question("将 \(count) 份导入副本移到访达废纸篓？","这些副本会退出「最近删除」，以后需要重新导入。原文件和自带唱片会保留。","移到废纸篓"){m.recycleCopies(ids)}
            }
        }.padding(20).frame(width:426)
        .sheetSurface(21).contentShape(Rectangle())
        .onAppear {
            if case .rename(let id)=dialog {text=m.library.lists[id]?.name ?? "";editing=true}
            if case .newList=dialog {editing=true}
            if case .edit(let id)=dialog,let song=m.library.rows[id] {
                text=song.title;artist=song.artist;album=song.album;editing=true
            }
        }
    }
    func coverGrid(_ key:String)->some View {
        let selected=m.library.coverNumber(key)
        let side:CGFloat=height<510 ? 74:81
        return VStack(spacing:13) {
            VStack(spacing:10) {
                ForEach(0..<4,id:\.self) {y in
                    HStack(spacing:12) {
                        ForEach(0..<4,id:\.self) {x in
                            let n=4*y+x
                            Button{m.changeCover(key,to:n)}label:{
                                MusicCover(side:side,number:n)
                                    .overlay {
                                        if n==selected {
                                            RoundedRectangle(cornerRadius:side*0.19,style:.continuous)
                                                .stroke(Color.lagoon,lineWidth:2).padding(-3)
                                        }
                                    }
                                    .overlay(alignment:.bottomTrailing){
                                        if n==selected {
                                            Glyph("checkmark",11).foregroundColor(.aubergine)
                                                .frame(width:20,height:20).background(Circle().fill(Color.lagoon))
                                                .shadow(color:.black.opacity(0.34),radius:2,y:1).padding(4)
                                        }
                                    }
                            }.help(RecordArt.names[n]).accessibilityLabel(RecordArt.names[n])
                                .accessibilityAddTraits(n==selected ? .isSelected:[])
                        }
                    }
                }
            }.frame(maxWidth:.infinity)
            HStack {
                Text("点选即保存，仅更改本机封面").foregroundColor(.paperDim)
                Spacer()
                Button("恢复默认"){m.changeCover(key,to:nil)}.foregroundColor(.lagoon)
            }.font(.system(size:12.5))
        }
    }
    func field(_ label:String,_ input:Binding<String>)->some View {
        TextField("",text:input).textFieldStyle(.plain).roomPrompt(label,visible:input.wrappedValue.isEmpty).padding(.horizontal,12).frame(height:37).tile(10)
    }
    func footer(_ label:String,enabled:Bool=true,danger:Bool=false,_ job:@escaping ()->Void)->some View {
        HStack(spacing:10) {
            Button{m.setDialog(nil)}label:{Text("取消").frame(maxWidth:.infinity).frame(height:38).tile()}
                .musicTarget("dialog.cancel")
            if danger {
                Button(action:job){Text(label).frame(maxWidth:.infinity).frame(height:38).tile(11,true).foregroundColor(Color.coralInk)}
                    .musicTarget("dialog.confirm")
            } else {
                SolidButton(label,action:job).disabled(!enabled).opacity(enabled ? 1:0.42)
                    .musicTarget("dialog.apply")
            }
        }
    }
    func note(_ string:String)->some View {
        Text(string).font(.system(size:12.5)).foregroundColor(.paperDim).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
    }
    func question(_ headline:String,_ more:String,_ button:String,_ job:@escaping ()->Void)->some View {
        Group {
            Text(headline).font(.system(size:15,weight:.medium)).lineLimit(3).fixedSize(horizontal:false,vertical:true)
            note(more)
            footer(button,danger:true,job)
        }
    }
    func removal(_ selection:[String])->some View {
        let ids=selection.unique.filter{m.library.rows[$0] != nil}
        let label=ids.count==1 ? "移除「\(m.library.rows[ids[0]]?.title ?? "")」？":"移除 \(ids.count) 首歌曲？"
        let local=ids.filter{m.library.offsets[$0] != nil}.count
        let summary = local==0 ? "仅从音乐库移除曲目记录，网易云的歌单和下载文件会保留。":
            (local==ids.count ? "导入的歌曲副本会移出音乐库和歌单，原文件会保留。":"只移动导入的副本，其余歌曲仅从音乐库移除记录。原文件和网易云歌单会保留。")
        return question(label,summary+"可在「最近删除」恢复。","移至最近删除"){m.deleteSongs(ids)}
    }
    @ViewBuilder func nameForm(_ id:String?,_ items:[String])->some View {
        let allowed=m.validListName(text,except:id)
        let apply:()->Void={
            guard m.validListName(text,except:id) else {return}
            if let key=id {m.renameList(key,to:text)}
            else {_=m.createList(text,with:items)}
        }
        field("给歌单起个名字",$text).focused($editing).onSubmit(apply).musicTarget("dialog.name")
            .onChange(of:text){if $0.count>50 {text=String($0.prefix(50))}}
        HStack {
            if !text.isEmpty && !allowed {note("请输入其他歌单名")}
            else {note(items.isEmpty ? "只保存在这台 Mac 上":"会加入 \(items.count) 首歌曲")}
            Spacer()
            note("\(text.count) / 50")
        }
        footer(id==nil ? "创建歌单":"保存",enabled:allowed,apply)
    }
    @ViewBuilder func editForm(_ id:String)->some View {
        field("歌名",$text).focused($editing)
        field("歌手",$artist)
        field("专辑",$album)
        note("只修改音乐库里的显示信息，不改原文件。")
        footer("保存",enabled:!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty){
            m.updateSong(id,title:text,artist:artist,album:album)
        }
    }
    @ViewBuilder func listChoices(_ songs:[String])->some View {
        Button{m.setDialog(.newList(songs))}label:{
            HStack(spacing:10) {Glyph("plus",14);Text("新建歌单并加入");Spacer()}
                .padding(.horizontal,12).frame(height:37).tile(10,true).foregroundColor(.lagoon)
        }
        ScrollView {
            LazyVStack(spacing:4) {
                listChoice("likes","我喜欢的音乐",songs)
                ForEach(m.data.collection.lists) {list in listChoice(list.id,list.name,songs)}
            }.padding(.trailing,5)
        }.frame(height:min(room,CGFloat(m.data.collection.lists.count+1)*46))
    }
    func listChoice(_ id:String,_ name:String,_ songs:[String])->some View {
        let existing=Set(m.library.members[id] ?? [])
        let has=songs.allSatisfy{existing.contains($0)}
        return ListAction{_ = m.addSongs(songs,to:id)}label:{
            HStack(spacing:10) {
                MusicCover(side:29,number:m.library.coverNumber(id))
                Text(name).lineLimit(1)
                Spacer()
                Text("\(existing.count) 首").font(.system(size:12)).foregroundColor(.paperDim)
                Glyph(has ? "checkmark":"plus",13).foregroundColor(.lagoon)
            }.padding(.horizontal,10).frame(height:42).tile(9)
        }.disabled(has).opacity(has ? 0.62:1)
    }
    @ViewBuilder func songChoices(_ id:String)->some View {
        let list=m.library.lines(.catalog,query:filter)
        let existing=Set(m.library.members[id] ?? [])
        field("搜索全部歌曲",$filter)
        ScrollView {
            LazyVStack(spacing:4) {
                if list.isEmpty {note("没有匹配的歌曲").padding(.top,24)}
                ForEach(list) {line in
                    let has=existing.contains(line.id)
                    let taken=picks.contains(line.id)
                    ListAction{
                        if !has && picks.remove(line.id)==nil {picks.insert(line.id)}
                    }label:{
                        HStack(spacing:9) {
                            Glyph(has || taken ? "checkmark.circle.fill":"circle",14).foregroundColor(taken ? .lagoon:.paperDim)
                            Text(line.title).lineLimit(1)
                            if !line.canPlay {Text(line.detail).font(.system(size:10)).foregroundColor(.paperDim)}
                            Spacer()
                            Text(has ? "已添加":line.artist).font(.system(size:12)).foregroundColor(.paperDim).lineLimit(1).frame(maxWidth:120,alignment:.trailing)
                        }.padding(.horizontal,9).frame(height:34).tile(9,taken)
                    }.opacity(has ? 0.5:1)
                }
            }.padding(.trailing,6)
        }.frame(height:room-25)
        footer("添加 \(picks.count) 首",enabled:!picks.isEmpty){_ = m.addSongs(m.library.idList(.catalog).filter{picks.contains($0)},to:id)}
    }
    func menuLine(_ icon:String,_ name:String,_ hint:String?=nil,danger:Bool=false,_ job:@escaping ()->Void)->some View {
        ListAction(action:job) {
            HStack(spacing:10){
                Glyph(icon,14).foregroundColor(danger ? Color.coralInk:.lagoon).frame(width:19)
                Text(name).lineLimit(1)
                Spacer(minLength:4)
                if let label=hint {Text(label).font(.system(size:12)).foregroundColor(.paperDim).lineLimit(1)}
                Glyph("chevron.right",10).foregroundColor(.paperDim)
            }.padding(.horizontal,11).frame(height:36).contentShape(Rectangle()).tile(9)
        }.foregroundColor(danger ? Color.coralInk:.paperInk)
    }
    @ViewBuilder var imports:some View {
        VStack(spacing:7) {
            menuLine("music.note","选取音乐或视频","⌘O"){m.pickMusic()}
            menuLine("folder","导入整个文件夹","⇧⌘O"){m.pickMusic(folders:true)}
            menuLine("arrow.triangle.2.circlepath","更新网易云本地音乐","读取本机"){m.syncLocalCloud()}
            menuLine("music.note.list","从歌单文件导入","M3U · M3U8 · AFLIST"){m.pickMusic(playlist:true)}
        }
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:8) {
                Glyph("cloud",15).foregroundColor(.lagoon)
                Text("从网易云自动补全封面和歌词").font(.system(size:13,weight:.medium))
                Spacer()
                Toggle("",isOn:Binding(get:{m.automaticMatching},set:m.setAutomaticMatching))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden().tint(.lagoon)
                    .accessibilityLabel(Text("联网自动匹配")).musicTarget("lookup.toggle")
            }
            note(m.automaticMatching ? "优先使用本地文件。缺少时仅发送歌名、歌手或歌曲编号，不上传音频。":"只读取音频、同名歌词和 meta 里的封面。再次导入会补缺，已有文件会保留。")
        }
        if let list=m.importDestination {
            note("新导入的歌曲也会加入「"+(m.library.lists[list]?.name ?? "我喜欢的音乐")+"」。")
        }
        HStack {
            Button("查看音乐库概况"){m.setDialog(.inventory)}.foregroundColor(.lagoon)
            Spacer()
            if m.importSummary.hasResults {ListAction{m.setDialog(.report)}label:{Text("上次导入结果").foregroundColor(.lagoon)}.musicTarget("lookup.report")}
        }
    }
    @ViewBuilder var report:some View {
        let info=m.importSummary
        Text(info.sentence).font(.system(size:15,weight:.medium)).lineSpacing(4).foregroundColor(.lagoon).fixedSize(horizontal:false,vertical:true)
        if !info.notes.isEmpty || !info.localIssues.isEmpty {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:9) {
                    ForEach(info.localIssues) {issue in note(issue.message)}
                    ForEach(info.notes.indices,id:\.self){i in
                        HStack(spacing:8) {
                            note(info.notes[i])
                            if let id=info.chooseVersion[i],m.library.rows[id]?.status == .local {
                                Spacer()
                                ListAction{m.setDialog(.lookup(id))}label:{
                                    Text("选版本").font(.system(size:12.5,weight:.semibold)).foregroundColor(.lagoon)
                                        .padding(.horizontal,9).frame(height:28).tile(9).fixedSize()
                                }.musicTarget("lookup.choose")
                            }
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(11)
            }.frame(height:min(room-50,180,max(58,CGFloat(info.notes.count+info.unresolved)*42+18))).tile()
        }
        HStack(spacing:12) {
            if info.onlinePending>0 {ListAction{m.cancelMatching()}label:{Text("停止联网匹配").foregroundColor(.lagoon).frame(height:36)}.musicTarget("lookup.stop")}
            SolidButton("回到音乐库"){m.setDialog(nil)}
        }
    }

    func detachLabel(_ section:ListenSection)->String? {
        switch section {
        case .list:return "从当前歌单移除"
        case .likes:return "取消喜欢"
        case .recent:return "移出最近播放"
        case .queue:return "从播放队列移除"
        default:return nil
        }
    }
    var mayReorder:Bool {m.permitsReorder}
    func actionRows(_ item:SongLine)->Int {
        var rows=1
        if item.canPlay {rows+=item.id==m.currentTrack.id ? 1:3}
        else {rows+=item.cloudID==nil ? 1:2}
        if mayReorder && m.library.idList(m.listening.page).contains(item.id) {rows+=1}
        if item.status == .local {rows+=3}
        if detachLabel(m.listening.page) != nil {rows+=1}
        rows+=1
        return rows
    }
    @ViewBuilder func trackPanel(_ item:SongLine)->some View {
        HStack(spacing:12) {
            Sleeve(notes:m.notesFor(item.id),side:52)
            VStack(alignment:.leading,spacing:5) {
                Text(item.title).font(.system(size:15,weight:.medium)).lineLimit(1).help(item.title)
                Text([item.artist,item.album].filter{!$0.isEmpty}.joined(separator:" · ")).lineLimit(1).font(.system(size:12.5)).foregroundColor(.paperDim)
            }
            Spacer()
            Tool(m.library.liked.contains(item.id) ? "as.liked":"as.heart","喜欢",15){m.toggleLike(item.id)}
                .foregroundColor(Color.coralInk)
        }
        if !item.canPlay {
            note(item.status == .protected ? "这是本机的 NCM 文件。用网易云打开，或关联你已有的可播放版本。":"本机还没有这首歌的可播放音频。可以选择已有的本地文件。")
        }
        let rows=actionRows(item)
        ScrollView {
            VStack(spacing:6) {
                if item.canPlay {
                    let active=m.currentTrack.id==item.id && m.playing
                    menuLine(active ? "pause.fill":"play.fill",active ? "暂停":"播放",item.fromMovie ? "MV 音轨 · "+item.format:item.format){
                        m.setDialog(nil);m.playLine(item)
                    }
                    if item.id != m.currentTrack.id {
                        menuLine("text.insert","下一首播放"){m.setDialog(nil);m.nextInQueue([item.id],immediately:true)}
                        menuLine("text.append","添加到队尾"){m.setDialog(nil);m.nextInQueue([item.id],immediately:false)}
                    }
                } else {
                    if item.cloudID != nil {
                        menuLine("arrow.up.right.square",item.status == .protected ? "用网易云打开":"在网易云查看歌曲"){
                            m.setDialog(nil);m.openNetEase(item.id)
                        }
                    }
                    menuLine("link","关联本地文件…"){m.pickMusic(link:item.id)}
                }
                menuLine("plus","加入歌单…"){m.setDialog(.addTo([item.id]))}
                if mayReorder,let index=m.library.idList(m.listening.page).firstIndex(of:item.id) {
                    HStack(spacing:8) {
                        Button{m.moveSong(item.id,step:-1)}label:{Label("上移",systemImage:"arrow.up").frame(maxWidth:.infinity).frame(height:34).tile(9)}.disabled(index==0)
                        Button{m.moveSong(item.id,step:1)}label:{Label("下移",systemImage:"arrow.down").frame(maxWidth:.infinity).frame(height:34).tile(9)}.disabled(index+1==m.library.idList(m.listening.page).count)
                    }
                }
                if item.status == .local {
                    menuLine("cloud","匹配封面和歌词…","网易云"){m.setDialog(.lookup(item.id))}
                        .musicTarget("track.lookup")
                    menuLine("photo","选择歌曲封面…","JPG · PNG"){m.setDialog(nil);m.pickSongCover(item.id)}
                    menuLine("pencil","编辑歌曲信息…"){m.setDialog(.edit(item.id))}
                }
                if let label=detachLabel(m.listening.page) {
                    menuLine("minus.circle",label){m.setDialog(nil);m.detach([item.id],from:m.listening.page)}
                }
                menuLine("trash","从音乐库删除…",danger:true){m.setDialog(.deleteSongs([item.id]))}
            }.padding(.trailing,5)
        }.frame(height:min(room-(item.canPlay ? 0:30),CGFloat(rows*42-4)))
    }
}
