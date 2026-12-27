import SwiftUI

struct MemoryCalendarPage: View {
    @EnvironmentObject var m: Home
    @State private var scope = MemoryScope.day
    @State private var selected = Date()
    @State private var period: MemoryPeriod?
    @State private var calendarDays = [CalendarDay]()
    private var key: String { DayKey.key(selected) }
    private var today: String { DayKey.key(m.now) }

    private struct CalendarDay: Identifiable {
        let date: Date
        let id: String
        let seconds: Double
        let inMonth: Bool
    }

    var body: some View {
        GeometryReader { box in
            let compact = box.size.width < 900 || box.size.height < 480
            VStack(spacing: compact ? 12 : 21) {
                header
                if let current = period {
                    HStack(alignment: .top, spacing: compact ? 18 : 30) {
                        overview(current, compact: compact)
                            .frame(width: box.size.width * 0.44)
                        Rectangle().fill(RecallStyle.green.opacity(0.16)).frame(width: 1)
                        report(current, compact: compact)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .foregroundColor(RecallStyle.ink)
            .tint(RecallStyle.green)
            .environment(\.colorScheme, .light)
        }
        .onAppear { reload() }
        .onChange(of: key) { _ in reload() }
        .onChange(of: scope) { _ in reload() }
        .onChange(of: m.data.listeningLog?.totalSeconds) { _ in reload() }
        .onChange(of: m.recordListening) { _ in reload() }
        .onChange(of: today) { _ in reload() }
    }

    private func reload() {
        let log = m.listeningClock.snapshot(m.data.listeningLog) ?? ListeningLog()
        period = MemoryPeriod(log: log, scope: scope, date: selected)
        guard scope == .day || scope == .month else { return }
        let cal = DayKey.calendar
        guard let first = DayKey.date(String(key.prefix(7)) + "-01") else { return }
        let offset = (cal.component(.weekday, from: first) + 5) % 7
        calendarDays = (0..<42).compactMap { i in
            guard let date = cal.date(byAdding: .day, value: i - offset, to: first) else { return nil }
            let id = DayKey.key(date)
            return CalendarDay(date: date, id: id, seconds: log.seconds(on: id),
                               inMonth: id.prefix(7) == key.prefix(7))
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            RecallPicker(items: MemoryScope.allCases, selection: $scope, label: { $0.rawValue })
            Spacer(minLength: 1)
            if !m.recordListening {
                Button("继续记录") { m.setRecording(true) }
                    .buttonStyle(.plain).foregroundColor(RecallStyle.green)
            }
            RecallButton(title: "今天", symbol: "calendar") {
                selected = Date()
                scope = .day
            }
            let empty = period?.summary.songs.isEmpty != false
            RecallButton(title: "导出 PDF", symbol: "square.and.arrow.up") {
                m.saveMemoryBook(scope: scope, date: selected)
            }.disabled(empty).opacity(empty ? 0.48 : 1)
        }
    }

    @ViewBuilder
    private func overview(_ current: MemoryPeriod, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 13) {
            navigator
            if scope == .day || scope == .month {
                calendar(compact: compact)
                HStack(spacing: 8) {
                    Circle().fill(RecallStyle.green).frame(width: 5, height: 5)
                    Text("圆点越大，听歌越久").font(.system(size: 12))
                    Spacer()
                    let days = calendarDays.filter { $0.inMonth && $0.seconds > 0 }.count
                    Text("听歌 \(days) 天").font(.system(size: 12)).monospacedDigit()
                }.foregroundColor(RecallStyle.muted).frame(height: 26)
            } else {
                bars(current)
            }
        }.frame(maxHeight: .infinity, alignment: .top)
    }

    private var navigator: some View {
        let year = String(key.prefix(4))
        let month = Int(key.dropFirst(5).prefix(2)) ?? 1
        let monthLabel = scope == .year ? "\(year) 年" : "\(year) 年 \(month) 月"
        let canAdvance = scope == .year ? key.prefix(4) < today.prefix(4) : key.prefix(7) < today.prefix(7)
        return HStack(spacing: 8) {
            Text(monthLabel).font(.system(size: 19, weight: .semibold))
            Spacer()
            ListTool("chevron.left", scope == .year ? "上一年" : "上个月", 13) { move(-1) }
                .disabled(year == "0001" && (month == 1 || scope == .year))
            ListTool("chevron.right", scope == .year ? "下一年" : "下个月", 13) { move(1) }
                .disabled(!canAdvance).opacity(canAdvance ? 1 : 0.32)
        }.buttonStyle(.plain).frame(height: 32).padding(.horizontal, 5)
    }

    private func move(_ offset: Int) {
        let unit: Calendar.Component = scope == .year ? .year : .month
        guard let date = DayKey.calendar.date(byAdding: unit, value: offset, to: selected) else { return }
        selected = min(Date(), date)
    }

    private func calendar(compact: Bool) -> some View {
        let peak = max(1, calendarDays.filter(\.inMonth).map(\.seconds).max() ?? 0)
        return VStack(spacing: 3) {
            HStack(spacing: 0) {
                ForEach(["一","二","三","四","五","六","日"], id: \.self) { weekday in
                    Text(weekday).font(.system(size: 12)).foregroundColor(RecallStyle.muted)
                        .frame(maxWidth: .infinity)
                }
            }.frame(height: 19)
            GeometryReader { area in
                let cell = max(24, area.size.height / 6)
                let size = min(43, cell - 1, area.size.width / 7 - 2)
                VStack(spacing: 0) {
                    ForEach(0..<6, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(calendarDays.dropFirst(7 * row).prefix(7)) { day in
                                dayCell(day, size: size, peak: peak, compact: compact)
                            }
                        }.frame(height: cell)
                    }
                }
            }
        }
    }

    private func dayCell(_ day: CalendarDay, size: CGFloat, peak: Double, compact: Bool) -> some View {
        let chosen = scope == .day && day.id == key
        let current = day.id == today
        let disabled = day.id > today && day.seconds == 0
        let dot = CGFloat(3 + 3 * sqrt(min(1, day.seconds / peak)))
        let color = chosen ? Color.white : (current ? RecallStyle.green : RecallStyle.ink)
        return Button {
            selected = day.date
            scope = .day
        } label: {
            ZStack {
                Circle().fill(chosen ? RecallStyle.green : .clear)
                if current && !chosen { Circle().strokeBorder(RecallStyle.green.opacity(0.7), lineWidth: 1) }
                Text(String(Int(day.id.suffix(2)) ?? 0))
                    .font(.system(size: compact ? 13 : 15, weight: chosen || current ? .semibold : .regular))
                    .foregroundColor(color).offset(y: day.seconds > 0 ? -2 : 0)
                if day.seconds > 0 {
                    Circle().fill(chosen ? Color.white : RecallStyle.green)
                        .frame(width: dot, height: dot).offset(y: size * 0.31)
                }
            }.frame(width: size, height: size)
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(disabled)
        .opacity(disabled ? 0.26 : (day.inMonth ? 1 : 0.46))
        .help(day.id + "   " + RecallStyle.duration(day.seconds))
        .accessibilityLabel("\(day.id)，听歌 \(RecallStyle.duration(day.seconds))")
    }

    private func bars(_ current: MemoryPeriod) -> some View {
        let peak = max(1, current.bars.map(\.seconds).max() ?? 0)
        return GeometryReader { area in
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(current.bars) { month in
                    monthBar(month, peak: peak, height: max(16, area.size.height - 43))
                }
            }
        }
    }

    private func monthBar(_ bar: MemoryPeriod.Interval, peak: Double, height: CGFloat) -> some View {
        let disabled = bar.id > today.prefix(7) && bar.seconds == 0
        return Button {
            guard let date = DayKey.date(bar.id + "-01") else { return }
            selected = date
            scope = .month
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 4).fill(RecallStyle.green.opacity(0.07))
                    RoundedRectangle(cornerRadius: 4).fill(RecallStyle.green)
                        .frame(height: bar.seconds > 0 ? max(2, height * CGFloat(bar.seconds / peak)) : 0)
                }.frame(height: max(4, height))
                Text(String(bar.label.prefix { $0 != " " })).font(.system(size: 11))
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.35 : 1)
        .help("\(bar.id)   \(RecallStyle.duration(bar.seconds))")
    }

    private func report(_ current: MemoryPeriod, compact: Bool) -> some View {
        let summary = current.summary
        let available = summary.songs.map(\.id).filter { m.library.rows[$0]?.canPlay == true }
        let source = "memory." + current.start + "." + current.end
        let details = "\(RecallStyle.duration(summary.seconds))   ·   \(summary.songs.count) 首"
        return VStack(alignment: .leading, spacing: compact ? 9 : 14) {
            HStack(spacing: 7) {
                Text(current.title).font(.system(size: compact ? 17 : 20, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.74)
                Spacer(minLength: 1)
                if let first = available.first {
                    RecallButton(title: scope == .day ? "重听这天" : "重听", symbol: "play.fill", filled: true) {
                        m.playSelection(available, startingAt: first, source: source)
                    }.help("按听歌时长播放其中 \(available.count) 首可用歌曲")
                }
            }
            Text(scope == .day ? details : "\(summary.dayCount) 天   ·   " + details)
                .lineLimit(1).minimumScaleFactor(0.75)
                .font(.system(size: 13)).foregroundColor(RecallStyle.muted)
            Rectangle().fill(RecallStyle.green.opacity(0.16)).frame(height: 1)
            if summary.songs.isEmpty {
                Text(m.recordListening ? "这段时间还没有听歌记录" : "听歌记录已暂停")
                    .foregroundColor(RecallStyle.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(summary.songs) { song in
                            RecallTrack(id: song.id, seconds: song.seconds, compact: compact) {
                                if m.currentTrack.id == song.id && (m.playing || m.opening) { m.togglePlay() }
                                else { m.playSelection(available, startingAt: song.id, source: source) }
                            }
                        }
                    }.padding(.trailing, 8)
                }.id(source)
            }
        }
    }
}

