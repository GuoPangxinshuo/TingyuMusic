import AppKit
import SwiftUI

#if TEST_ROOM
// Isolated checks should never receive a real click or become the key window.
private final class DeskWindow:NSWindow {
    static let isolated=runQA && ProcessInfo.processInfo.environment["CHECK_GLASS"] != nil
    override var canBecomeKey:Bool {!Self.isolated && super.canBecomeKey}
    override var canBecomeMain:Bool {!Self.isolated && super.canBecomeMain}
}
#else
private typealias DeskWindow=NSWindow
#endif

final class RoomHost: NSHostingView<RoomUI> {
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
}

// The app menu, Dock and status item dispatch the same player actions.
private enum PlayerCommand: Int {
    case play=1, next, scenery, pin
    case previous=7, showWindow, settings, home
    case importSongs=13, list, row, shortcuts, mute, search, newList, importFolder
    case like, player, searchAll, queue, shelf, wall, spectrum, saveMoment, loop
    case resetSpeed, lyrics, saved, history, background
    case radio=40, calendar, sound, desktop
    case quiz=51, map, capsule
    case island=45, captions, passClicks, wallpaper, cinema, sidebar
}

final class Desk: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let appName="听屿音乐"
    var win:NSWindow!
    var bar:NSStatusItem?
    private var keys:Any?
    private var screenObserver:Any?
    private var userClosedMainWindow=false

    let m=Home()
    let desktopPlayer=DesktopPlayer()
    let songWallpaper=SongWallpaper()
    let listeningScreen=ListeningScreen()
    let windowActivity=WindowActivity()

    func applicationDidFinishLaunching(_ notification:Notification) {
        let screen=NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1440,height:900)
        let width=floor(min(1280,screen.width*0.88,screen.height*0.90*1.6)/8)*8
        let w=DeskWindow(contentRect:NSRect(x:0,y:0,width:width,height:width/1.6),
                         styleMask:[.titled,.miniaturizable,.closable,.resizable,.fullSizeContentView],
                         backing:.buffered,defer:false)
        win=w
        w.title=appName
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent=true
        w.isMovableByWindowBackground=false
        w.isReleasedWhenClosed=false
        w.isRestorable=false
        w.backgroundColor=NSColor(calibratedRed:0.04,green:0.13,blue:0.17,alpha:1)
        w.appearance=NSAppearance(named:.darkAqua)
        w.collectionBehavior=[.fullScreenPrimary]
        w.delegate=self
        listeningScreen.connect(w,m)
        w.tabbingMode = .disallowed
        let host=RoomHost(rootView:RoomUI(m:m))
        host.sizingOptions=[]
        m.scene=host
        w.contentView=host
        w.contentAspectRatio=NSSize(width:8,height:5)
        w.contentMinSize=CGSize(width:840,height:525)
        w.center()
        if !runQA {w.setFrameAutosaveName("AfterSchool.primary")}
        makeMenus()

        m.bringBack={ [weak self] in self?.front() }
        m.chrome={ [weak self] in
            guard let self=self else {return}
            for button in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton] {
                self.win.standardWindowButton(button)?.isHidden=self.m.hidden
            }
        }
        m.iconUpdate={ [weak self] in self?.updateIcon() }
        m.desktopSync={ [weak self] in
            guard let self=self else {return}
            self.desktopPlayer.sync(self.m)
            self.songWallpaper.sync(self.m,screen:self.win.screen,roomVisible:false)
        }
        m.mediaSync={ [weak self] in
            self?.updateIcon()
            self?.m.desktopSync()
        }
        m.launch()
        updateIcon()
        #if TEST_ROOM
        if runQA {
            w.ignoresMouseEvents=true
            w.collectionBehavior=[.ignoresCycle,.transient]
            w.isExcludedFromWindowsMenu=true
            w.alphaValue=0
            w.orderBack(nil)
        }
        #endif
        if !runQA {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps:true)
        }
        windowActivity.connect(w,m)
        m.desktopSync()
        if !runQA && m.error.isEmpty && !FileManager.default.fileExists(atPath:m.savedFile.path) {
            m.dirty=true
            m.flush()
        }
        keys=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            self?.handleKey(event) == true ? nil:event
        }
        screenObserver=NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,
                                                               object:nil,queue:.main) { [weak self] _ in
            self?.m.desktopSync()
        }
        #if TEST_ROOM
        if runQA {Task { @MainActor in await RoomTests.wait(0.85);await RoomTests.run(self) }}
        #endif
    }

    private func handleKey(_ event:NSEvent)->Bool {
        guard event.window === win,win.attachedSheet == nil,
              event.modifierFlags.intersection([.command,.control,.option]).isEmpty else {return false}
        let responder=win.firstResponder
        if m.panel == nil,m.lounge == nil,!m.hidden,m.homeSearch.editing,
           let editor=responder as? NSTextView,!editor.hasMarkedText(),
           m.homeSearch.handle(event,in:m) {return true}
        if event.keyCode == 53 {
            if let editor=responder as? NSTextView,editor.hasMarkedText() {return false}
            if m.sidebarPresented && m.directorySearch.isSearching && m.listening.dialog==nil {
                m.directorySearch.endSearch()
                win.makeFirstResponder(nil)
                return true
            }
            if let table=responder as? SongsView,table.cancelDrag() {return true}
            if event.isARepeat {return true}
            if m.listening.dialog != nil {m.returnFromMusic()}
            else if m.immersiveMusic {listeningScreen.toggle()}
            else if m.hidden {m.hidden=false}
            else if m.lounge == .artist {m.closeLounge()}
            else if m.panel == nil && m.lounge == nil && m.homeCollection == .allNew {m.homeCollection = .inbox}
            else if win.styleMask.contains(.fullScreen) && !(responder is NSTextView) {win.toggleFullScreen(nil)}
            else if m.sidebarPresented && m.directoryAvailable {m.closeDirectory()}
            else if m.lounge != nil {m.closeLounge()}
            else if m.panel == .music {m.returnFromMusic()}
            else if m.panel != nil {m.open(nil)}
            else {return false}
            return true
        }
        guard !(responder is NSTextView),m.listening.dialog == nil,
              m.panel == nil || m.panel == .music else {return false}
        // The scene picker and both cover browsers get directional keys first.
        if m.lounge == nil,!(responder is NSSlider),m.sceneryKey(event) || m.wallKey(event) {return true}
        if m.handleVolumeKey(event,in:win) {return true}
        switch event.keyCode {
        case 123,124:
            guard !event.modifierFlags.contains(.shift),!(responder is NSSlider) else {return false}
            if !event.isARepeat {m.skip(event.keyCode == 123 ? -1:1)}
        case 46:
            if !event.isARepeat {m.toggleMute()}
        case 49:
            if !event.isARepeat {m.togglePlay()}
        case 4:
            if !event.isARepeat {toggleScenery()}
        default:return false
        }
        return true
    }

    func windowDidResize(_ notification:Notification) {
        win?.contentView?.needsLayout=true
    }
    func windowDidResignKey(_ notification:Notification) {
        listeningScreen.showCursor()
        (win.firstResponder as? SongsView)?.cancelDrag()
    }
    func windowDidBecomeKey(_ notification:Notification) {
        m.tick()
        m.objectWillChange.send()
    }
    func windowWillClose(_ notification:Notification) {
        guard let window=notification.object as? NSWindow,window === win else {return}
        listeningScreen.leave()
        userClosedMainWindow=true
        m.flush()
    }
    func windowDidEnterFullScreen(_ notification:Notification) {listeningScreen.didEnterFullScreen()}
    func windowDidFailToEnterFullScreen(_ window:NSWindow) {listeningScreen.leave()}
    func windowDidExitFullScreen(_ notification:Notification) {listeningScreen.leave()}
    func windowDidChangeScreen(_ notification:Notification) {m.desktopSync()}

    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {userClosedMainWindow}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        m.capturePosition()
        m.flush()
        guard m.dirty && !runQA else {return .terminateNow}
        let alert=NSAlert()
        alert.alertStyle = .warning
        alert.messageText="音乐资料库还有更改未保存"
        alert.informativeText="请检查磁盘空间和写入权限。现在退出会丢失本次未保存的修改。"
        alert.addButton(withTitle:"返回听屿音乐")
        alert.addButton(withTitle:"仍然退出").hasDestructiveAction=true
        if alert.runModal() == .alertSecondButtonReturn {return .terminateNow}
        front()
        return .terminateCancel
    }
    func applicationWillTerminate(_ notification:Notification) {
        if let keys=keys {NSEvent.removeMonitor(keys)}
        if let observer=screenObserver {NotificationCenter.default.removeObserver(observer)}
        m.onlineTask?.cancel()
        desktopPlayer.close()
        songWallpaper.close()
        m.systemTransport.stop()
        if let bar=bar {NSStatusBar.system.removeStatusItem(bar)}
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        front()
        return true
    }

    func front() {
        userClosedMainWindow=false
        if !runQA {
            if NSApp.isHidden {NSApp.unhide(nil)}
            if win.isMiniaturized {win.deminiaturize(nil)}
            win.makeKeyAndOrderFront(nil)
            if !NSApp.isActive {NSApp.activate(ignoringOtherApps:true)}
        }
        if m.hidden {m.hidden=false}
        m.desktopSync()
    }

    private func toggleScenery() {
        if m.hidden {m.hidden=false;return}
        if m.immersiveRequested {listeningScreen.leave()}
        m.open(nil)
        m.hidden=true
    }

    private var trackName:String? {
        let track=m.currentTrack
        guard !m.data.collection.hidden.contains(track.id),m.library.rows[track.id]?.canPlay == true else {return nil}
        return track.title.count > 35 ? String(track.title.prefix(34))+"…":track.title
    }

    func updateIcon() {
        guard let bar=bar else {return}
        let name=trackName
        bar.button?.toolTip=name.map {appName+" · "+$0} ?? appName
        bar.menu?.item(withTag:PlayerCommand.play.rawValue)?.title=playTitle(name)
    }

    private func playTitle(_ name:String?)->String {
        name.map {m.playAction+"  ·  "+$0} ?? "播放音乐"
    }

    func validateMenuItem(_ item:NSMenuItem)->Bool {
        guard item.action == #selector(mainAction(_:)),let command=PlayerCommand(rawValue:item.tag) else {return true}
        let canNavigate=m.listening.dialog == nil && win?.attachedSheet == nil
        let settings=m.data.extras
        switch command {
        case .play,.next,.previous:
            if command == .play {item.title=playTitle(trackName)}
            return m.playing || !m.library.local.isEmpty
        case .sidebar:
            item.title=m.sidebarPresented ? "收起侧边栏":"展开侧边栏"
            return m.directoryAvailable
        case .search:
            item.title=m.lounge == .artist ? "搜索歌手":(m.panel == nil && m.lounge == nil && !m.hidden ? "首页搜歌":"搜索当前列表")
            return canNavigate
        case .scenery:
            item.title=m.hidden ? "退出纯风景":"纯风景"
            return canNavigate
        case .pin:item.state=m.pinned ? .on:.off
        case .island:item.state=settings.island ? .on:.off
        case .captions:item.state=settings.captions ? .on:.off
        case .passClicks:
            item.state=settings.passClicks ? .on:.off
            return settings.captions
        case .wallpaper:item.state=settings.wallpaper ? .on:.off
        case .cinema:item.state=settings.cinema ? .on:.off
        case .mute:item.title=m.data.isMuted ? "取消静音":"静音"
        case .like:
            let key=m.currentTrack.id
            item.title=m.library.liked.contains(key) ? "取消喜欢当前歌曲":"喜欢当前歌曲"
            return m.library.rows[key] != nil
        case .player,.spectrum,.saveMoment,.loop,.resetSpeed,.lyrics,.saved,.background:
            return canNavigate && m.library.rows[m.currentTrack.id]?.canPlay == true
        case .wall,.row,.list:
            if command == .wall {item.title=m.panel == .music && m.usingWall && !m.usingRow ? "切到歌曲列表":"打开封面墙"}
            return canNavigate && !m.listening.selecting
        case .showWindow:return true
        default:return canNavigate
        }
        return true
    }

    private func showShelf(_ layout:RecordLayout?=nil) {
        front()
        m.open(.music)
        if m.listening.showingPlayer {m.showPlayer(false)}
        if let layout=layout {
            if m.listening.page == .trash {m.go(.local)}
            m.showLayout(layout)
        }
    }

    @objc func mainAction(_ item:NSMenuItem) {
        guard let command=PlayerCommand(rawValue:item.tag),validateMenuItem(item) else {return}
        switch command {
        case .play:m.togglePlay()
        case .next:m.skip(1)
        case .previous:m.skip(-1)
        case .showWindow:front()
        case .settings:front();m.open(.settings)
        case .home:front();m.open(nil)
        case .sidebar:
            if m.hidden {m.hidden=false}
            m.toggleDirectory()
        case .scenery:toggleScenery()
        case .pin:
            m.pinned.toggle()
            win.level=m.pinned ? .floating:.normal
        case .mute:m.toggleMute()
        case .importSongs,.importFolder:
            front()
            m.open(.music)
            m.pickMusic(folders:command == .importFolder)
        case .search:
            front()
            if m.lounge == .artist {m.artistFocus &+= 1}
            else if m.panel == nil && m.lounge == nil {m.homeSearch.focusRequest &+= 1}
            else {m.closeLounge();m.searchSongs()}
        case .searchAll:front();m.open(.music);m.searchWholeLibrary()
        case .newList:front();m.open(.music);m.setDialog(.newList([]))
        case .like:m.toggleLike(m.currentTrack.id)
        case .player:
            let returning=m.onRecordPage && !m.listening.panorama
            front()
            m.open(.music)
            m.showPlayer(!returning)
            if m.listening.panorama || m.listening.choosingScene {m.showPanorama(false)}
        case .queue:front();m.open(.music);m.go(.queue,locate:m.currentTrack.id)
        case .shelf:showShelf()
        case .list:showShelf(.list)
        case .wall:showShelf(m.panel == .music && m.usingWall && !m.usingRow ? .list:.wall)
        case .row:showShelf(.row)
        case .spectrum:
            front()
            if m.lounge == nil && m.panel == .music && m.listening.studio && m.listening.studioPage == .meter {
                m.closeStudio()
            } else {m.showStudio()}
        case .saveMoment:m.saveMoment()
        case .loop:m.stepPhrase()
        case .resetSpeed:m.setSpeed(1)
        case .lyrics:front();m.showStudio(.words)
        case .saved:front();m.showStudio(.saved)
        case .history:front();m.showStudio(.history)
        case .background:front();m.closeLounge();m.toggleScenes()
        case .radio:front();m.showLounge(.radio)
        case .quiz:front();m.showLounge(.quiz)
        case .map:front();m.showLounge(.map)
        case .capsule:front();m.showLounge(.capsule)
        case .calendar:front();m.showLounge(.calendar)
        case .sound:front();m.showLounge(.sound)
        case .desktop:front();m.showLounge(.desktop)
        case .island:m.configure{$0.island.toggle()}
        case .captions:m.configure{$0.captions.toggle()}
        case .passClicks:m.configure{$0.passClicks.toggle()}
        case .wallpaper:m.configure{$0.wallpaper.toggle()}
        case .cinema:m.configure{$0.cinema.toggle()}
        case .shortcuts:
            front()
            let alert=NSAlert()
            alert.messageText="听屿音乐快捷键"
            alert.informativeText="空格　播放或暂停\n← / →　上一首或下一首\n↑ / ↓　调整音量\nM　静音或恢复声音\nH　进入或退出纯风景\n⇧⌘K　收放侧边栏\n⌘Y　正在播放与歌词\n⌘F　搜索当前页面\n⌃⌥⌘F　切出应用后在灵动岛搜歌\n⌃⌘F　窗口全屏\n⌘,　播放设置\n\n浏览封面时，方向键用于挑选封面。"
            alert.addButton(withTitle:"好")
            alert.beginSheetModal(for:win,completionHandler:nil)
        }
        updateIcon()
    }

    private func add(_ menu:NSMenu,_ title:String,_ command:PlayerCommand,_ key:String="") {
        let item=menu.addItem(withTitle:title,action:#selector(mainAction(_:)),keyEquivalent:key)
        item.tag=command.rawValue
        item.target=self
        if key.first?.isUppercase == true {item.keyEquivalentModifierMask=[.command,.shift]}
    }

    private func addTransport(to menu:NSMenu) {
        add(menu,playTitle(trackName),.play)
        add(menu,"上一首",.previous)
        add(menu,"下一首",.next)
        add(menu,"喜欢当前歌曲",.like)
        add(menu,"静音",.mute)
        menu.addItem(.separator())
        add(menu,"正在播放与歌词",.player)
        add(menu,"播放队列",.queue)
    }

    func applicationDockMenu(_ sender:NSApplication)->NSMenu? {
        let menu=NSMenu(title:appName)
        addTransport(to:menu)
        return menu
    }

    func makeMenus() {
        let main=NSMenu()
        func menu(_ title:String)->NSMenu {
            let parent=main.addItem(withTitle:title,action:nil,keyEquivalent:"")
            let sub=NSMenu(title:title)
            parent.submenu=sub
            return sub
        }
        let app=menu(appName)
        app.addItem(withTitle:"关于"+appName,action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        add(app,"播放设置…",.settings,",")
        app.addItem(.separator())
        app.addItem(withTitle:"隐藏"+appName,action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"隐藏其他应用",action:#selector(NSApplication.hideOtherApplications(_:)),keyEquivalent:"h")
            .keyEquivalentModifierMask=[.command,.option]
        app.addItem(withTitle:"显示全部",action:#selector(NSApplication.unhideAllApplications(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"退出"+appName,action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")

        let edit=menu("编辑")
        edit.addItem(withTitle:"撤销",action:Selector(("undo:")),keyEquivalent:"z")
        edit.addItem(withTitle:"重做",action:Selector(("redo:")),keyEquivalent:"Z")
        edit.addItem(.separator())
        for (title,key,action) in [("剪切","x","cut:"),("复制","c","copy:"),("粘贴","v","paste:"),("全选","a","selectAll:")] {
            edit.addItem(withTitle:title,action:Selector(action),keyEquivalent:key)
        }

        let view=menu("显示")
        add(view,"收起侧边栏",.sidebar,"K")
        add(view,"首页",.home,"1")
        add(view,"打开唱片架",.shelf,"3")
        view.addItem(.separator())
        add(view,"歌曲列表",.list,"2")
        add(view,"打开封面墙",.wall,"r")
        add(view,"横排封面",.row,"4")
        view.addItem(.separator())
        add(view,"正在播放与歌词",.player,"y")
        add(view,"查看播放队列",.queue,"Y")
        add(view,"选择听歌背景",.background,"P")
        add(view,"纯风景",.scenery,"i")

        let audio=menu("音乐")
        add(audio,"播放或暂停",.play)
        add(audio,"上一首",.previous,"[")
        add(audio,"下一首",.next,"]")
        add(audio,"静音",.mute,"M")
        audio.addItem(.separator())
        add(audio,"搜索当前列表",.search,"f")
        add(audio,"搜索全部歌曲",.searchAll,"F")
        add(audio,"喜欢当前歌曲",.like,"L")
        add(audio,"新建歌单…",.newList,"N")
        add(audio,"导入音乐…",.importSongs,"o")
        add(audio,"导入文件夹…",.importFolder,"O")
        audio.addItem(.separator())
        add(audio,"声谱台",.spectrum,"u")
        add(audio,"搜歌词",.lyrics,"U")
        add(audio,"我的片段",.saved)
        add(audio,"听歌记录",.history,"7")
        add(audio,"收藏此刻或选段",.saveMoment,"b")
        add(audio,"设置或取消 A–B 循环",.loop,"B")
        add(audio,"恢复原速",.resetSpeed,"0")

        let lounge=menu("听歌室")
        add(lounge,LoungePage.radio.rawValue,.radio,"8")
        add(lounge,LoungePage.quiz.rawValue,.quiz)
        add(lounge,LoungePage.map.rawValue,.map)
        add(lounge,LoungePage.capsule.rawValue,.capsule)
        add(lounge,LoungePage.calendar.rawValue,.calendar,"9")
        add(lounge,LoungePage.sound.rawValue,.sound)
        add(lounge,LoungePage.desktop.rawValue,.desktop)
        lounge.addItem(.separator())
        add(lounge,"灵动岛 · 顶部迷你播放器",.island)
        add(lounge,"桌面歌词",.captions)
        add(lounge,"歌词鼠标穿透",.passClicks)
        add(lounge,"音乐壁纸",.wallpaper)
        add(lounge,"全屏歌词影院",.cinema)

        let window=menu("窗口")
        window.addItem(withTitle:"关闭",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        window.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        add(window,"窗口置顶",.pin,"p")
        window.addItem(withTitle:"切换全屏",action:#selector(NSWindow.toggleFullScreen(_:)),keyEquivalent:"f")
            .keyEquivalentModifierMask=[.control,.command]
        NSApp.windowsMenu=window
        let help=menu("帮助")
        add(help,"键盘快捷键",.shortcuts,"?")
        NSApp.helpMenu=help
        NSApp.mainMenu=main

        guard !runQA else {return}
        let item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        let icon=NSImage(systemSymbolName:"music.note",accessibilityDescription:appName)
        icon?.isTemplate=true
        item.button?.image=icon
        let status=NSMenu(title:appName)
        add(status,"打开"+appName,.showWindow)
        status.addItem(.separator())
        addTransport(to:status)
        add(status,"打开唱片架",.shelf)
        add(status,"打开封面墙",.wall)
        add(status,"私人电台",.radio)
        add(status,"声谱台",.spectrum)
        add(status,"收藏此刻或选段",.saveMoment)
        status.addItem(.separator())
        add(status,"灵动岛",.island)
        add(status,"桌面歌词",.captions)
        add(status,"歌词鼠标穿透",.passClicks)
        add(status,"音乐壁纸",.wallpaper)
        add(status,"播放设置…",.settings)
        status.addItem(.separator())
        status.addItem(withTitle:"退出"+appName,action:#selector(NSApplication.terminate(_:)),keyEquivalent:"")
        item.menu=status
        bar=item
    }
}

let application=NSApplication.shared
let delegate=Desk()
application.delegate=delegate
application.setActivationPolicy(runQA ? .accessory:.regular)
application.run()
