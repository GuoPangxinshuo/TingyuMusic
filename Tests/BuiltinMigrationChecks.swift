import Foundation

extension RoomTests {
    static func builtinMigrationChecks(_ app:Desk) {
        defer {done()}
        let fm=FileManager.default
        let profile=folder.appendingPathComponent("test-profile").resolvingSymlinksInPath()
        guard runQA,app.m.folder.resolvingSymlinksInPath().path==profile.path,
              !app.m.onlinePermitted,!app.m.playing else {
            check(false,"isolated idle migration test required")
            return
        }
        let dir=folder.appendingPathComponent("builtin-upgrade-"+UUID().uuidString)
        do {
            try fm.createDirectory(at:dir,withIntermediateDirectories:false)
            let file=dir.appendingPathComponent("Room.json")
            check(Mix.builtins.map(\.id)==["Alone"] &&
                  Mix.retiredIDs.allSatisfy{!fm.fileExists(atPath:asset($0+".m4a").path)},
                  "legacy slot stays stable, retired audio resources are absent")
            if !fm.fileExists(atPath:asset("Alone.m4a").path) {
                let clean=Home(folder:dir)
                check(clean.library.local.isEmpty && clean.library.rows["Alone"] == nil,
                      "public build omits the unavailable audio from the library")
            }
            var legacy=RoomState()
            legacy.version=2
            legacy.focus=Session(total:1500,left:1500,end:Date(timeIntervalSince1970:1600000000),title:"归档")
            legacy.autoPauseMusic=true
            legacy.masterMuted=true
            legacy.sounds=false
            let first=LocalRecord(id:UUID(),title:"海岸慢车",duration:60)
            let second=LocalRecord(id:UUID(),title:"月亮来信",duration:90)
            let a=first.id.uuidString,b=second.id.uuidString
            legacy.customMusic=[first,second]
            legacy.track=4
            legacy.savedSeconds=37.25
            let archived=LocalRecord(id:UUID(),title:"已移除",duration:30)
            var shelf=MusicShelf()
            shelf.lists=[AlbumList(id:"mine",name:"自选",ids:["Train",a,b,"Alone"])]
            shelf.likes=[a,"Train",b]
            shelf.queue=["Train",b,"Moon",a]
            shelf.shuffled=[a,"Moon",b]
            shelf.shuffle=true
            shelf.recent=["Moon",a,"Train",b]
            shelf.hidden=["Moon"]
            shelf.delays=["Train":0.5,b:1.25]
            shelf.links=["123":"Train","456":b]
            shelf.deleted=[
                DeletedSong(id:"Moon",positions:["mine":1],links:[],removed:Date()),
                DeletedSong(id:archived.id.uuidString,file:archived,positions:["mine":3],links:[],removed:Date())
            ]
            legacy.shelf=shelf
            legacy.passages=[SoundMark(id:UUID(),track:"Moon",start:1,end:nil,name:"旧标记"),
                             SoundMark(id:UUID(),track:b,start:2,end:nil,name:"保留")]
            var log=ListeningLog()
            let noon=DayKey.date("2026-01-02")!
            log.credit("Train",seconds:21,ending:noon)
            log.credit(b,seconds:9,ending:noon)
            legacy.listeningLog=log
            let raw=try JSONEncoder().encode(legacy)
            try raw.write(to:file)
            let m=Home(folder:dir)
            m.tick()
            check(m.data.focus?.end==legacy.focus?.end && m.data.journal.isEmpty && m.canRestore,"old timer stays dormant and does not change the journal")
            let actual=m.data.collection
            check(!m.corrupt && m.dirty && m.data.version==RoomState.currentVersion &&
                  m.data.track==2 && m.currentTrack.id==b && m.data.savedSeconds==37.25 &&
                  m.data.customMusic==legacy.customMusic,"schema 2 maps by import offset, preserving same-title user songs and seek")
            check(actual.likes==[a,b] && actual.recent==[a,b] && actual.queue==[b,a] &&
                  actual.shuffled==[a,b] && actual.lists.first?.ids==[a,b,"Alone"] &&
                  actual.delays==[b:1.25] && actual.links==["456":b],
                  "retired IDs leave favorites, recents, queue, shuffle, playlists and file links")
            check(actual.hidden.isEmpty && actual.deleted.count==1 && actual.deleted.first?.file==archived &&
                  actual.deleted.first?.positions["mine"]==1,"restore slots close around visible and deleted samples")
            let report=m.data.listeningLog?.summary(.all,now:noon)
            check(m.data.passages==legacy.passages && m.data.listeningLog==log &&
                  report?.seconds==30 && report?.songs.map(\.id)==[b],
                  "bookmarks and historic minutes survive, retired tracks do not rank")
            m.flush()
            let preserved=try Data(contentsOf:dir.appendingPathComponent("Room-before-2.2.json"))
            let reopened=Home(folder:dir)
            check(preserved==raw && !reopened.corrupt && !reopened.dirty && reopened.currentTrack.id==b &&
                  reopened.data.savedSeconds==37.25 && reopened.data.collection==actual,
                  "byte-exact prior room and idempotent second launch")
            var old=try RoomState.read(raw)
            old.track=3
            _=try reopened.restore(old)
            let restored=Home(folder:dir)
            check(restored.currentTrack.id==a && restored.data.track==1 && restored.data.savedSeconds==37.25 &&
                  restored.data.collection==actual && restored.data.listeningLog==log,
                  "restoring an older backup maps the first import exactly once")
            for removed in [1,2] {
                var sample=legacy
                sample.version=removed
                sample.track=removed
                sample.normalize()
                check(sample.record.id=="Alone" && sample.savedSeconds==nil,"removed selection resets old seek for schema \(removed)")
            }
            var alone=legacy
            alone.track=0
            alone.normalize()
            check(alone.record.id=="Alone" && alone.savedSeconds==37.25,"Alone keeps its own playback position")
            try raw.write(to:restored.backup)
            try Data("{".utf8).write(to:file)
            let fallback=Home(folder:dir)
            check(fallback.corrupt && fallback.data.track==2 && fallback.currentTrack.id==b &&
                  fallback.data.collection==actual,"automatic previous-file recovery migrates old indices too")
        } catch {check(false,"builtin migration failed: \(error)")}
    }
}
