import SwiftUI
import AVFoundation

// Kept solely to round-trip earlier Room.json versions. No runtime uses
// these records to schedule sessions, grant rewards or start ambient audio.
enum Hour: String, Codable {
    case auto = "随时间", dawn = "晨曦", day = "晴昼", dusk = "晚霞", night = "月夜"
}
enum Weather: String, Codable {
    case calm = "微风", petal = "落樱", rain = "听雨", snow = "初雪"
}
enum Coat:String, Codable, CaseIterable {
    case orange = "橘白", silver = "银灰", cocoa = "可可", night = "墨黑"
}
struct StudyLog:Identifiable,Codable {
    var id = UUID()
    let end:Date
    let minutes:Int
    let title:String
}
struct SavedLook:Codable {
    var phase:Hour
    var weather:Weather
    var lamp:Bool
    var atmosphere:Double
    var waves:Double
    var strength:Double
    var decorations:Set<Trinket>
    var color:Coat
}
struct LegacyPostcardLook:Equatable,Codable {
    var phase:Hour
    var lit:Bool
    var items:Set<Trinket>
    var weather:Weather
    var festival:Bool
    var density:Double
    var coat:Coat
    var dateNumber:Int?
    var gifts:Int?
    var tint:Int?
}
struct RoomCard:Codable,Equatable {
    var look:LegacyPostcardLook
    var moment:Double
    var pet:Double
    var bell:Double
    var playing:Bool
    var caption = ""
    var valid:Bool {
        look.phase != .auto && (0.15...1).contains(look.density) &&
        (0...10).contains(pet) && (0...10).contains(bell) &&
        (0...1_000_000_000).contains(moment) && caption.count<=24
    }
}
enum Panel: String { case music = "音乐库", settings = "播放设置" }
enum Trinket: String, CaseIterable, Codable {
    case rug = "海盐软垫", plant = "仙人掌", bow = "铃铛领结", lights = "星星灯串", duck = "小黄鸭", hat = "草莓睡帽"
    case whale = "小鲸吊饰", boat = "远航帆船", headphones = "蓝莓耳机", tank = "金鱼缸", yarn = "毛线球", calendar = "翻页日历"
}
struct Assignment: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var finished = false
    var rewarded = false
    var date: String?
}
struct Entry: Codable {
    var note = ""
    var mood = ""
    var minutes = 0
    var sessions = 0
    var log: [StudyLog]?
    var card:RoomCard?
}
struct Session: Codable {
    var total: Int
    var left: Int
    var end: Date?
    var title: String
    var linkedTask: UUID?
    var isBreak: Bool?
}
struct RoomState: Codable {
    static let currentVersion = 3
    var version = RoomState.currentVersion
    var name = "橘子"
    var phase = Hour.auto
    var weather = Weather.calm
    var lamp = true
    var coins = 12
    var purchased = Set<Trinket>()
    var placed = Set<Trinket>()
    var tasks = [Assignment]()
    var journal = [String:Entry]()
    var focus: Session?
    var duration = 25
    var track = 0
    var repeatOne = false
    var volume = 0.32
    var ambience = 0.32
    var sounds = true
    var low = false
    var birthday = ""  // month-day only
    var created = Date()
    var firstPet: String?
    // Keep additive fields optional so that a 1.0 save always decodes.
    var color: Coat?
    var oceanVolume: Double?
    var weatherStrength: Double?
    var customMusic: [LocalRecord]?
    var newSongIDs:[String]?
    var shelf:MusicShelf?
    var collection:MusicShelf {
        get {shelf ?? MusicShelf()}
        set {shelf=newValue}
    }
    var savedSeconds: Double?
    var autoPauseMusic: Bool?
    var passages: [SoundMark]?
    var listeningLog: ListeningLog?
    var afterHours: AfterHours?
    var quizBests: [String:Int]?
    var songCapsules: [SongCapsule]?
    var doNotTrack: Bool?
    var onlineMatch: Bool?
    var lyricLight: Bool?
    var scenery: SceneryStyle?
    var coverWall: Bool?
    var coverRow: Bool?
    var masterMuted: Bool?
    var isMuted:Bool {masterMuted == true}
    var dailyGoal: Int?
    var favoriteSky: SavedLook?
    var friendX: Double?
    var friendY: Double?
    var defaultCoat:Coat {color ?? .orange}
    var library:[Tune] {
        Mix.builtins + (customMusic ?? []).map { $0.tune }
    }
    var record:Tune {
        if Mix.builtins.indices.contains(track) {return Mix.builtins[track]}
        let i=track-Mix.builtins.count
        if let items=customMusic,items.indices.contains(i) {return items[i].tune}
        return Mix.builtins[0]
    }
    mutating func normalize(){
        migrateBuiltinTracks()
        afterHours?.normalize()
        track = library.indices.contains(track) ? track:0
        volume = min(1,max(0,volume))
    }
}
enum DayKey {
    static var calendar: Calendar {
        var result = Calendar(identifier:.gregorian)
        result.timeZone = TimeZone.current
        return result
    }
    static func date(_ text:String)->Date? {
        guard text.utf8.count == 10 else {return nil}
        let components = text.split(separator:"-").compactMap {Int($0)}
        guard components.count==3, (1...9999).contains(components[0]),
              (1...12).contains(components[1]),(1...31).contains(components[2]),
              let d=calendar.date(from:DateComponents(year:components[0],month:components[1],day:components[2],hour:12)),
              key(d)==text else { return nil }
        return d
    }
    static func key(_ time:Date = Date()) -> String {
        let parts = calendar.dateComponents([.year,.month,.day], from:time)
        return String(format:"%04d-%02d-%02d",parts.year!,parts.month!,parts.day!)
    }
    static func label(_ time:Date = Date()) -> String {
        let c = Calendar.current
        let index = c.component(.weekday, from:time)-1
        return "\(c.component(.month,from:time))月\(c.component(.day,from:time))日  周\(["日","一","二","三","四","五","六"][index])"
    }
    static func clock(_ time:Date) -> String {
        let c = Calendar.current
        return String(format:"%02d:%02d",c.component(.hour,from:time),c.component(.minute,from:time))
    }
    static func timer(_ seconds:Int) -> String {
        String(format:"%02d:%02d", seconds / 60, seconds % 60)
    }
}

#if TEST_ROOM
let runQA = CommandLine.arguments.contains("--check")
#else
let runQA = false
#endif
let saves:URL = {
    if runQA {
        let base = ProcessInfo.processInfo.environment["ROOM_QA"] ?? FileManager.default.temporaryDirectory.appendingPathComponent("AfterSchool-Tests-"+UUID().uuidString).path
        return URL(fileURLWithPath:base).appendingPathComponent("test-profile")
    }
    return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("AfterSchool",isDirectory:true)
}()
func asset(_ file:String) -> URL { Bundle.main.resourceURL!.appendingPathComponent(file) }

final class Home: ObservableObject {
    @Published var data = RoomState() {
        didSet {
            if loaded {
                if data.customMusic != oldValue.customMusic {libraryIndex=nil}
                else if data.shelf != oldValue.shelf,libraryIndex?.refreshMembership(data.collection) != true {libraryIndex=nil}
                if data.track != oldValue.track || data.customMusic != oldValue.customMusic || data.shelf != oldValue.shelf {
                    if let phrase=phrase,phrase.track != currentTrack.id || data.collection.hidden.contains(phrase.track) {
                        clearPhrase()
                    }
                    systemTransport.sync(self)
                }
                if data.track != oldValue.track || data.customMusic != oldValue.customMusic ||
                    data.isMuted != oldValue.isMuted || (data.volume>0) != (oldValue.volume>0) ||
                    data.doNotTrack != oldValue.doNotTrack {
                    listeningClock.sync(self)
                }
                if playing && (data.customMusic != oldValue.customMusic || data.repeatOne != oldValue.repeatOne ||
                    data.shelf?.queue != oldValue.shelf?.queue || data.shelf?.shuffle != oldValue.shelf?.shuffle ||
                    data.shelf?.shuffled != oldValue.shelf?.shuffled || data.shelf?.hidden != oldValue.shelf?.hidden) {
                    planNextSong()
                }
                if data.volume != oldValue.volume {mix.updateMusicVolume(data)}
                if data.extras.sound != oldValue.extras.sound {applySoundProfile()}
                if data.track != oldValue.track && data.extras.autoScene {
                    sceneTurn=(sceneTurn+1)%Landscape.rotation.count
                }
                if data.afterHours != oldValue.afterHours || data.scenery != oldValue.scenery ||
                    data.low != oldValue.low || data.track != oldValue.track {
                    desktopSync()
                }
                dirty = true; scheduleSave()
            }
        }
    }
    var libraryIndex:MusicIndex?
    var missingShelfOnOpen=false
    var library:MusicIndex {
        if let result=libraryIndex {return result}
        let result=MusicIndex(data,media:mix.media)
        libraryIndex=result
        return result
    }
    @Published var listening = ListenState()
    @Published var lounge:LoungePage?
    @Published var capsuleReminder:UUID?
    @Published var capsuleReading:UUID?
    var remindedCapsules=Set<UUID>()
    let capsuleDraft=CapsuleDraft()
    @Published var homeStyle: HomeStyle = HomeStyle.initial {
        didSet { if !runQA { UserDefaults.standard.set(homeStyle.rawValue, forKey: "home.scenery") } }
    }
    @Published var directoryVisible = !runQA && !UserDefaults.standard.bool(forKey: "sidebar.collapsed") {
        didSet { if !runQA { UserDefaults.standard.set(!directoryVisible, forKey: "sidebar.collapsed") } }
    }
    var sidebarPresented: Bool { directoryVisible && !hidden && !immersiveRequested }
    let directorySearch = DirectorySearch()
    let homeSearch = HomeSongSearch()
    @Published var homeCollection: HomeCollection = .recent
    #if TEST_ROOM
    var qaArtistProfile:ArtistProfile?
    #endif
    var artistFromHome=false
    @Published var artistName=""
    @Published var artistFocus=0
    var directoryQuery: String {
        get { directorySearch.query }
        set { directorySearch.query = newValue }
    }
    @Published var coverTone:AlbumLight?
    var sceneTurn=0
    var fadeDeadline:DispatchWorkItem?
    var desktopSync:()->Void = {}
    var selectingPreviousTrack = false
    // Full-screen presentation is local to this window, never part of Room.json.
    @Published var immersiveRequested=false {didSet {desktopSync()}}
    @Published var fullControls=false
    var toggleLandscape:(()->Void)?
    var endLandscape:(()->Void)?
    // One in-memory return point. The table can be released under the player.
    weak var activeSongs:SongTable.Adapter?
    var songReturn:SongReturn?
    weak var activeWall:AlbumCanvas?
    weak var activeRow:CoverStripView?
    var wallBookmark:WallBookmark?
    var importJob:Task<Void,Never>?
    @Published var importSummary=BatchReport()
    @Published var matchingID:String?
    var onlineQueue=[OnlineRequest]()
    var onlineTask:Task<Void,Never>?
    var onlineGeneration=0
    var onlineCatalog=OnlineCatalog()
    // Automated UI checks use no network unless a dedicated fixture opts in.
    var onlinePermitted = !runQA
    @Published var artworkVersions=[String:Int]()
    var currentMusicTask:Task<Void,Never>?
    private var loaded = false
    var now = Date() {
        willSet {
            if surfaceVisible && ((!immersiveMusic || fullControls) ||
                !Calendar.current.isDate(now,equalTo:newValue,toGranularity:.minute)) {
                objectWillChange.send()
            }
        }
    }
    // Render budget is transient. Never overwrite a user's motion or video setting
    // when the battery saver, thermal state, or window visibility changes.
    @Published var visualPower = VisualPower.current {didSet {desktopSync()}}
    @Published var surfaceVisible = true {
        didSet {
            guard surfaceVisible != oldValue, runningClock else {return}
            if surfaceVisible {tick()}
            scheduleClock(force:true)
        }
    }
    var quietGraphics:Bool {data.low || visualPower.constrained}
    var liveGraphics:Bool {surfaceVisible && panel == .music && lounge == nil && listening.dialog == nil}
    var visualRate:Double {liveGraphics && playing && !opening ? playbackRate:0}
    @Published var panel: Panel? { didSet {scheduleClock()} }
    @Published var notice = ""
    @Published var volumeVisible=false
    var volumeDismiss:DispatchWorkItem?
    var lastVolumeRepeat:TimeInterval=0
    let systemTransport = SystemTransport()
    let listeningClock = ListeningClock()
    @Published var playbackRate:Double=1
    @Published var seekRevision=0
    @Published var phrase:SongPhrase?
    var phraseDeadline:DispatchWorkItem?
    @Published var removedMark:(SoundMark,Int)?
    @Published var openingSong:String? {didSet{listeningClock.sync(self);systemTransport.sync(self)}}
    var preparationPending=false
    @Published var playing = false { didSet {listeningClock.sync(self);scheduleClock();planNextSong();schedulePhrase();systemTransport.sync(self)} }
    @Published var importing = false
    @Published var savingPhoto = false
    @Published var importText = ""
    @Published var hoverPlaylist:String?
    @Published var settingsPage = 0
    @Published var musicDeadline:Date? { didSet {scheduleMusicPause()} }
    #if TEST_ROOM
    @Published var qaBackgroundOnly=false
    #endif
    var openingVersion:Int?
    var records:[Tune] {data.library}
    var currentTrack:Tune {data.record}
    func selectLocalTrackIfNeeded() {
        guard currentTrack.localID == nil, currentTrack.audioURL(in:mix.media) == nil,
              let id=library.local.first, let index=library.offsets[id] else {return}
        data.track=index
        data.savedSeconds=nil
    }
    @Published var hidden = false { didSet {chrome()} }
    var bringBack:()->Void = {}
    var chrome:()->Void = {}
    @Published var pinned = false
    @Published var error = ""
    @Published var parentSize = CGSize(width:1120,height:700)
    var timer: Timer?
    private var runningClock = false
    private var frequent = false
    private var pauseTimer:Timer?
    private var awakeObserver:NSObjectProtocol?
    private var sleepObserver:NSObjectProtocol?
    var dirty = false
    var corrupt = false
    var nextSave: DispatchWorkItem?
    private let encodeQueue = DispatchQueue(label:"studio.afterclass.encode",qos:.utility)
    private var revision:UInt64 = 0
    var noticeTask: DispatchWorkItem?
    let folder:URL
    let mix:Mix
    weak var scene:NSView?
    var iconUpdate: () -> Void = {}
    var mediaSync: () -> Void = {}
    var savedFile:URL { folder.appendingPathComponent("Room.json") }
    var backup:URL { folder.appendingPathComponent("Room.previous.json") }
    init(folder:URL = saves) {
        self.folder = folder
        self.mix = Mix(folder:folder)
        if FileManager.default.fileExists(atPath:savedFile.path) {
            do { data = try RoomState.read(Data(contentsOf:savedFile)) }
            catch {
                corrupt = true
                if let raw = try? Data(contentsOf:backup), let previous = try? RoomState.read(raw) {
                    data = previous
                    self.error = "已从备份恢复音乐库，异常存档已保留。"
                } else {self.error = "存档无法读取，已保留原文件。"}
            }
        }
        openingVersion = data.version
        if data.migrateBuiltinTracks() && !corrupt { dirty=true }
        missingShelfOnOpen = data.shelf==nil && FileManager.default.fileExists(atPath:savedFile.path)
        if data.shelf==nil && !corrupt {
            let collectionFile=mix.media.appendingPathComponent("Library.json")
            if let bytes=try? Data(contentsOf:collectionFile),
               let seed=try? JSONDecoder().decode(RecordCollection.self,from:bytes),seed.valid {
                var records=data.customMusic ?? []
                let existing=Set(records.map(\.id))
                records+=seed.records.filter{ !existing.contains($0.id) }
                data.customMusic=records
                data.shelf=seed.shelf
                data.shelf?.removeRetiredTracks()
                dirty=true
            }
        }
        data.normalize()
        selectLocalTrackIfNeeded()
        mix.advance = { [weak self] in self?.finishedTrack() }
        mix.failed = { [weak self] in self?.musicFailed() }
        mix.replaced = { [weak self] in
            guard let self=self else {return}
            self.listeningClock.sync(self);self.schedulePhrase();self.scheduleFade();self.systemTransport.sync(self)
        }
        loaded = true
    }
    func launch() {
        if dirty {flush()}
        mix.refresh(data)
        mix.preloadIfNeeded(data)
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main){[weak self] _ in
            guard let self=self else {return}
            self.listeningClock.sleep(self);self.flush()
        }
        awakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main){[weak self] _ in
            guard let self=self else {return}
            self.listeningClock.wake(self);self.tick();self.scheduleClock(force:true);self.schedulePhrase();self.scheduleFade()
        }
        runningClock = true
        tick()
        scheduleClock()
        if !error.isEmpty {toast(error,seconds:6)}
    }
    deinit {
        onlineTask?.cancel()
        pauseTimer?.invalidate()
        phraseDeadline?.cancel()
        if let o = sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        if let o = awakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        timer?.invalidate()
    }
    // A hidden player has no progress labels to update. ListeningClock
    // handles background accounting independently of this display timer.
    private var displaysProgress:Bool {surfaceVisible && panel == .music && playing}
    private func scheduleClock(force:Bool = false) {
        guard runningClock else {return}
        guard surfaceVisible else {
            timer?.invalidate()
            timer=nil
            return
        }
        let fast=displaysProgress
        guard force || fast != frequent || timer == nil else {return}
        timer?.invalidate()
        frequent=fast
        let date=Date()
        let nextMinute=60-date.timeIntervalSince1970.truncatingRemainder(dividingBy:60)
        let pulse=Timer(fire:date.addingTimeInterval(fast ? 1:nextMinute+0.02),
                        interval:fast ? 1:60,repeats:true){[weak self] _ in self?.tick()}
        pulse.tolerance=fast ? 0.08:0.3
        RunLoop.main.add(pulse,forMode:.common)
        timer=pulse
    }
    // The sleep timer is local to this launch. A single alarm also works
    // when the window is hidden, without a once-per-second background tick.
    private func scheduleMusicPause() {
        pauseTimer?.invalidate()
        pauseTimer=nil
        guard let deadline=musicDeadline else {return}
        let task=Timer(fire:deadline,interval:0,repeats:false){[weak self] _ in
            guard let self=self,self.musicDeadline==deadline else {return}
            self.tick()
            if self.musicDeadline==deadline {self.scheduleMusicPause()}
        }
        pauseTimer=task
        RunLoop.main.add(task,forMode:.common)
    }
    func tick(_ date:Date = Date()) {
        if playing {listeningClock.sync(self)}
        if let end=musicDeadline,date>=end {
            musicDeadline=nil
            if playing || opening {togglePlay()}
            toast("已定时暂停音乐")
        }
        if displaysProgress || !Calendar.current.isDate(now,equalTo:date,toGranularity:.minute) {
            now=date
            iconUpdate()
        }
    }
    func scheduleSave() {
        revision &+= 1
        let expected = revision
        nextSave?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self,self.dirty,self.revision==expected else {return}
            let snapshot = self.data
            // Coalesce typing. Encoding large journals off the main thread
            // keeps keyboard input responsive. Only the current revision may
            // reach disk, even if editing resumes during encoding.
            self.encodeQueue.async { [weak self] in
                let encoded = try? JSONEncoder().encode(snapshot)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self,self.dirty,self.revision==expected else {return}
                    self.commit(encoded)
                }
            }
        }
        nextSave = item
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35, execute:item)
    }
    func flush() {
        listeningClock.persist(self)
        guard dirty else {return}
        nextSave?.cancel()
        revision &+= 1
        commit(try? JSONEncoder().encode(data))
    }
    private func commit(_ encoded:Data?) {
        do {
            guard let raw = encoded else { throw SaveProblem.invalid }
            let fm = FileManager.default
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            if corrupt && fm.fileExists(atPath:savedFile.path) {
                try fm.copyItem(at:savedFile,to:folder.appendingPathComponent("Room-\(UUID().uuidString).json"))
                corrupt = false
            } else if let previous = try? Data(contentsOf:savedFile) {
                if missingShelfOnOpen {
                    let safe=folder.appendingPathComponent("Room-before-1.2.json")
                    if !fm.fileExists(atPath:safe.path) {try previous.write(to:safe,options:.atomic)}
                    missingShelfOnOpen=false
                }
                if openingVersion == 2 {
                    let v2 = folder.appendingPathComponent("Room-before-2.2.json")
                    if !fm.fileExists(atPath:v2.path) {try previous.write(to:v2,options:.atomic)}
                    openingVersion = nil
                }
                if openingVersion == 1 {
                    let v1 = folder.appendingPathComponent("Room-before-1.1.json")
                    if !fm.fileExists(atPath:v1.path) {try previous.write(to:v1,options:.atomic)}
                    openingVersion = nil
                }
                try previous.write(to:backup,options:.atomic)
            }
            try raw.write(to:savedFile,options:.atomic)
            dirty = false
            if !error.isEmpty {error = ""}
        } catch { self.error = "未能保存，请检查磁盘空间和文件权限。"; toast(self.error, seconds:6) }
    }
    func closePanel() {
        if panel == .music && listening.dialog != nil {listening.dialog=nil;return}
        open(nil)
    }
    func open(_ next:Panel?) {
        if lounge != nil {lounge=nil}
        if panel == .music && next != .music {
            rememberMusicPage()
            hoverPlaylist=nil
            var ui=listening
            ui.dialog=nil;ui.marked=[];ui.selecting=false;ui.showingPlayer=false;ui.studio=false;ui.songDetails=false
            listening=ui
        }
        if next == .music && panel != .music {libraryIndex=nil}
        if next != nil {hidden = false}
        // AppKit may suspend the animation clock for a background window.
        // In that case an animated sheet can stay transparent and miss input.
        // Only transition in a visible, focused window with motion enabled.
        if panel == .music || next == .music {
            changeMusicView(0.21){panel=next}
        } else if let window=scene?.window,window.isKeyWindow,window.occlusionState.contains(.visible),
           !window.inLiveResize,!quietGraphics,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            withAnimation(.easeOut(duration:0.16)) {panel=next}
        } else {panel=next}
    }
    func toast(_ text:String,seconds:Double = 2.1) {
        noticeTask?.cancel()
        withAnimation(.easeOut(duration:0.18)) { notice = text }
        let item = DispatchWorkItem { [weak self] in withAnimation(.easeOut(duration:0.24)){ self?.notice = "" } }
        noticeTask = item
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds,execute:item)
    }
}
