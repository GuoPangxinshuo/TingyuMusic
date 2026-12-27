import SwiftUI

enum RadioMood: String, CaseIterable {
    case mix, favorites, discover
    var source: String { "radio." + rawValue }
    var label: String {
        switch self {
        case .mix: return "随心听"
        case .favorites: return "常听的歌"
        case .discover: return "翻翻曲库"
        }
    }
}

extension Home {
    func radioBatch(_ mood: RadioMood, avoiding previous: [String] = []) -> [String] {
        let index = library
        let history = listeningClock.snapshot(data.listeningLog) ?? ListeningLog()
        let report = history.review(from: "0001-01-01", through: "9999-12-31")
        let times = Dictionary(uniqueKeysWithValues: report.songs.map { ($0.id, $0.seconds) })
        let favorites = index.liked
        let familiar = Set(report.songs.prefix(12).map(\.id)).union(favorites)
        let artists = Set(familiar.compactMap { index.rows[$0]?.artist }.filter { !$0.isEmpty && $0 != "本地唱片" })
        let recent = Set((index.members["recent"] ?? []).prefix(6))
        let lastBatch = Set(previous)
        let current = currentTrack.id
        struct Pick {
            let song: SongLine
            let cost: Double
        }
        // A weighted draw without replacement. Delay the previous set and
        // recent plays, then space out consecutive songs by a single artist.
        var choices = [Pick]()
        for id in index.local {
            guard let song = index.rows[id], song.canPlay else { continue }
            let plays = min(5, (times[id] ?? 0) / max(30, song.seconds))
            let liked = favorites.contains(id)
            let affinity = artists.contains(song.artist) ? 1.0 : 0
            let weight: Double
            switch mood {
            case .mix: weight = 1.5 + min(2, plays) + affinity + (liked ? 1.5 : 0)
            case .favorites: weight = 0.2 + plays * 2 + (liked ? 4 : 0)
            case .discover: weight = (1 + affinity * 0.65) / (1 + plays * 6 + (liked ? 1 : 0))
            }
            let deferCost = (lastBatch.contains(id) ? 300.0 : 0) + (recent.contains(id) ? 400.0 : 0)
            let skipCurrent = id == current && (playing || opening || previous.first == current)
            let draw = -log(Double.random(in: 0.000001...1)) / weight
            choices.append(Pick(song: song, cost: draw + deferCost + (skipCurrent ? 1_000 : 0)))
        }
        choices.sort { $0.cost < $1.cost }
        var ids = [String]()
        var lastArtist: String?
        while !choices.isEmpty && ids.count < 12 {
            let next = choices.prefix(5).firstIndex { pick in
                pick.song.artist != lastArtist && pick.cost < choices[0].cost + 100
            } ?? 0
            let song = choices.remove(at: next).song
            ids.append(song.id)
            lastArtist = song.artist
        }
        if ids.count > 1 && ids.first == previous.first { ids.swapAt(0, 1) }
        return ids
    }

    // Refill before the last track ends so the normal prefetch, EQ and
    // overlap paths also work between batches. Retain a few previous tracks.
    func extendStationIfNeeded() {
        var shelf=data.collection
        guard !shelf.shuffle,!data.repeatOne,playing,!opening,activePhrase==nil,
              let mood=RadioMood.allCases.first(where:{$0.source==shelf.queueSource}),
              let current=shelf.queue.last,current==currentTrack.id,library.local.count>1 else {return}
        let tail=Array(shelf.queue.suffix(min(4,max(1,library.local.count/3))))
        let fresh=radioBatch(mood,avoiding:shelf.queue).filter{!tail.contains($0)}
        guard !fresh.isEmpty else {return}
        shelf.queue=tail+fresh
        data.collection=shelf
    }

    func playSelection(_ ids: [String], startingAt id: String, source: String) {
        let index = library
        let queue = index.resolved(ids).filter { index.rows[$0]?.canPlay == true }
        guard queue.contains(id) else { toast("这首歌已移出曲库"); return }
        if data.repeatOne || data.collection.shuffle {
            var state = data
            state.repeatOne = false
            state.collection.shuffle = false
            state.collection.shuffled = []
            data = state
        }
        playID(id, queue: queue, source: source, restart: true)
    }
}

enum RecallStyle {
    static let ink = Color(0x102f3a)
    static let muted = Color(0x33525d)
    static let green = Color(0x00645e)
    static func duration(_ seconds: Double) -> String {
        let value = Int(max(0, seconds))
        if seconds > 0 && value == 0 { return "不足 1 秒" }
        if value < 60 { return "\(value) 秒" }
        if value < 3_600 { return "\(value / 60) 分 \(value % 60) 秒" }
        return "\(value / 3_600) 小时 \(value % 3_600 / 60) 分"
    }
    static func clock(_ seconds: Double) -> String {
        let t = Int(max(0, seconds))
        if t >= 3_600 { return String(format: "%d:%02d:%02d", t / 3_600, t / 60 % 60, t % 60) }
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

struct RecallButton: View {
    let title: String
    let symbol: String
    var filled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Glyph(symbol, 12)
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 14).frame(height: 34)
            .foregroundColor(filled ? .white : RecallStyle.ink)
            .background(Capsule().fill(filled ? RecallStyle.green : Color.clear))
            .overlay(Capsule().strokeBorder(RecallStyle.green.opacity(filled ? 0 : 0.34)))
        }
        .buttonStyle(.plain).fixedSize()
    }
}

struct RecallPicker<Option: Hashable>: View {
    let items: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.self) { item in
                let active = selection == item
                Button { selection = item } label: {
                    Text(label(item)).font(.system(size: 14, weight: active ? .semibold : .regular))
                        .fixedSize().padding(.horizontal, 11).frame(height: 31)
                        .foregroundColor(active ? RecallStyle.green : RecallStyle.muted)
                        .background(Capsule().fill(RecallStyle.green.opacity(active ? 0.11 : 0)))
                        .contentShape(Rectangle())
                }.accessibilityAddTraits(active ? .isSelected : [])
            }
        }.buttonStyle(.plain)
    }
}

struct RecallTrack: View {
    @EnvironmentObject var m: Home
    let id: String
    let seconds: Double
    let compact: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        let item = m.library.rows[id] ?? m.library.bins[id]
        let available = item?.canPlay == true
        let active = available && id == m.currentTrack.id && (m.playing || m.opening)
        let name = item?.title ?? "已移除的歌曲"
        let artist = available ? (item?.artist ?? "") : "当前不可播放"
        return ListAction(action: action) {
            HStack(spacing: compact ? 10 : 14) {
                Sleeve(notes: m.notesFor(id), side: compact ? 36 : 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.system(size: compact ? 14 : 15, weight: .medium))
                        .foregroundColor(active ? RecallStyle.green : RecallStyle.ink)
                    Text(artist).font(.system(size: 12)).foregroundColor(RecallStyle.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(RecallStyle.clock(seconds)).font(.system(size: 12).monospacedDigit())
                    .foregroundColor(RecallStyle.muted)
                Glyph(active ? m.playSymbol : "play.fill", 11).opacity(available ? 1 : 0)
                    .foregroundColor(RecallStyle.green)
            }
            .lineLimit(1).padding(.horizontal, 9).frame(height: compact ? 50 : 61)
            .background(RoundedRectangle(cornerRadius: 10).fill(RecallStyle.green.opacity(hover || active ? 0.09 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.disabled(!available)
        .opacity(available ? 1 : 0.65).help(name + " · " + artist)
    }
}

struct LocalRadioPage: View {
    @EnvironmentObject var m: Home
    @State private var mode = RadioMood.mix
    @State private var batch = [String]()
    @State private var reason = ""
    private var source: String { mode.source }
    private var activeID: String? {
        guard m.data.collection.queueSource == source,
              m.data.collection.queue == batch, batch.contains(m.currentTrack.id) else { return nil }
        return m.currentTrack.id
    }

    var body: some View {
        GeometryReader { proxy in
            let tight = proxy.size.height < 480 || proxy.size.width < 880
            let left = proxy.size.width * 0.43
            let side = min(left * 0.67, proxy.size.height * 0.50, 300)
            HStack(spacing: tight ? 18 : 36) {
                if let id = activeID ?? batch.first, let row = m.library.rows[id] {
                    feature(row, side: side, compact: tight).frame(width: left)
                    VStack(alignment: .leading, spacing: tight ? 10 : 16) {
                        HStack {
                            RecallPicker(items: RadioMood.allCases, selection: $mode, label: { $0.label })
                            Spacer(minLength: 4)
                            RecallButton(title: "换一组", symbol: "arrow.clockwise") { refill() }
                                .disabled(m.library.local.count < 2)
                        }.padding(.horizontal, 3)
                        Text(reason).font(.system(size: 13)).foregroundColor(RecallStyle.muted)
                            .padding(.leading, 12).lineLimit(2)
                        Rectangle().fill(RecallStyle.green.opacity(0.18)).frame(height: 1)
                        tracks(tight)
                    }.padding(.vertical, tight ? 1 : 10)
                } else {
                    VStack(spacing: 10) {
                        Text("曲库里还没有能播放的歌").font(.title3)
                        Text("导入本地音乐后就能收听私人电台。")
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .foregroundColor(RecallStyle.ink)
        }
        .onAppear {
            let previous = RadioMood.allCases.first { $0.source == m.data.collection.queueSource }
            if let previous = previous {
                mode = previous
                batch = m.data.collection.queue.filter { m.library.rows[$0]?.canPlay == true }
            }
            if batch.isEmpty { refill() } else { describe() }
        }
        .onChange(of: mode) { value in
            if value.source != m.data.collection.queueSource || batch != m.data.collection.queue { refill() }
            else { describe() }
        }
        .onChange(of: m.library.local) { _ in refill() }
        .onChange(of: m.data.collection.queue) { queue in
            guard m.data.collection.queueSource==source,
                  batch.contains(m.currentTrack.id),queue.contains(m.currentTrack.id) else {return}
            batch=queue
        }
    }

    private func feature(_ row: SongLine, side: CGFloat, compact: Bool) -> some View {
        let playingHere = row.id == activeID
        let others = batch.filter { $0 != row.id }
        return VStack(spacing: compact ? 8 : 13) {
            ZStack {
                if let next = others.first {
                    Sleeve(notes: m.notesFor(next), side: side * 0.88, jacket: true)
                        .rotationEffect(.degrees(10)).offset(x: side * 0.18, y: -side * 0.025)
                        .accessibilityHidden(true)
                }
                Sleeve(notes: m.notesFor(row.id), side: side, jacket: true)
                    .offset(x: others.isEmpty ? 0 : -side * 0.055)
            }
            .padding(.bottom, compact ? 10 : 18)
            Text(row.title).font(.system(size: compact ? 21 : 26, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.78).help(row.title)
            Text(row.artist).font(.system(size: 14)).lineLimit(1).foregroundColor(RecallStyle.muted)
            HStack(spacing: 14) {
                RecallButton(title: playingHere ? m.playAction : "开始收听",
                             symbol: playingHere ? m.playSymbol : "play.fill", filled: true) {
                    play(row.id)
                }
                Button {
                    m.toggleLike(row.id)
                } label: {
                    Glyph(m.library.liked.contains(row.id) ? "heart.fill" : "heart", 17)
                        .frame(width: 30, height: 30).foregroundColor(RecallStyle.green)
                }.buttonStyle(.plain).help(m.library.liked.contains(row.id) ? "取消喜欢" : "喜欢这首歌")
            }.padding(.top, compact ? 4 : 8)
        }.frame(maxHeight: .infinity)
    }

    private func tracks(_ compact: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(batch, id: \.self) { id in
                        if let row = m.library.rows[id], row.canPlay {
                            RecallTrack(id: id, seconds: row.seconds, compact: compact) { play(id) }
                                .id(id)
                        }
                    }
                }.padding(.trailing, 8)
            }
            .onChange(of: activeID) { id in
                if let id = id { proxy.scrollTo(id) }
            }
            .onChange(of: batch) { list in
                if let id = activeID ?? list.first { proxy.scrollTo(id, anchor: .top) }
            }
        }
    }
    private func play(_ id: String) {
        if id == activeID { m.togglePlay() }
        else { m.playSelection(batch, startingAt: id, source: source) }
    }
    private func refill() {
        batch = m.radioBatch(mode, avoiding: batch)
        describe()
    }
    private func describe() {
        let known = m.listeningClock.snapshot(m.data.listeningLog)?.totalSeconds ?? 0
        switch mode {
        case .mix:
            reason = known > 0 || !m.library.liked.isEmpty ? "按你常听的歌和喜欢的歌手选曲" : "从本地曲库开始，听得越多越懂你"
        case .favorites:
            reason = known > 0 || !m.library.liked.isEmpty ? "优先播放你喜欢、听得久的歌" : "听一会儿，或给喜欢的歌点颗心"
        case .discover:
            reason = "优先挑选你很少播放的歌"
        }
    }
}

