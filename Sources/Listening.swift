import Foundation
import AppKit
import AVFoundation

enum MusicDialog:Equatable {
    case newList([String]),rename(String),deleteList(String),addTo([String]),addSongs(String)
    case deleteSongs([String]),edit(String),details(String),report,clearHistory,clearListening
    case importPanel,inventory,recycle([String]),artwork(String),lookup(String)
    var includesImportFeedback:Bool {
        switch self {
        case .report,.lookup,.importPanel:return true
        default:return false
        }
    }
}
struct ListenState {
    var page:ListenSection = .local
    var query=""
    var order:SongOrder = .manual
    var reverse=false
    var scope:SongScope = .all
    var marked=Set<String>()
    var dialog:MusicDialog?
    var location:String?
    var scroll:Int=0
    var search:Int=0
    var selecting=false
    var choosingScene=false
    var panorama=false
    var panoramaLyrics=true
    var showingPlayer=false {
        didSet { if !showingPlayer {choosingScene=false;panorama=false;panoramaLyrics=true} }
    }
    var studio=false {
        didSet { if studio {choosingScene=false;panorama=false;panoramaLyrics=true} }
    }
    var studioFromShelf=false
    var studioPage:StudioPage = .meter
    var songDetails=false
    var notesRevision=0
}
extension Home {
    var playlistRows:[SongLine] {
        library.lines(listening.page,query:listening.query,order:listening.order,reverse:listening.reverse,scope:listening.scope)
    }
    // The queue and locate actions can also leave the player. Commit one
    // destination so a previous wall or table is never mounted in between.
    private func presentMusicPage(_ ui:ListenState) {
        if lounge != nil { lounge = nil }
        if ui.showingPlayer && !listening.showingPlayer {activeRow?.park()}
        if panel == .music && (listening.showingPlayer != ui.showingPlayer || listening.studio != ui.studio) {
            changeMusicView(0.245){listening=ui}
        } else {listening=ui}
    }
    func go(_ section:ListenSection,locate:String?=nil) {
        songReturn=nil;wallBookmark=nil
        var ui=ListenState()
        ui.page=section
        ui.location=locate
        ui.scroll=listening.scroll &+ 1
        ui.search=listening.search
        ui.notesRevision=listening.notesRevision
        presentMusicPage(ui)
    }
    func scopeSongs(_ scope:SongScope) {
        var ui=listening
        ui.scope=scope;ui.location=nil;ui.scroll &+= 1;ui.marked=[];ui.selecting=false
        listening=ui
    }
    func searchWholeLibrary() {
        let query=listening.query
        go(.catalog)
        listening.query=query
        searchSongs()
    }
    func selectOrdering(_ kind:SongOrder) {
        var ui=listening
        ui.reverse=kind==ui.order && kind != .manual ? !ui.reverse:false
        ui.order=kind
        ui.location=nil;ui.scroll &+= 1
        listening=ui
    }
    func setDialog(_ request:MusicDialog?) {
        if request != nil && lounge != nil { lounge = nil }
        listening.dialog = request
    }
    var chosenSongs:[String] {playlistRows.compactMap{listening.marked.contains($0.id) ? $0.id:nil}}
    func showPlayer(_ value:Bool) {
        if value && library.rows[currentTrack.id]?.canPlay != true {return}
        if value && !listening.showingPlayer {rememberMusicPage()}
        var ui=listening
        ui.showingPlayer=value
        ui.studio=false
        if !value {ui.songDetails=false}
        ui.dialog=nil
        ui.marked=[];ui.selecting=false
        presentMusicPage(ui)
    }
    var studioBackToShelf:Bool {listening.studioFromShelf || library.rows[currentTrack.id]?.canPlay != true}
    func closeStudio() {showPlayer(!studioBackToShelf)}
    func showStudio(_ page:StudioPage = .meter) {
        guard page == .history || library.rows[currentTrack.id]?.canPlay==true,listening.dialog==nil else {return}
        if panel != .music {open(.music)}
        if !listening.showingPlayer {rememberMusicPage()}
        var ui=listening
        ui.showingPlayer=true
        if !ui.studio {ui.studioFromShelf = page == .history && !listening.showingPlayer}
        ui.studio=true;ui.studioPage=page
        ui.marked=[];ui.selecting=false
        presentMusicPage(ui)
    }
    func focusPlaying() {
        let id=currentTrack.id
        if playlistRows.contains(where:{$0.id==id}) {
            var ui=listening
            if ui.showingPlayer {ui.showingPlayer=false;ui.studio=false;ui.songDetails=false;ui.dialog=nil}
            ui.location=id;ui.scroll &+= 1
            presentMusicPage(ui)
        } else {go(.local,locate:id)}
    }
    private func recordPlay() {
        checkSongCapsules()
        let key=currentTrack.id
        guard data.collection.recent.first != key else {return}
        var state=data.collection
        state.recent.removeAll{$0==key}
        state.recent.insert(key,at:0)
        state.recent=Array(state.recent.prefix(200))
        data.collection=state
    }
    // A setting may be changed from the main player, keyboard or a restored
    // room. This callback runs in RoomState.didSet; defer any failure UI.
    func applySoundProfile() {
        let previous = mix.output
        guard mix.changeSound(data) else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.playing, self.mix.output?.isPlaying != true else { return }
                self.musicFailed()
            }
            return
        }
        if previous !== mix.output {
            listeningClock.sync(self)
            systemTransport.sync(self)
            schedulePhrase()
            planNextSong()
        } else {
            scheduleFade()
        }
    }

    // A single deadline follows the source clock. Recheck the identity, queue,
    // loop state and actual position after a seek, a device change or sleep.
    func scheduleFade() {
        fadeDeadline?.cancel()
        fadeDeadline = nil
        let length = data.extras.sound.fade
        guard length > 0, playing, !opening, !data.repeatOne, activePhrase == nil,
              let source = mix.output, source.isPlaying, mix.selected == currentTrack.id,
              let key = mix.nextSong.key, let index = library.offsets[key],
              data.library.indices.contains(index) else { return }
        let next = data.library[index]
        guard mix.nextSong.available(next, in:mix.media) else { return }
        let rate = max(0.5, playbackRate)
        let window = min(length, min(source.duration,next.seconds) * 0.4 / rate)
        let seconds = (source.duration - source.currentTime) / rate
        guard window > 0.08, seconds > 0.08 else { return }
        let event = DispatchWorkItem { [weak self, weak source] in
            guard let self = self, let player = source, player === self.mix.output,
                  player.isPlaying, self.playing, !self.opening, !self.data.repeatOne,
                  self.activePhrase == nil, self.mix.nextSong.key == key,
                  self.mix.nextSong.available(next,in:self.mix.media) else { return }
            self.fadeDeadline = nil
            let remaining = (player.duration - player.currentTime) / rate
            if remaining > window + 0.03 { self.scheduleFade(); return }
            let order = self.navigationOrder
            guard remaining > 0.08, let position = order.firstIndex(of:self.currentTrack.id),
                  order.count > 1, order[(position + 1) % order.count] == key,
                  let target = self.library.offsets[key], self.library.rows[key]?.canPlay == true else { return }
            var state = self.data
            state.savedSeconds = nil
            state.track = target
            guard self.mix.openDeck(state, overlap:remaining) else { return }
            self.clearPhrase()
            self.data = state
            self.playing = true
            self.recordPlay()
            self.mediaSync()
        }
        fadeDeadline = event
        DispatchQueue.main.asyncAfter(deadline:.now() + max(0, seconds - window), execute:event)
    }

    func togglePlay() {
        if opening {cancelOpening();return}
        if playing {
            mix.pause();playing=false;capturePosition()
        } else {
            guard !data.collection.hidden.contains(currentTrack.id), library.rows[currentTrack.id] != nil else {
                if let id=library.local.first {playID(id,queue:library.local,source:"local")}
                else {toast("音乐库里还没有可播放的歌")}
                return
            }
            if requestOpen(currentTrack.id) {return}
            playing=mix.play(data)
            if !playing {musicFailed()}
            else {
                recordPlay()
                if data.isMuted {toast("已静音 · 按 M 恢复声音")}
            }
        }
        mediaSync()
    }
    func musicFailed(){
        clearPhrase()
        playing=false;mix.reset();libraryIndex=nil
        toast("这首歌暂时不能播放，可以重新关联本地文件")
        mediaSync()
    }
    // Selecting in the legacy rack or from the status item uses the full local queue.
    func choose(_ i:Int) {
        let list=records
        guard list.indices.contains(i) else {return}
        let id=list[i].id
        if data.track == i {togglePlay();return}
        if library.rows[id]?.status == .missing {
            cancelOpening();mix.reset();playing=false;data.track=i;data.savedSeconds=nil;musicFailed();return
        }
        playID(id,queue:library.local,source:"local")
    }
    func beginPlayback(_ id:String,restart:Bool=false,start:Double?=nil)->Bool {
        guard let i=library.offsets[id],library.rows[id]?.canPlay==true else {return false}
        let change=i != data.track
        let rewind=restart && !change && mix.canRewind(data.record)
        if change || restart {
            if !rewind {mix.reset()}
            var next=data;next.track=i;next.savedSeconds=nil
            data=next
        }
        if !change && !restart && playing && start==nil {return true}
        var success:Bool
        if let start=start {
            success=mix.prepare(data) && mix.position(start,resume:true)
        } else {success=rewind ? mix.position(0,resume:true):mix.play(data)}
        if !success && rewind {mix.reset();success=mix.play(data)}
        playing=success
        if success {recordPlay();mediaSync()}
        return success
    }
    func playID(_ id:String,queue:[String]?=nil,source:String?=nil,restart:Bool=false,start:Double?=nil) {
        let index=library
        guard index.rows[id]?.canPlay==true else {
            if index.rows[id] != nil {setDialog(.details(id))}
            else {toast("未找到这首歌")}
            return
        }
        if id != currentTrack.id || restart || start != nil {clearPhrase()}
        cancelOpening()
        if let list=queue {
            var shelf=data.collection
            let ids=index.resolved(list).filter {index.rows[$0]?.canPlay==true}
            let different=ids != shelf.queue || source != shelf.queueSource
            shelf.queue=ids;shelf.queueSource=source
            if shelf.shuffle && (different || !shelf.shuffled.contains(id)) {
                shelf.shuffled=[id]+ids.filter{$0 != id}.shuffled()
            }
            if shelf != data.collection {data.collection=shelf}
        }
        if requestOpen(id,restart:restart) {
            if let start=start {seek(start)}
        } else if !beginPlayback(id,restart:restart,start:start) {musicFailed()}
    }
    func playLine(_ line:SongLine) {
        if line.status == .trash {restoreSong(line.id);return}
        if line.status == .protected {openNetEase(line.id);return}
        if !line.canPlay {setDialog(.details(line.id));return}
        if line.id==currentTrack.id && (playing || opening) {togglePlay();return}
        if listening.page == .queue && listening.query.isEmpty && listening.order == .manual {
            playID(line.id)
        } else {
            playID(line.id,queue:playlistRows.map(\.id),source:listening.page.key)
        }
    }
    func playGroup(_ random:Bool=false) {
        let songs=playlistRows.filter(\.canPlay).map(\.id)
        guard let head=random ? songs.randomElement():songs.first else {
            toast("当前列表里没有可在本机播放的歌曲");return
        }
        var next=data
        next.repeatOne=false
        next.collection.shuffle=random
        next.collection.shuffled=[]
        data=next
        playID(head,queue:songs,source:listening.page.key,restart:true)
    }
    var playOrder:[String] {
        let shelf=data.collection
        let ids=shelf.shuffle ? shelf.shuffled:shelf.queue
        let index=library
        let available=ids.filter{index.rows[$0]?.canPlay==true}
        return available.isEmpty ? index.local:available
    }
    func finishedTrack() {
        guard playing else {return}
        if restartPhraseAtEnd() {return}
        data.savedSeconds=nil
        if data.repeatOne {
            mix.output?.currentTime=0
            playing=mix.play(data)
            if !playing {musicFailed()} else {mediaSync()}
        } else {skip(1,automatic:true)}
    }
    func skip(_ direction:Int,automatic:Bool=false) {
        clearPhrase()
        cancelOpening()
        let order=navigationOrder
        guard !order.isEmpty else {playing=false;mix.reset();toast("还没有可播放的歌曲");mediaSync();return}
        let step=direction<0 ? -1:1
        let i=order.firstIndex(of:currentTrack.id) ?? (step==1 ? -1:0)
        playFollowing(order,after:i,step:step,remaining:order.count,automatic:automatic)
    }
    // Even an end just after a seek or queue edit can precede prefetch.
    // Keep cold FLAC opens off the UI thread. Resume the same finite search
    // after an unreadable item, unless the user has replaced the request.
    private func playFollowing(_ order:[String],after index:Int,step:Int,remaining:Int,automatic:Bool) {
        // Both a cold FLAC request and a warm handoff select the track
        // synchronously. Queue indices alone cannot resolve wrap or shuffle.
        let previous = selectingPreviousTrack
        selectingPreviousTrack = step < 0
        defer { selectingPreviousTrack = previous }
        var i=index,left=remaining
        while left>0 {
            i=(i+step+order.count)%order.count
            left-=1
            let fallback:(()->Void)?
            if automatic {
                fallback={ [weak self,i,left] in
                    guard let self=self else {return}
                    guard self.navigationOrder==order else {self.musicFailed();return}
                    self.playFollowing(order,after:i,step:step,remaining:left,automatic:true)
                }
            } else {fallback=nil}
            if requestOpen(order[i],restart:true,onFailure:fallback) {return}
            if beginPlayback(order[i],restart:true) {return}
        }
        musicFailed()
    }
    func setPlayMode(_ mode:Int) {
        clearPhrase()
        var next=data,shelf=next.collection
        next.repeatOne=mode==1
        shelf.shuffle=mode==2
        if shelf.shuffle {
            let id=currentTrack.id
            if shelf.queue.isEmpty {shelf.queue=library.local}
            shelf.shuffled=(shelf.queue.contains(id) ? [id]:[])+shelf.queue.filter{$0 != id}.shuffled()
        } else {shelf.shuffled=[]}
        next.collection=shelf;data=next
        toast(mode==2 ? "随机播放":(mode==1 ? "单曲循环":"列表循环"),seconds:1.25)
    }
    func toggleMode(){setPlayMode(data.repeatOne ? 2:(data.collection.shuffle ? 0:1))}
    func nextInQueue(_ ids:[String],immediately:Bool) {
        let index=library
        let items=ids.unique.filter{index.rows[$0]?.canPlay==true && $0 != currentTrack.id}
        guard !items.isEmpty else {toast("请选择其他可播放的歌曲");return}
        var shelf=data.collection
        let current=currentTrack.id
        func insert(_ input:[String])->[String] {
            var list=input.filter{!items.contains($0)}
            if !list.contains(current),index.rows[current]?.canPlay==true {list.insert(current,at:0)}
            let pos=immediately ? min(list.count,(list.firstIndex(of:current) ?? -1)+1):list.count
            list.insert(contentsOf:items,at:pos)
            return list.unique
        }
        shelf.queue=insert(shelf.queue.isEmpty ? index.local:shelf.queue)
        if shelf.shuffle {shelf.shuffled=insert(shelf.shuffled)}
        shelf.queueSource=nil
        var next=data
        if immediately {next.repeatOne=false}
        next.collection=shelf;data=next
        toast(immediately ? "已设为下一首":"已放到队尾")
    }
    func removeFromQueue(_ ids:[String]) {
        var shelf=data.collection
        let excluded=Set(ids.filter{$0 != currentTrack.id})
        shelf.queue=(shelf.queue.isEmpty ? library.local:shelf.queue).filter{!excluded.contains($0)}
        shelf.shuffled.removeAll{excluded.contains($0)}
        shelf.queueSource=nil;data.collection=shelf
        clearSelection()
        if ids.contains(currentTrack.id) {toast("保留了当前播放的歌曲")}
    }
    var permitsReorder:Bool {canArrangeSongs && !listening.selecting}
    var canArrangeSongs:Bool {
        switch listening.page {
        case .list,.likes,.queue:return listening.query.isEmpty && listening.order == .manual && listening.scope == .all
        default:return false
        }
    }
    func clearSelection(){
        listening.marked=[]
        listening.selecting=false
    }
    func toggleLike(_ key:String) {
        let index=library
        guard index.rows[key] != nil else {return}
        var shelf=data.collection
        if index.liked.contains(key) {shelf.likes.removeAll{index.resolve($0)==key}}
        else {shelf.likes.insert(key,at:0)}
        data.collection=shelf
    }
}
