import SwiftUI
import UniformTypeIdentifiers
import AppKit

extension Home {
    // CSV is a user-selected, descriptive inventory. It never includes audio,
    // links to local files, lyrics, identifiers or account details.
    func csvInventory()->Data {
        let index=library
        var titles=[String:[String]]()
        for key in index.idList(.likes) {titles[key,default:[]].append("我喜欢的音乐")}
        for list in data.collection.lists {
            for key in index.members[list.id] ?? [] {titles[key,default:[]].append(list.name)}
        }
        func quote(_ raw:String)->String {
            var text=raw.components(separatedBy:.newlines).joined(separator:" ")
            let first=text.trimmingCharacters(in:.whitespacesAndNewlines).first
            if let first=first,"=+-@".contains(first) {text="'"+text}
            return "\""+text.replacingOccurrences(of:"\"",with:"\"\"")+"\""
        }
        var lines=["\u{feff}歌名,歌手,专辑,时长,播放方式,来源,所在歌单"]
        for key in index.idList(.catalog) {
            guard let song=index.rows[key] else {continue}
            let how=song.canPlay ? "本地可播":(song.status == .protected ? "用网易云打开":(song.status == .missing ? "缺少副本":"待补音频"))
            let type=song.fromMovie ? "MV 音轨 · "+song.format:song.format
            let duration=song.seconds>0 ? DayKey.timer(Int(song.seconds)):""
            let groups=(titles[key] ?? []).joined(separator:" / ")
            lines.append([song.title,song.artist,song.album,duration,how,type,groups].map(quote).joined(separator:","))
        }
        return Data((lines.joined(separator:"\r\n")+"\r\n").utf8)
    }
    func exportInventory() {
        guard let w=scene?.window else {return}
        let sheet=NSSavePanel()
        sheet.nameFieldStringValue="听屿音乐-歌曲清单.csv"
        sheet.title="导出歌曲清单"
        sheet.message="含歌曲名称、歌手、播放方式和所属歌单。文件不含音频，请妥善保管。"
        sheet.canCreateDirectories=true;sheet.allowedContentTypes=[.commaSeparatedText]
        sheet.beginSheetModal(for:w){[weak self] answer in
            guard let self=self,answer == .OK,let url=sheet.url else {return}
            do {try self.csvInventory().write(to:url,options:.atomic);self.toast("歌曲清单已导出")}
            catch {self.toast("未能导出清单，请检查文件夹权限")}
        }
    }
}

extension MusicPop {
    @ViewBuilder var inventory:some View {
        let lists=m.data.collection.lists.filter{$0.source != nil}
        let partial=lists.filter(\.partial)
        let n=lists.count+(m.data.collection.origin == nil ? 0:1)
        HStack(spacing:8){
            inventoryTile(.room,"本地可播",Color.lagoon)
            if m.library.external.isEmpty {
                inventoryTile(.all,"全部曲目",Color.lagoon)
            } else {inventoryTile(.client,"网易云打开",Color.coralInk)}
            inventoryTile(.missing,"待补音频",Color.paperDim)
        }
        if n>0 {
            HStack {
                Text("网易云歌单 · \(n) 个").font(.system(size:14,weight:.semibold))
                Spacer()
                Text("本机读取").font(.system(size:12)).foregroundColor(.paperDim)
            }
            if !partial.isEmpty {
                ScrollView {
                    VStack(spacing:5) {
                        ForEach(partial){list in
                            ListAction{m.go(.list(list.id))}label:{
                                HStack {
                                    Text(list.name).lineLimit(1).help(list.name)
                                    Spacer(minLength:8)
                                    Text("\(list.downloadedCount) / \(list.expected ?? 0)").monospacedDigit().foregroundColor(.lagoon)
                                    Glyph("chevron.right",11).foregroundColor(.paperDim)
                                }.font(.system(size:12.5)).frame(height:20).contentShape(Rectangle())
                            }
                        }
                    }.padding(.trailing,5)
                }.frame(height:min(95,CGFloat(partial.count*25)))
                note("上面的歌单只读取到部分曲目。可以先在网易云客户端打开歌单，等名称加载后再更新。")
            } else {note("歌单和红心只在本机修改，不会回写网易云。")}
        } else {note("更新时只读取这台 Mac 上的歌单和下载目录。也可以直接导入单个文件或整个文件夹。")}
        note(m.library.external.isEmpty ? "点数字查看歌曲。待补的曲目保留在原歌单里，导入本地音频后就能播放。":"点数字查看歌曲。NCM 用网易云打开，待补歌曲可以关联已有的本地音频。")
        HStack(spacing:9) {
            Button{m.exportInventory()}label:{
                Text("导出歌曲清单…").frame(maxWidth:.infinity).frame(height:38).tile(11)
            }
            SolidButton("更新本地音乐"){m.syncLocalCloud()}.disabled(m.importing)
        }
    }
    func inventoryTile(_ scope:SongScope,_ label:String,_ color:Color)->some View {
        Button{
            m.go(.catalog);m.scopeSongs(scope)
        }label:{
            VStack(spacing:4) {
                Text(String(m.library.count(.catalog,scope))).font(.system(size:21,weight:.semibold)).monospacedDigit().foregroundColor(color)
                Text(label).font(.system(size:12)).foregroundColor(.paperDim)
            }.frame(maxWidth:.infinity).frame(height:63).tile(11)
        }.help(scope.help)
    }
}
