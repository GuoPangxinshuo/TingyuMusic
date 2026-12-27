import SwiftUI
import AppKit

// The sidebar owns the action, not the import sheet. Keep one job alive even
// when the sidebar disappears during a page change.
@MainActor
final class ShelfOrganizer:ObservableObject {
    static let shared = ShelfOrganizer()
    enum Phase:String { case idle="整理音乐",sorting="1/2  正在整理",waiting="2/2  等待导入",loading="2/2  正在导入" }
    @Published private(set) var phase:Phase = .idle
    private(set) var lastMessage=""
    @Published private(set) var verifying:(file:String,percent:Int)?
    @Published private(set) var stopping=false
    @Published private(set) var recycling=false
    private var generation=0
    private var active:Task<Void,Never>?
    var title:String {
        if stopping {return "正在停止…"}
        if recycling {return "清理原件…"}
        if phase == .sorting,let value=verifying {return "1/2  核对 \(value.percent)%"}
        return phase.rawValue
    }
    func stop() {
        guard phase != .idle,!stopping else {return}
        stopping=true
        active?.cancel()
    }
    func start(_ m:Home) {
        guard phase == .idle else {return}
        guard !m.importing else {m.toast("请等当前导入完成",seconds:3);return}
        phase = .sorting
        lastMessage = ""
        let user = FileManager.default.homeDirectoryForCurrentUser
        generation+=1
        let runID=generation
        active=Task { [self] in
            defer {
                active=nil
                verifying=nil
                recycling=false
                stopping=false
                phase = .idle
            }
            do {
                let worker=Task.detached(priority:.utility) { [self] in
                    try LocalMusicFolder.arrange(home:user) { name,percent in
                        Task { @MainActor in
                            guard self.generation==runID,self.phase == .sorting,!self.stopping else {return}
                            self.verifying=(name,percent)
                        }
                    }
                }
                let work=try await withTaskCancellationHandler(operation:{
                    try await worker.value
                },onCancel:{worker.cancel()})
                try Task.checkCancellation()
                verifying=nil
                let archive=work.archived>0 ? "已复制 \(work.archived) 个 NCM 到桌面「1」" :
                    (work.existing>0 ? "桌面「1」已有 \(work.existing) 个相同的 NCM" : "")
                func status(_ text:String) -> String {
                    archive.isEmpty ? text : (text.isEmpty ? archive : archive+" · "+text)
                }
                // Recycle only after successful completion, including the
                // archive-only case where there is no library import to run.
                @MainActor func completed(_ detail:String) async throws {
                    try Task.checkCancellation()
                    let cleanup=work.cleanup
                    recycling=true
                    let worker=Task.detached(priority:.utility) {cleanup.recycle()}
                    let outcome=await withTaskCancellationHandler(operation:{
                        await worker.value
                    },onCancel:{worker.cancel()})
                    var parts=[String]()
                    if outcome.stopped {parts.append("清理已停止")}
                    if !archive.isEmpty {parts.append(archive)}
                    if !detail.isEmpty {parts.append(detail)}
                    if outcome.moved>0 {parts.append("\(outcome.moved) 个原件已移到废纸篓")}
                    let left=work.skipped+outcome.kept
                    if left>0 {parts.append("保留 \(left) 个原件")}
                    finish(parts.joined(separator:" · "),m)
                }
                guard work.hasAudio else {
                    try await completed("「2」中暂无可导入的歌曲")
                    return
                }
                // A normal import may have started while files were being copied.
                // Keep the pending second step rather than asking for another click.
                if m.importing {
                    phase = .waiting
                    while m.importing {
                        try Task.checkCancellation()
                        try await Task.sleep(nanoseconds:300_000_000)
                    }
                }
                try Task.checkCancellation()
                phase = .loading
                // The library's existing Stop action must cancel this same task.
                m.importJob=active
                await m.importMusic([work.folder],into:nil,link:nil,report:BatchReport(),cloudScan:false,showReport:false)
                let receipt=m.importSummary
                if receipt.incomplete {
                    finish(status("导入已停止，已完成的歌曲已保留"),m)
                    return
                }
                if m.dirty {
                    finish("曲库尚未保存，请检查可用磁盘空间",m)
                    return
                }
                if receipt.failed>0 || receipt.skipped>0 {
                    finish(status(String(receipt.sentence.prefix(36))+" · 已保留下载原件"),m)
                    return
                }
                let line = receipt.added>0 ? "已从「2」导入 \(receipt.added) 首" : "已检查「2」，未新增歌曲"
                let pending=receipt.unresolved>0 ? " · \(receipt.unresolved) 项待确认" : ""
                try await completed(line+pending)
            } catch is CancellationError {
                finish("整理已停止，已完成的文件已保留",m)
            } catch {
                finish("整理未完成 · "+error.localizedDescription,m)
            }
        }
    }
    private func finish(_ info:String,_ m:Home) {
        lastMessage=info
        m.toast(info,seconds:4)
    }
}

struct OrganizeSidebarButton:View {
    @ObservedObject var m:Home
    @ObservedObject private var job = ShelfOrganizer.shared
    @State private var hovering=false
    var body:some View {
        let busy = job.phase != .idle
        Button {if !busy {job.start(m)}} label:{
            HStack(spacing:9) {
                Image(systemName:busy ? "hourglass":"folder.badge.gearshape")
                    .font(.system(size:14,weight:.medium)).frame(width:18)
                    .foregroundColor(Color(0xc3f5ff))
                Text(job.title).font(.system(size:13,weight:.medium))
                    .lineLimit(1)
                Spacer(minLength:2)
                if busy {
                    Color.clear.frame(width:23,height:22)
                }
            }
            .frame(height:32).padding(.horizontal,9)
            .foregroundColor(.white)
            .background(RoundedRectangle(cornerRadius:8,style:.continuous)
                .fill(Color(0x8ae4ff).opacity(hovering || busy ? 0.20:0.08)))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .disabled(!busy && m.importing)
            .onHover {hovering=$0}
            .accessibilityLabel(job.title)
            .accessibilityHint(busy ? "" : "整理并自动导入，核对后将下载原件移到废纸篓")
            .help(job.verifying?.file ?? (busy ? job.title : "NCM 归档到桌面「1」，普通歌曲从「2」自动导入。完成并核对后，下载原件会移到废纸篓。"))
            .overlay(alignment:.trailing) {
                if busy {
                    Button {job.stop()} label:{
                        Image(systemName:"xmark.circle")
                            .font(.system(size:15,weight:.medium)).foregroundColor(.white)
                            .frame(width:29,height:30).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(job.stopping)
                        .accessibilityLabel("停止本次操作").help("停止本次操作，已完成的文件会保留")
                        .musicTarget("directory.stopOrganizer")
                }
            }
            .musicTarget("directory.organizeMusic")
    }
}


// Copy and verify first. Neither conflicts nor unsupported files earn a cleanup receipt.
private enum LocalMusicFolder {
    struct Result {
        let folder:URL
        let hasAudio:Bool
        let skipped:Int
        let archived:Int
        let existing:Int
        let cleanup:OrganizerCleanup
    }
    static let audio:Set<String> = ["mp3","m4a","flac","wav","aif","aiff","aac","alac","caf"]
    static let sidecars:Set<String> = ["lrc","yrc","lyc","jpg","jpeg","png","heic","webp"]
    struct NotDirectory:LocalizedError {
        let path:String
        var errorDescription:String? { "请确认「"+path+"」是可访问的普通文件夹" }
    }
    static func arrange(home:URL,progress:@escaping @Sendable (String,Int)->Void = {_,_ in})throws -> Result {
        let fm=FileManager.default
        let compare=OrganizerComparison(progress:progress)
        let desk=home.appendingPathComponent("Desktop",isDirectory:true)
        let source=home.appendingPathComponent("Music/网易云音乐",isDirectory:true)
        let output=desk.appendingPathComponent("2",isDirectory:true)
        let originals=desk.appendingPathComponent("1",isDirectory:true)
        var cleanup=OrganizerCleanup(home:home)
        var archived=0,existing=0
        var skipped=0
        var audioPresent=false
        func folder(_ url:URL,create:Bool=false)throws {
            if create && !fm.fileExists(atPath:url.path) {
                try fm.createDirectory(at:url,withIntermediateDirectories:false)
            }
            let props = try url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
            guard props.isSymbolicLink != true, props.isDirectory==true else {
                throw NotDirectory(path:url.lastPathComponent)
            }
        }
        // Stage on the same volume. Never replace an existing destination.
        func verifiedCopy(_ file:URL,to target:URL)throws {
            let temp=target.deletingLastPathComponent().appendingPathComponent(".tingyu-"+UUID().uuidString)
            defer {try? fm.removeItem(at:temp)}
            try Task.checkCancellation()
            try fm.copyItem(at:file,to:temp)
            guard try compare.equal(file,temp) else {
                throw OrganizerComparison.Changed(name:file.lastPathComponent)
            }
            try Task.checkCancellation()
            try fm.moveItem(at:temp,to:target)
        }
        func archive(_ file:URL,size:Int)throws -> URL {
            try folder(originals,create:true)
            var name=file.lastPathComponent
            let stem=file.deletingPathExtension().lastPathComponent
            var number=1
            while true {
                try Task.checkCancellation()
                let target=originals.appendingPathComponent(name)
                if !fm.fileExists(atPath:target.path) {
                    try verifiedCopy(file,to:target)
                    archived+=1
                    return target
                }
                let old=try target.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                if old.isSymbolicLink != true,old.isRegularFile==true,old.fileSize==size,
                   try compare.equal(file,target) {
                    existing+=1
                    return target
                }
                number+=1
                name=stem+" (\(number))."+file.pathExtension
            }
        }
        try folder(desk)
        try folder(output,create:true)
        func visit(_ from:URL,_ destination:URL?)throws {
            let keys:Set<URLResourceKey>=[.isRegularFileKey,.isSymbolicLinkKey,.isDirectoryKey,.isPackageKey,.fileSizeKey]
            let children=try fm.contentsOfDirectory(at:from,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles)
            for file in children {
                try Task.checkCancellation()
                let flags=try file.resourceValues(forKeys:keys)
                guard flags.isSymbolicLink != true,flags.isPackage != true else {continue}
                if flags.isDirectory==true {
                    if ["part","download","tmp","partial"].contains(file.pathExtension.lowercased()) {continue}
                    let sub=destination?.appendingPathComponent(file.lastPathComponent,isDirectory:true)
                    if let sub=sub {try folder(sub,create:true)}
                    try visit(file,sub)
                    continue
                }
                let ext=file.pathExtension.lowercased()
                guard flags.isRegularFile==true,let size=flags.fileSize,size>0 else {continue}
                if destination != nil && ext=="ncm" {
                    let original=OrganizerCleanup.Stamp(file)
                    let target=try archive(file,size:size)
                    cleanup.record(file,target,original:original)
                    continue
                }
                guard audio.contains(ext) || sidecars.contains(ext) else {continue}
                guard let destination=destination else {
                    if audio.contains(ext) {audioPresent=true;return}
                    continue
                }
                let original=OrganizerCleanup.Stamp(file)
                let target=destination.appendingPathComponent(file.lastPathComponent)
                if fm.fileExists(atPath:target.path) {
                    let other=try target.resourceValues(forKeys:keys)
                    if other.isSymbolicLink==true || other.isRegularFile != true ||
                        other.fileSize != flags.fileSize {
                        skipped+=1
                    } else if try !compare.equal(file,target) {
                        skipped+=1
                    } else {
                        cleanup.record(file,target,original:original)
                    }
                    continue
                }
                try verifiedCopy(file,to:target)
                cleanup.record(file,target,original:original)
            }
        }
        if fm.fileExists(atPath:source.path) {
            try folder(source)
            try visit(source,output)
        }
        try visit(output,nil)
        return Result(folder:output,hasAudio:audioPresent,skipped:skipped,archived:archived,existing:existing,cleanup:cleanup)
    }
}

