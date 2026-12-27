import AppKit

extension RoomTests {
    static func directoryChecks(_ app: Desk) async {
        let m = app.m
        let w = app.win!
        let expected = folder.appendingPathComponent("test-profile").resolvingSymlinksInPath()
        guard runQA, m.folder.resolvingSymlinksInPath().path == expected.path,
              !m.onlinePermitted, w.alphaValue == 0, w.ignoresMouseEvents,
              !w.canBecomeKey, !m.playing, !m.opening else {
            check(false, "isolated idle directory window required")
            done()
            return
        }

        let source = m.data
        m.data.masterMuted = true
        m.data.sounds = false
        m.data.oceanVolume = 0
        m.data.weather = .calm
        m.data.afterHours = nil
        m.data.coverWall = nil
        m.data.coverRow = nil
        m.mix.refresh(m.data)
        if let track = m.data.library.first(where: { $0.title == "Come Back For You" }),
           let index = m.library.offsets[track.id], m.library.rows[track.id]?.canPlay == true {
            m.data.track = index
        } else if m.library.rows[m.currentTrack.id]?.canPlay != true {
            m.data.track = 0
        }
        let selected = m.currentTrack.id
        m.open(nil)
        m.notice = ""
        m.hidden = false

        func visible(_ name: String) -> Bool {
            let root = w.contentView!
            root.layoutSubtreeIfNeeded()
            guard let target: MusicProbe.Marker = musicView(root, matching: { $0.name == name }) else {
                return false
            }
            let box = target.convert(target.bounds, to: root)
            return root.bounds.contains(NSPoint(x: box.midX, y: box.midY))
        }

        // Wait for the rendered edge, not a fixed sleep tied to one animation
        // duration. Event dispatch to the inactive QA window can take a tick.
        func settleSidebar(_ open:Bool) async {
            let root=w.contentView!
            let start=ProcessInfo.processInfo.systemUptime
            repeat {
                root.layoutSubtreeIfNeeded()
                let panel:MusicProbe.Marker?=musicView(root,matching:{$0.name=="directory.panel"})
                if m.sidebarPresented==open {
                    if open,let panel=panel,abs(panel.convert(panel.bounds,to:root).minX)<0.5 {return}
                    if !open,panel==nil {return}
                }
                await wait(0.025)
            } while ProcessInfo.processInfo.systemUptime-start<1.2
            check(false,"sidebar did not settle at its requested edge")
        }

        w.setContentSize(CGSize(width: 1136, height: 710))
        await wait(0.45)
        check(m.homeStyle == .coast && !m.directoryVisible, "coast home with collapsed QA sidebar")
        if let open = musicBox(w, "directory.open") {
            let host = w.contentView!
            let bounds = host.convert(host.bounds, to: nil)
            check(bounds.contains(open) && open.minX - bounds.minX < 40 && bounds.maxY - open.maxY < 65,
                  "sidebar button is at the top left")
        }
        await clickMusic(w, "directory.open")
        await settleSidebar(true)
        check(m.sidebarPresented && m.panel == nil && visible("directory.close"),
              "home opens a persistent sidebar")
        await snap(w, "nav-home", delay: 0.4)
        check(visible("directory.search") && visible("directory.playlists") && visible("directory.item.player")
            && visible("directory.organizeMusic") && visible("directory.settings"),"main actions stay visible on home")
        await clickMusic(w,"directory.search")
        check(visible("directory.searchField"),"header becomes a search field")
        m.directoryQuery="整理音乐"
        await wait(0.20)
        check(!visible("directory.noResults") && visible("directory.organizeMusic"),
              "one dedicated organizer without an empty result warning")
        if let list=m.data.collection.lists.first {
            m.directoryQuery=list.name
            await wait(0.25)
            check(visible("rail."+list.id),"search finds a collapsed playlist by name")
            await clickMusic(w,"rail."+list.id)
            check(m.panel == .music && m.listening.page == .list(list.id) && !m.directorySearch.isSearching,
                "search can open a playlist from home")
            await clickMusic(w,"directory.playlists")
            m.visit(.home)
            await wait(0.3)
        } else {m.directorySearch.endSearch()}
        await clickMusic(w,"directory.search")
        await sendKey(w,"\u{1b}",53)
        check(!m.directorySearch.isSearching && m.sidebarPresented,"escape closes search before sidebar")
        let renders=await LensStore.shared.builds
        await wait(0.30)
        let settled=await LensStore.shared.builds
        check(renders==settled,"stationary sidebar does not rebuild glass")
        let depths=await LensStore.shared.clearCentersWithRefractedEdges
        check(depths.contains(.sheet),"sidebar rim refracts a photo with a transparent center")
        m.hidden = true
        await settleSidebar(false)
        check(!m.sidebarPresented && m.directoryVisible && !visible("directory.close"),
              "hidden controls preserve the sidebar preference")
        await sendKey(w, "\u{1b}", 53)
        await settleSidebar(true)
        check(!m.hidden && m.sidebarPresented && visible("directory.close"),
              "escape restores home controls and sidebar")
        await clickMusic(w, "directory.close")
        await settleSidebar(false)
        check(!m.directoryVisible && m.homeStyle == .coast && m.panel == nil,
              "closing sidebar leaves the coast visible")
        await clickMusic(w,"coast.preferences")
        check(m.panel == .settings && !m.directoryVisible,"home opens player settings")
        m.homeStyle = .clouds
        m.open(nil)
        await wait(0.25)
        check(m.homeStyle == .clouds && visible("coast.likes"),"cloud theme keeps home controls")
        m.homeStyle = .coast
        await wait(0.26)
        await clickMusic(w,"coast.likes")
        await clickMusic(w,"coast.player")
        check(m.onRecordPage && !m.directoryVisible,"featured cover opens player without expanding sidebar")
        m.visit(.home)
        await wait(0.28)

        w.setContentSize(CGSize(width: 840, height: 525))
        await wait(0.22)
        await clickMusic(w, "directory.open")
        await settleSidebar(true)
        let targets=["directory.item.home","directory.item.player","directory.group.library",
            "directory.item.list","directory.item.wall","directory.item.row","directory.item.likes",
            "directory.item.recent","directory.item.queue","directory.playlists","directory.group.listening",
            "directory.group.playback","directory.group.manage","directory.organizeMusic","directory.settings"]
        let boxes=targets.compactMap{musicBox(w,$0)}
        let viewport=w.contentView!.convert(w.contentView!.bounds,to:nil)
        check(boxes.count==targets.count && boxes.allSatisfy{viewport.contains($0) && $0.height>=23 && $0.width>=28},
              "all default destinations fit at minimum size")
        if boxes.count==targets.count {
            let overlap=boxes.indices.contains { i in boxes.indices.contains{j in i<j && boxes[i].insetBy(dx:0.5,dy:0.5).intersects(boxes[j])} }
            check(!overlap && abs(boxes[3].minY-boxes[5].minY)<1 && boxes[3].width>=48,
                  "three labeled layouts share one line and controls never overlap")
            check(boxes[12].minY>=boxes[13].maxY,"management clears fixed footer")
        }
        check(!visible("directory.item.desktop") && !visible("directory.item.trash"),"secondary groups start folded")
        await clickMusic(w,"directory.group.listening")
        check(visible("directory.item.quiz") && visible("directory.item.map") && visible("directory.item.capsule"),
              "opening lounge reveals all three new destinations")
        await snap(w,"nav-lounge",delay:0.3)
        await clickMusic(w,"directory.group.playback")
        check(visible("directory.item.meter") && !visible("directory.item.map"),"opening another section folds the previous one")
        await clickMusic(w,"directory.group.playback")
        await clickMusic(w, "directory.group.library")
        check(!visible("directory.item.list") && m.sidebarPresented, "collapse library group")
        await clickMusic(w, "directory.group.library")
        await clickMusic(w, "directory.item.list")
        check(m.sidebarPresented && m.panel == .music && m.shelfLayout == .list,
              "sidebar opens song list at minimum size")
        await snap(w, "nav-library", delay: 0.48)
        await clickMusic(w,"directory.playlists")
        if let first = m.data.collection.lists.first {
            check(visible("rail."+first.id),"playlist rows are accessible inside the expanded sidebar")
        }
        await clickMusic(w,"directory.playlists")
        if let table = findTable(w.contentView!), let link = musicBox(w, "directory.item.list") {
            let songs = table.convert(table.visibleRect, to: nil)
            check(!songs.isEmpty && songs.minX >= link.maxX && songs.maxX <= w.contentView!.bounds.width + 1,
                  "sidebar and visible song rows fit side by side")
        }
        await clickSong(w, 0, .sort)
        check(m.listening.order == .title && m.sidebarPresented, "song table remains interactive beside sidebar")
        await clickMusic(w, "directory.item.wall")
        check(m.sidebarPresented && m.usingWall && !m.usingRow && m.listening.order == .title,
              "sidebar switches to wall without losing sort")
        await clickMusic(w, "layout.row")
        check(m.sidebarPresented && m.usingRow, "right pane switches to horizontal covers")
        await clickMusic(w, "layout.list")
        check(m.sidebarPresented && m.shelfLayout == .list, "right pane restores song list")

        await clickMusic(w, "library.info")
        m.visit(.home)
        check(!m.directoryAvailable && m.panel == .music && m.listening.dialog == .inventory,
              "dialog blocks sidebar navigation")
        await sendKey(w, "\u{1b}", 53)
        check(m.listening.dialog == nil && m.directoryAvailable && m.sidebarPresented,
              "escape dismisses dialog before sidebar")

        w.setContentSize(CGSize(width: 1136, height: 710))
        let page = m.listening.page
        m.directoryQuery = "灵动岛"
        await wait(0.3)
        check(visible("directory.item.desktop") && !visible("directory.item.wall"),
              "search crosses groups and filters unrelated links")
        await clickMusic(w, "directory.item.desktop")
        check(m.sidebarPresented && m.directoryQuery.isEmpty && m.lounge == .desktop,
              "island search reaches desktop settings and clears query")
        check(m.directorySearch.expanded == .listening && visible("directory.item.desktop"),
              "reveals hidden result after search")
        await clickMusic(w, "lounge.back")
        check(m.sidebarPresented && m.lounge == nil && m.listening.page == page && m.listening.order == .title,
              "lounge back restores sorted list and sidebar")

        m.directoryQuery = "正在播放"
        await wait(0.2)
        await clickMusic(w, "directory.item.player")
        check(m.sidebarPresented && m.onRecordPage && !m.listening.panorama,
              "sidebar opens now playing")
        await wait(0.15)
        // Simulate native notifications without switching the user's Space.
        app.windowDidEnterFullScreen(Notification(name:NSWindow.didEnterFullScreenNotification,object:w))
        check(m.onRecordPage && !m.immersiveRequested && m.sidebarPresented,
              "system fullscreen keeps the record and sidebar visible")
        app.windowDidExitFullScreen(Notification(name:NSWindow.didExitFullScreenNotification,object:w))
        let artistTrack=m.currentTrack.id
        let singer=ArtistName.members(m.currentTrack.artist).first
        if let singer=singer {
            m.openArtist(singer)
            await wait(0.25)
            check(m.lounge == .artist && visible("artist.page"),"offline artist page")
            m.closeLounge()
            await wait(0.25)
            check(m.onRecordPage && m.currentTrack.id == artistTrack,"back from artist preserves the track")
        }
        // Exercise the immersive layout without changing Spaces or hiding the system cursor.
        m.immersiveRequested = true
        await settleSidebar(false)
        check(m.immersiveMusic && !m.sidebarPresented && m.directoryVisible && !visible("directory.close"),
              "immersive player hides sidebar without forgetting it")
        m.immersiveRequested = false
        await settleSidebar(true)
        check(m.sidebarPresented && visible("directory.close") && m.onRecordPage,
              "leaving immersion restores sidebar and player")
        await sendKey(w, "\u{1b}", 53)
        await settleSidebar(false)
        check(!m.directoryVisible && m.onRecordPage, "escape closes only sidebar")
        await sendKey(w, "k", 40, [.command, .shift])
        await settleSidebar(true)
        check(m.sidebarPresented && m.onRecordPage, "sidebar shortcut preserves player")

        // Exercise the actual gear and let AppKit commit the destination
        // before looking up controls inside the new settings hierarchy.
        await clickMusic(w,"directory.settings")
        check(m.sidebarPresented && m.lounge == nil && m.panel == .settings && m.settingsPage == 0,
              "sidebar reaches preferences")
        await clickMusic(w,"tint.2")
        check(UserDefaults.standard.integer(forKey:"navigation.depth")==2,"sidebar depth preference changes")
        await clickMusic(w,"tint.1")
        check(UserDefaults.standard.integer(forKey:"navigation.depth")==1,"normal sidebar depth restores")
        await clickMusic(w,"preferences.close")
        check(m.panel == nil && m.sidebarPresented,"close preferences keeps sidebar visible")
        m.visit(.recent)
        check(m.sidebarPresented && m.panel == .music && m.listening.page == .recent && m.shelfLayout == .list,
              "sidebar reaches recent songs")
        m.visit(.row)
        check(m.usingRow && m.listening.page == .recent, "row view keeps selected song list")
        m.visit(.trash)
        check(m.listening.page == .trash && !m.usingWall, "sidebar reaches recently removed songs")
        m.visit(.wall)
        check(m.listening.page == .local && m.usingWall, "leaving trash opens usable wall")
        m.visit(.home)
        check(m.sidebarPresented && m.panel == nil && m.homeStyle == .coast, "return to coast keeps sidebar")
        check(!m.playing && !m.opening && m.mix.muted && m.currentTrack.id == selected &&
              m.data.customMusic == source.customMusic && m.data.collection.lists == source.collection.lists,
              "directory keeps library intact and silent")
        done()
    }
}
