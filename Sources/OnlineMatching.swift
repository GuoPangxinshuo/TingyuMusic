import Foundation

struct OnlineRequest {
    let record:LocalRecord
    let batch:UUID
    let hint:String?
    let cover:Bool
    let lyrics:Bool
    let row:Int
    var id:String {record.id.uuidString}
}
struct MatchReceipt {
    var cover=false,lyrics=false
    var note:String?
    var needsVersion=false
    var changed:Bool {cover || lyrics}
    var message:String {
        let summary=cover && lyrics ? "已补全封面和歌词":(cover ? "已补全封面":(lyrics ? "已补全歌词":""))
        return [summary,note ?? ""].filter{!$0.isEmpty}.joined(separator:" · ")
    }
}

extension Home {
    var automaticMatching:Bool {data.onlineMatch != false}
    func setAutomaticMatching(_ enabled:Bool) {
        data.onlineMatch=enabled
        if !enabled {cancelMatching()}
    }
    func cancelMatching() {
        onlineGeneration &+= 1
        onlineTask?.cancel();onlineTask=nil;matchingID=nil
        onlineQueue.removeAll()
        if importSummary.onlinePending>0 {
            var report=importSummary
            for (index,id) in report.onlineRows where report.notes.indices.contains(index) {
                if let song=data.customMusic?.first(where:{$0.id.uuidString==id}) {
                    report.notes[index]=song.title+" · 已停止联网匹配"
                    report.chooseVersion[index]=id
                }
            }
            report.onlineRows.removeAll()
            report.onlinePending=0;importSummary=report
        }
    }

    // The local import is complete before the first network call. Look up
    // only records explicitly selected for this import, never the whole shelf.
    func missingMaterials(_ requests:[AttachmentBatch.Request],_ result:AttachmentBatch.Outcome,
                          summary:inout BatchReport)->[OnlineRequest] {
        let start=summary.notes.count
        for detail in result.details {summary.log(detail)}
        guard automaticMatching,onlinePermitted,!Task.isCancelled else {return []}
        let records=Dictionary((data.customMusic ?? []).map{($0.id.uuidString,$0)},uniquingKeysWith:{a,_ in a})
        let indices=Dictionary(result.detailIDs.enumerated().map{($0.element,start+$0.offset)},uniquingKeysWith:{a,_ in a})
        var jobs=[OnlineRequest](),seen=Set<String>()
        for request in requests {
            let id=request.id
            guard AudioImport.audioTypes.contains(request.file.pathExtension.lowercased()),seen.insert(id).inserted,
                  let file=records[id],!file.title.isEmpty else {continue}
            let art = !result.knownCovers.contains(id),words = !result.knownLyrics.contains(id)
            guard art || words else {continue}
            let row=indices[id] ?? -1
            jobs.append(OnlineRequest(record:file,batch:summary.batch,hint:result.hints[id],cover:art,lyrics:words,row:row))
            if summary.notes.indices.contains(row) {
                summary.notes[row]=file.title+" · 正在从网易云匹配"
                summary.onlineRows[row]=id
            }
        }
        summary.onlinePending=jobs.count
        return jobs
    }

    // Both automatic and explicit matches use exclusive writes. If the user
    // adds their own art or words during the download, their copy wins.
    private static func storeOnline(_ material:OnlineMaterials,_ notes:SongNotes) async ->MatchReceipt {
        var value=MatchReceipt(note:material.warning)
        do {
            if let data=material.cover,let file=notes.attachedCover,!Task.isCancelled {
                value.cover=try SongNotes.store(data,at:file)
            }
            if let text=material.lyrics,let file=notes.attached,!Task.isCancelled {
                value.lyrics=try SongNotes.store(text,at:file)
            }
        } catch {value.note="保存失败，请检查存储空间"}
        if !value.changed && value.note==nil {value.note="现有封面和歌词已保留"}
        return value
    }
    @MainActor func matchMaterials(_ record:LocalRecord,chosen:OnlineSong?=nil,hint:String?=nil,
                                   needCover:Bool=true,needLyrics:Bool=true) async throws->MatchReceipt {
        let id=record.id.uuidString
        guard onlinePermitted,data.customMusic?.contains(record)==true else {throw CancellationError()}
        let notes=notesFor(id)
        var wantArt=needCover,wantWords=needLyrics
        if wantArt,await notes.cover(side:32) != nil {wantArt=false}
        if wantWords,await notes.lyrics().hasText {wantWords=false}
        try Task.checkCancellation()
        guard wantArt || wantWords else {return MatchReceipt(note:"封面和歌词已齐，保留现有文件")}
        let client=onlineCatalog
        let candidate:OnlineSong
        if let selected=chosen {candidate=selected}
        else {candidate=try await client.identify(record,hint:hint ?? notes.cloudID)}
        let material=try await client.materials(candidate,cover:wantArt,lyrics:wantWords)
        try Task.checkCancellation()
        // A stale response must not attach to a replacement audio file.
        guard data.customMusic?.contains(record)==true,record.tune.audioURL(in:mix.media) != nil else {throw CancellationError()}
        var receipt=await Self.storeOnline(material,notes)
        if receipt.cover {refreshCovers([id])}
        if receipt.lyrics {
            if currentTrack.id==id {listening.songDetails=false}
            listening.notesRevision &+= 1
        }
        if receipt.note==nil {
            if wantWords && material.lyrics==nil {receipt.note="该版本暂无歌词"}
            else if wantArt && material.cover==nil {receipt.note="该版本暂无封面"}
        }
        return receipt
    }
    @MainActor func queueMatches(_ jobs:[OnlineRequest]) {
        guard !jobs.isEmpty,automaticMatching,onlinePermitted else {return}
        onlineQueue.append(contentsOf:jobs)
        guard onlineTask==nil else {return}
        let generation=onlineGeneration
        onlineTask=Task { @MainActor [weak self] in
            var first=true
            while let self=self,!Task.isCancelled,self.onlineGeneration==generation {
                guard self.automaticMatching,!self.onlineQueue.isEmpty else {
                    self.onlineTask=nil;self.matchingID=nil;return
                }
                if !first {
                    do {try await Task.sleep(nanoseconds:400_000_000)} catch {return}
                }
                first=false
                guard !Task.isCancelled,generation==self.onlineGeneration,!self.onlineQueue.isEmpty else {return}
                let job=self.onlineQueue.removeFirst()
                self.matchingID=job.id
                let outcome:MatchReceipt
                var halt=false
                do {
                    outcome=try await self.matchMaterials(job.record,hint:job.hint,needCover:job.cover,needLyrics:job.lyrics)
                } catch {
                    halt=(error as? LookupIssue) == .busy ||
                        (error as? URLError).map{[.notConnectedToInternet,.networkConnectionLost,.cannotConnectToHost,.cannotFindHost,.timedOut].contains($0.code)}==true
                    outcome=MatchReceipt(note:LookupIssue.note(error),needsVersion:(error as? LookupIssue) == .ambiguous)
                }
                guard !Task.isCancelled,generation==self.onlineGeneration else {return}
                self.reportMatch(job,outcome)
                if halt {
                    for pending in self.onlineQueue {self.reportMatch(pending,outcome,notify:false)}
                    self.onlineQueue.removeAll()
                    self.toast(outcome.note ?? "匹配暂停，已导入的音乐可以照常听",seconds:4)
                }
            }
        }
    }

    @MainActor private func reportMatch(_ job:OnlineRequest,_ result:MatchReceipt,notify:Bool=true) {
        guard importSummary.batch==job.batch else {return}
        var summary=importSummary
        summary.onlinePending=max(0,summary.onlinePending-1)
        summary.onlineRows[job.row]=nil
        summary.record(result,for:job.id)
        if summary.notes.indices.contains(job.row) {
            summary.notes[job.row]=job.record.title+" · "+result.message
            if result.note != nil {summary.chooseVersion[job.row]=job.id}
        }
        importSummary=summary
        if notify && summary.onlinePending==0 {
            let single=summary.added+summary.duplicates+summary.repaired==1
            if single {
                let message=result.needsVersion ? "有多个相近版本，请点「上次导入结果」选版本":result.message
                toast(String(job.record.title.prefix(25))+" · "+message,seconds:3.6)
            }
            else {toast(String(summary.sentence.prefix(55)),seconds:3)}
        }
    }
}
