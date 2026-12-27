import AppKit

extension RoomTests {
    static func coverChecks(_ app:Desk) async {
        defer {done()}
        let m=app.m,w=app.win!
        let expected=folder.appendingPathComponent("test-profile").resolvingSymlinksInPath()
        guard runQA,m.folder.resolvingSymlinksInPath().path==expected.path,
              let root=ProcessInfo.processInfo.environment["ROOM_QA"],
              FileManager.default.homeDirectoryForCurrentUser.path==root+"/home",
              !m.onlinePermitted,w.ignoresMouseEvents,w.alphaValue==0,!m.playing else {
            check(false,"isolated idle cover test required")
            return
        }
        guard let id=Mix.builtins.first?.id,let index=m.library.offsets[id],
              m.library.rows[id]?.status == .system,let file=m.notesFor(id).attachedCover,
              SongNotes.regular(file,SongNotes.pictureLimit) else {
            check(false,"missing built-in cover fixture")
            return
        }
        // A fresh cache key prevents a previous home or player thumbnail from masking a skipped read.
        var cold=SongNotes(id:id,cloudID:nil,source:nil,media:m.mix.media)
        cold.artworkVersion = -1
        let cell=TrackCell()
        check(cold.cachedRowArt==nil && cold.localAudio==nil,"cold row without audio URL or catalog ID")
        cell.displayCover(cold)
        for _ in 0..<25 where cell.artwork==nil {await wait(0.06)}
        check(cell.artwork != nil,"list loads the attached JPEG without a warm cache")

        m.directoryVisible=true
        m.hidden=false
        m.data.track=index
        m.visit(.wall)
        m.go(.local,locate:id)
        func onWall()->Bool {
            guard let wall=m.activeWall,let center=wall.middle,let tile=wall.tiles[center] else {return false}
            return tile.song.id==id && tile.hasArtworkForTest
        }
        for _ in 0..<35 where !onWall() {await wait(0.08)}
        check(onWall(),"wall center loads built-in artwork instead of placeholder")
        check(m.activeWall?.reflectedSong==id && m.currentTrack.id==id,"wall and transport use the same track")
        await snap(w,"wall",delay:0.65)
        m.showLayout(.row)
        for _ in 0..<35 where m.activeRow?.centerHasArtworkForTest != true {await wait(0.08)}
        check(m.activeRow?.centerID==id && m.activeRow?.centerHasArtworkForTest==true,"horizontal strip shows the same built-in cover")
        await snap(w,"strip",delay:0.32)
        m.showLayout(.list)
        m.go(.local,locate:id)
        await wait(0.55)
        if let t=findTable(w.contentView!),let i=t.events?.lines.firstIndex(where:{$0.id==id}) {
            let shown=rowCell(w,i)
            check(shown?.item?.id==id && shown?.artwork != nil,"visible song row has cover")
        } else {check(false,"song row not found")}
        check(!m.playing && !m.opening,"no playback needed")
    }
}
