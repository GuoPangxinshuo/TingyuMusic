import SwiftUI
import UniformTypeIdentifiers
import AppKit

extension Home {
    var canReceiveMusic:Bool {
        guard (panel == nil || panel == .music),!importing else {return false}
        guard let dialog=listening.dialog else {return true}
        if case .details(let key)=dialog {return library.rows[key]?.canPlay==false}
        return dialog == .importPanel
    }
    @MainActor static func droppedURL(_ item:NSItemProvider) async ->URL? {
        await withCheckedContinuation { continuation in
            _ = item.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier) { bytes,error in
                guard let bytes = bytes,let url = URL(dataRepresentation:bytes,relativeTo:nil),url.isFileURL,
                      AudioImport.accepts(url) || (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory)==true else {
                    continuation.resume(returning:nil);return
                }
                continuation.resume(returning:url)
            }
        }
    }
    @MainActor func receiveMusic(_ providers:[NSItemProvider],into explicit:String?=nil)->Bool {
        guard canReceiveMusic,!providers.isEmpty else {return false}
        let supported = providers.filter{$0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)}
        guard !supported.isEmpty else {return false}
        if let key=explicit,key != "likes" && library.lists[key]==nil {return false}
        let target=explicit ?? importDestination
        let fromRoom=panel==nil
        var linked:String?
        if case .details(let id)=listening.dialog {linked=id}
        importing = true;importText = "正在读取文件"
        importJob = Task { @MainActor [weak self] in
            var urls = [URL]()
            for provider in supported {
                if let url = await Self.droppedURL(provider) {urls.append(url)}
            }
            guard let self = self else {return}
            guard !urls.isEmpty else {
                self.importing = false;self.importText = ""
                self.toast("请拖入本地音乐或视频文件");return
            }
            if linked != nil && (urls.count != 1 || (try? urls[0].resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) != true || !AudioImport.accepts(urls[0]) || AudioImport.listTypes.contains(urls[0].pathExtension.lowercased()) || urls[0].pathExtension.lowercased()=="ncm") {
                self.importing=false;self.importText="";self.toast("关联时请拖入一个普通音频或视频文件");return
            }
            if fromRoom && self.panel == nil  {
                self.open(.music);self.go(.local)
            } else if let key=explicit,self.panel == .music && self.listening.dialog==nil {
                self.go(key=="likes" ? .likes:.list(key))
            }
            self.setDialog(nil)
            await self.importMusic(urls,into:linked==nil ? target:nil,link:linked)
        }
        return true
    }
}

struct DropTarget:View {
    @ObservedObject var m:Home
    var title:String {
        if case .details(let id)=m.listening.dialog {return "松开，为「"+(m.library.rows[id]?.title ?? "歌曲")+"」关联音频"}
        if let name=m.hoverPlaylist ?? m.importDestination {
            return "松开，添加到「"+(m.library.lists[name]?.name ?? "我喜欢的音乐")+"」"
        }
        return "松开，导入本地音乐库"
    }
    var hint:String {
        if case .details=m.listening.dialog {return "一次拖入一个音频或视频文件，视频只取音轨"}
        return "音乐、文件夹和歌单都可以 · 视频只取音轨"
    }
    var body:some View {
        ZStack {
            RoundedRectangle(cornerRadius:16).fill(Color(0x24162b).opacity(0.37))
            RoundedRectangle(cornerRadius:16).strokeBorder(Color.peach,style:StrokeStyle(lineWidth:3,lineCap:.round,dash:[9,9]))
            VStack(spacing:10) {
                Glyph("music.note.list",29).foregroundColor(.peach)
                Text(title).font(.system(size:17,weight:.semibold)).lineLimit(2)
                    .multilineTextAlignment(.center).frame(maxWidth:360)
                Text(hint).font(.system(size:13)).foregroundColor(.muted)
            }.padding(.vertical,20).padding(.horizontal,34).glass()
        }.padding(13).allowsHitTesting(false)
    }
}

// Finder drops on a sidebar row use that list even if another page is open.
// The regular click, context menu and accessibility actions remain native.
struct PlaylistDrop:ViewModifier {
    @ObservedObject var m:Home
    let page:ListenSection
    @State private var hover=false
    var destination:Bool {
        if case .list=page {return true}
        return page == .likes
    }
    @ViewBuilder func body(content:Content)->some View {
        if destination {
            content
                .background(PlaylistArea(key:page.key))
                .overlay {
                    if hover && m.canReceiveMusic && m.listening.dialog==nil {
                        RoundedRectangle(cornerRadius:9).strokeBorder(Color.peach,lineWidth:2).allowsHitTesting(false)
                    }
                }
                .onDrop(of:[UTType.fileURL.identifier],isTargeted:$hover){items in
                    guard m.canReceiveMusic,m.listening.dialog==nil else {return false}
                    m.hoverPlaylist=nil
                    return m.receiveMusic(items,into:page.key)
                }
                .onChange(of:hover){active in
                    if active && m.canReceiveMusic && m.listening.dialog==nil {m.hoverPlaylist=page.key}
                    else if m.hoverPlaylist==page.key {m.hoverPlaylist=nil}
                }
                .onDisappear{if m.hoverPlaylist==page.key {m.hoverPlaylist=nil}}
        } else {content}
    }
}
