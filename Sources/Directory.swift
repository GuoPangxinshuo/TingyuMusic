import SwiftUI
import AppKit

enum DirectoryItem: String {
    case list, wall, row, likes, queue, catalog, importMusic, newPlaylist, local, recent, trash
    case player, panorama, scene, meter, saved, words, songInfo
    case radio, sound, desktop, history, calendar, quiz, map, capsule
    case home, preferences, artist

    var needsTrack: Bool {
        switch self {
        case .player, .panorama, .scene, .meter, .saved, .words, .songInfo: return true
        default: return false
        }
    }
}

struct DirectoryLink: Identifiable {
    let id: DirectoryItem
    let icon: String
    let title: String
    let detail: String
    let shortcut: String
    let terms: String

    init(_ id: DirectoryItem, _ icon: String, _ title: String, _ detail: String,
         _ shortcut: String = "", aliases: String = "") {
        self.id = id
        self.icon = icon
        self.title = title
        self.detail = detail
        self.shortcut = shortcut
        self.terms = title + " " + detail + " " + aliases
    }
}

enum DirectoryGroup: String, CaseIterable, Identifiable {
    case library, playlists, listening, playback, manage
    var id:String {rawValue}
    var title:String {
        switch self {
        case .library:return "音乐库"
        case .playlists:return "我的歌单"
        case .manage:return "曲库管理"
        case .playback:return "播放与歌词"
        case .listening:return "听歌室"
        }
    }
    static let home = DirectoryLink(.home,"house","首页","回到首页，继续听歌","⌘1",aliases:"主页")
    static let settings = DirectoryLink(.preferences,"gearshape","播放设置","首页背景、玻璃、窗口置顶和省电模式","⌘,",aliases:"节能 不透明度 外观 备份")
    static let player = DirectoryLink(.player, "as.record", "正在播放", "大封面、同步歌词与播放控制", "⌘Y", aliases:"播放器 黑胶 歌词设置 逐字流光 定时关闭")
    private static let entries: [DirectoryGroup: [DirectoryLink]] = [
        .library: [
            .init(.list, "list.bullet", "歌曲列表", "在唱片架浏览、搜索或整理歌单", aliases: "唱片架"),
            .init(.wall, "square.grid.2x2", "封面墙", "滑动和缩放，按专辑封面挑歌"),
            .init(.row, "rectangle.split.3x1", "横排封面", "左右滑动，逐张浏览封面"),
            .init(.likes, "as.heart", "我喜欢的音乐", "收藏的歌曲", aliases:"红心 爱心"),
            .init(.recent, "clock", "最近播放", "按收听顺序找回刚听过的歌"),
            .init(.queue, "as.queue", "播放队列", "查看接下来要播放的歌曲", "⇧⌘Y"),
        ],
        .playlists: [
            .init(.newPlaylist, "text.badge.plus", "新建歌单", "创建一张自己的歌单", "⇧⌘N", aliases:"我的歌单"),
        ],
        .listening: [
            .init(.radio, "radio", "私人电台", "根据听歌习惯选一组歌", "⌘8", aliases:"推荐"),
            .init(.quiz, "gamecontroller", "猜歌挑战", "听本地片段，选对歌名", aliases:"猜歌 游戏 听歌识曲 连胜 双人"),
            .init(.map, "sparkles", "音乐地图", "探索星空，点一颗星听歌", aliases:"星图 歌曲地图 星座"),
            .init(.capsule, "envelope", "时光胶囊", "给听这首歌的未来自己写封信", aliases:"音乐时光胶囊 留言 写信 回忆"),
            .init(.history, "as.history", "听歌记录", "收听时长、歌曲排行与记录开关", "⌘7", aliases:"听歌时长 统计"),
            .init(.calendar, "calendar", "那天我在听", "听歌日历、月报与年报", "⌘9", aliases:"年报 回忆 PDF"),
            .init(.sound, "slider.horizontal.3", "调音台", "均衡器、音量平衡与渐变切歌", aliases:"EQ 耳机 淡入淡出 音效"),
            .init(.desktop, "macwindow", "桌面与全屏", "灵动岛、桌面歌词与音乐壁纸", aliases:"顶部 迷你播放器 悬浮窗 歌词影院 鼠标穿透 封面取色"),
        ],
        .playback: [
            .init(.panorama, "viewfinder", "全景听歌", "收起封面，只看风景和当前歌词", aliases:"沉浸 全屏"),
            .init(.scene, "as.scene", "听歌背景", "海鸟、动态海景与本机照片", "⇧⌘P", aliases:"壁纸 飞鸟 动画"),
            .init(.meter, "as.meter", "声谱台", "实时频谱、变速与 A–B 循环", "⌘U", aliases:"波形 音频可视化 倍速"),
            .init(.saved, "as.clips", "我的片段", "回听标记过的时刻和选段", aliases:"书签 收藏此刻"),
            .init(.words, "as.words", "搜歌词", "用记得的一句歌词找歌", "⇧⌘U", aliases:"歌词搜索"),
            .init(.songInfo, "info.circle", "歌曲详情", "查看当前歌曲的信息和本地文件", aliases:"音质 FLAC 关联 歌名 歌手 编辑"),
        ],
        .manage: [
            .init(.artist, "person.crop.circle", "歌手主页", "搜索网易云歌手、热门歌曲与专辑", aliases:"音乐人 艺人"),
            .init(.catalog, "as.stack", "全部歌曲", "本地音乐与网易云歌曲", aliases:"NCM"),
            .init(.local, "as.library", "本地可播", "只看这台 Mac 上可以直接播放的歌"),
            .init(.importMusic, "square.and.arrow.down", "导入音乐", "选择歌曲、文件夹或歌单", aliases:"添加 FLAC NCM MP3 歌词 封面"),
            .init(.trash, "trash", "最近删除", "找回移除的歌曲和歌单位置", aliases: "恢复 回收站"),
        ],
    ]
    var links: [DirectoryLink] { Self.entries[self] ?? [] }
}

extension Home {
    var directoryAvailable: Bool {
        listening.dialog == nil && !immersiveRequested &&
        scene?.window?.attachedSheet == nil
    }

    func toggleDirectory() {
        if directoryVisible { closeDirectory(); return }
        guard directoryAvailable else { return }
        scene?.window?.makeFirstResponder(nil)
        hidden = false
        directoryQuery = ""
        directoryVisible = true
    }

    func closeDirectory() {
        guard directoryVisible else { return }
        scene?.window?.makeFirstResponder(nil)
        directoryVisible = false
        directorySearch.endSearch()
    }

    var currentDirectoryItem: DirectoryItem {
        if let page = lounge {
            switch page {
            case .artist: return .artist
            case .radio: return .radio
            case .quiz: return .quiz
            case .map: return .map
            case .capsule: return .capsule
            case .sound: return .sound
            case .calendar: return .calendar
            case .desktop: return .desktop
            }
        }
        switch panel {
        case .music: return currentMusicItem
        case .settings: return .preferences
        case nil: return .home
        }
    }

    private var currentMusicItem: DirectoryItem {
        if listening.studio {
            switch listening.studioPage {
            case .meter: return .meter
            case .saved: return .saved
            case .words: return .words
            case .history: return .history
            }
        }
        if listening.choosingScene { return .scene }
        if listening.panorama { return .panorama }
        if listening.showingPlayer { return .player }
        if usingRow { return .row }
        if usingWall { return .wall }
        switch listening.page {
        case .likes: return .likes
        case .queue: return .queue
        case .catalog: return .catalog
        case .local: return .local
        case .recent: return .recent
        case .trash: return .trash
        case .list: return .list
        }
    }

    var musicReturnTitle: String {
        if listening.choosingScene { return "听歌背景" }
        if listening.panorama { return "全景听歌" }
        if listening.studio { return listening.studioPage.rawValue }
        return listening.showingPlayer ? "正在播放" : shelfName
    }

    private func visitSection(_ section: ListenSection) {
        open(.music)
        go(section, locate: section == .queue ? currentTrack.id : nil)
        showLayout(.list)
    }

    func directoryRestriction(_ target: DirectoryItem) -> String? {
        if target == .importMusic && importing { return "正在导入音乐" }
        if target.needsTrack && library.rows[currentTrack.id]?.canPlay != true { return "请先选择一首本地歌曲" }
        return nil
    }

    func visit(_ target: DirectoryItem) {
        guard directoryAvailable, directoryRestriction(target) == nil else { return }
        scene?.window?.makeFirstResponder(nil)
        if directorySearch.isSearching {directorySearch.endSearch()}
        // A current-page link should keep the live draft, selected date and scroll position.
        if currentDirectoryItem == target { return }
        switch target {
        case .list, .wall, .row:
            open(.music)
            if listening.showingPlayer { showPlayer(false) }
            if listening.selecting { clearSelection() }
            if listening.page == .trash { go(.local) }
            showLayout(target == .list ? .list : (target == .row ? .row : .wall))
        case .likes: visitSection(.likes)
        case .queue: visitSection(.queue)
        case .catalog: visitSection(.catalog)
        case .local: visitSection(.local)
        case .recent: visitSection(.recent)
        case .trash: visitSection(.trash)
        case .importMusic, .newPlaylist:
            open(.music)
            if listening.showingPlayer { showPlayer(false) }
            setDialog(target == .importMusic ? .importPanel : .newList([]))
        case .player, .scene, .panorama, .songInfo:
            open(.music)
            showPlayer(true)
            showPanorama(target == .panorama)
            if target == .scene { chooseScene(true) }
            if target == .songInfo { setDialog(.details(currentTrack.id)) }
        case .meter: showStudio(.meter)
        case .words: showStudio(.words)
        case .saved: showStudio(.saved)
        case .history: showStudio(.history)
        case .radio: showLounge(.radio)
        case .quiz: showLounge(.quiz)
        case .map: showLounge(.map)
        case .capsule: showLounge(.capsule)
        case .sound: showLounge(.sound)
        case .desktop: showLounge(.desktop)
        case .calendar: showLounge(.calendar)
        case .artist: openArtist(ArtistName.members(currentTrack.artist).first ?? "")
        case .home: open(nil)
        case .preferences: open(.settings)
        }
    }
}
