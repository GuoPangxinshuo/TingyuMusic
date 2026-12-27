import AppKit
import AVFoundation
import SwiftUI

extension RoomTests {
    static func quizChecks(_ app:Desk) async {
        defer {done()}
        guard runQA,let root=ProcessInfo.processInfo.environment["ROOM_QA"],
              app.m.savedFile.path==root+"/test-profile/Room.json",
              FileManager.default.homeDirectoryForCurrentUser.path==root+"/home",
              !app.m.onlinePermitted,app.win.ignoresMouseEvents,!app.m.playing else {
            check(false,"isolated quiz fixture required");return
        }
        // Only generated silence under the disposable test root. Never open
        // the real library, even when a copied profile is available.
        let base=URL(fileURLWithPath:root).appendingPathComponent("quiz-"+UUID().uuidString)
        let m=Home(folder:base)
        m.data.masterMuted=true
        m.mix.refresh(m.data)
        m.data.collection.hidden=Mix.builtins.map(\.id)
        let game=SongQuiz()
        game.next(m)
        check(!game.active && !game.message.isEmpty,"small collection has a clear fallback")
        do {
            try FileManager.default.createDirectory(at:m.mix.media,withIntermediateDirectories:true)
            guard let format=AVAudioFormat(standardFormatWithSampleRate:44_100,channels:1),
                  let silence=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:529_200),
                  let samples=silence.floatChannelData else {check(false,"silence allocation");return}
            silence.frameLength=silence.frameCapacity
            samples[0].initialize(repeating:0,count:Int(silence.frameLength))
            var records=[LocalRecord]()
            for title in ["远帆","潮汐","Sea","ＳＥＡ","晴空下很长很长的歌名也能被读到","缺失"] {
                let track=LocalRecord(id:UUID(),title:title,duration:12,artist:"静音样本",fileType:"wav")
                records.append(track)
                if title=="缺失" {continue}
                let file=try AVAudioFile(forWriting:track.tune.url(in:m.mix.media),settings:format.settings)
                try file.write(from:silence)
            }
            m.data.customMusic=records
            m.data.track=Mix.builtins.count
            m.data.collection.queue=records.prefix(4).map{$0.id.uuidString}
        } catch {check(false,"isolated silent fixtures \(error)");return}
        check(QuizLevel.allCases.map(\.seconds)==[10,5,2,0.5],"four clip lengths")
        check(SongQuiz.pool(m.library,level:.ten).count==4,"missing, hidden and duplicate names excluded")

        let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:580,height:345),
                          styleMask:.borderless,backing:.buffered,defer:false)
        panel.alphaValue=0
        panel.ignoresMouseEvents=true
        panel.isReleasedWhenClosed=false
        let host=NSHostingView(rootView:SongQuizPage(quiz:game).environmentObject(m)
            .foregroundColor(Lagoon.ink).buttonStyle(.plain).background(Color(0xeaf6f3)))
        host.sizingOptions=[]
        panel.contentView=host
        defer {
            game.finish(m)
            m.mix.pause()
            m.playing=false
            panel.contentView=nil
            panel.close()
        }
        await wait(0.18)
        check(!panel.isVisible && musicBox(panel,"quiz.start") != nil,"compact quiz opens offscreen")
        await snap(panel,"quiz-start",delay:0)
        let song=m.currentTrack.id
        m.togglePlay()
        await wait(0.18)
        check(m.playing && m.mix.output?.volume==0,"silent main transport primed")
        let previous=m.data.collection
        let log=m.data.listeningLog
        game.choose(.half,doubles:true)
        func prepare() async {
            game.next(m)
            for _ in 0..<40 {
                if !game.loading {break}
                await wait(0.05)
            }
        }
        await prepare()
        guard let first=game.round else {print(game.message,game.loading,m.opening,m.playing);check(false,"first round decoded");return}
        check(first.player==0 && first.clip.frameLength==22_050 && !m.playing,"half-second clip pauses main transport")
        check(first.options.count==4 && Set(first.options.map{TrackMatch.key($0.title)}).count==4 &&
              first.options.filter{$0.id==first.song.id}.count==1,"four unique choices with one answer")
        await wait(0.18)
        for index in 0..<4 {
            if let box=musicBox(panel,"quiz.answer.\(index)") {
                check(box.width>160 && box.minY>=0 && box.maxY<=346,"choice \(index) fits compact view")
            }
        }
        await snap(panel,"quiz-question",delay:0)
        game.replay(m)
        check(game.round?.clip === first.clip && game.audible,"replay reuses the same exact audio frames")
        await wait(1.0)
        check(!game.audible && !m.playing,"clip ends without advancing library")
        game.answer(first.song.id,in:m)
        game.answer(first.song.id,in:m)
        check(game.answered==1 && game.scores==[1,0] && game.best(m)==1,"first answer counted once")
        await wait(0.15)
        check(musicBox(panel,"quiz.next") != nil,"handoff control after reveal")
        await prepare()
        guard let second=game.round,let wrong=second.options.first(where:{$0.id != second.song.id}) else {
            check(false,"second question available");return
        }
        check(second.player==1 && second.song.id != first.song.id,"alternate player and fresh answer")
        game.answer(wrong.id,in:m)
        check(!game.audible && game.streak==[1,0],"wrong answer only resets the active player")
        await prepare()
        if let third=game.round {game.answer(third.song.id,in:m)}
        check(game.best(m)==2 && game.streak==[2,0],"separate streaks and local high score")
        let restored=(try? JSONEncoder().encode(m.data)).flatMap {try? JSONDecoder().decode(RoomState.self,from:$0)}
        check(restored?.quizBests?["0.5"]==2,"record survives round trip")
        game.finish(m)
        check(m.playing && m.currentTrack.id==song && m.data.collection==previous && m.data.listeningLog==log,
              "restore original song without adding history, queue or time")
        m.togglePlay()
        game.choose(.two,doubles:false)
        check(game.best(m)==0 && game.answered==0,"fresh single-player difficulty has its own record")
        game.next(m)
        game.finish(m)
        await wait(0.28)
        check(game.round==nil && !game.loading && !game.audible && !m.playing,"late decoder cannot restart after exit")
    }
}
