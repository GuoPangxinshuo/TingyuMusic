import Foundation

enum ListeningPeriod: String, CaseIterable {
    case today = "今天", week = "近 7 天", month = "近 30 天", all = "累计"
}

struct ListeningRank: Identifiable {
    let id: String
    let seconds: Double
}

struct ListeningBin: Identifiable {
    let id: String
    let label: String
    let detail: String
    let seconds: Double
}

struct ListeningSummary {
    let seconds: Double
    let songs: [ListeningRank]
    let bins: [ListeningBin]
    let dayCount: Int
}

struct ListeningLog: Codable, Equatable {
    // Two projections of the same listening time. Never store track metadata,
    // player positions, or a sequence of individual listening events.
    private struct Day: Codable, Equatable {
        var hours = [Double](repeating: 0, count: 24)
        var songs: [String: Double] = [:]
        var seconds: Double { hours.reduce(0, +) }

        // Clock corrections can revisit the same hour. Never let even an
        // extreme correction create a record that would reject the room.
        mutating func add(_ amount: Double, at hour: Int, for id: String) -> Double {
            guard hours.count == 24, hours.indices.contains(hour),
                  songs[id] != nil || songs.count < 86_400 else { return 0 }
            let accepted = min(amount, 10_800 - hours[hour], 172_800 - seconds,
                               172_800 - (songs[id] ?? 0))
            guard accepted > 0 else { return 0 }
            hours[hour] += accepted
            songs[id, default: 0] += accepted
            return accepted
        }

        var valid: Bool {
            guard hours.count == 24, hours.allSatisfy({ (0...10_800).contains($0) }),
                  !songs.isEmpty, songs.count <= 86_400,
                  songs.allSatisfy({ ListeningLog.trackID($0.key) && $0.value > 0 && $0.value <= 172_800 })
            else { return false }
            // Allow clock changes and rounding differences between sums.
            let total = seconds
            return total > 0 && total <= 172_800.00001 && abs(total - songs.values.reduce(0, +)) < 0.0001
        }
    }

    private var days: [String: Day] = [:]
    private(set) var totalSeconds: Double = 0
    private enum CodingKeys: CodingKey { case days }

    init() {}

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        days = try fields.decode([String: Day].self, forKey: .days)
        totalSeconds = days.values.reduce(0) { $0 + $1.seconds }
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.days == rhs.days }

    private static func trackID(_ id: String) -> Bool {
        guard id.utf8.count <= 36 else { return false }
        // Keep the time earned on discontinued recordings in the hourly totals.
        return Mix.retiredIDs.contains(id) || Mix.builtins.contains(where: { $0.id == id }) ||
            (id.utf8.count == 36 && UUID(uuidString: id) != nil)
    }

    var valid: Bool {
        days.count <= 36_600 && days.allSatisfy { DayKey.date($0.key) != nil && $0.value.valid }
    }

    // The interval is [ending - seconds, ending). Walk absolute hour boundaries
    // so a repeated local hour shares a slot and a skipped hour stays empty.
    mutating func credit(_ id: String, seconds: Double, ending: Date) {
        guard seconds > 0, seconds <= 86_400, Self.trackID(id),
              (-62_135_510_400.0..<253_402_214_400.0).contains(ending.timeIntervalSince1970) else { return }
        let calendar = DayKey.calendar
        var cursor = ending.addingTimeInterval(-seconds)
        var remaining = seconds
        while cursor < ending, remaining > 0 {
            guard let next = calendar.dateInterval(of: .hour, for: cursor)?.end, next > cursor else { return }
            let amount = next >= ending ? remaining : min(remaining, next.timeIntervalSince(cursor))
            let key = DayKey.key(cursor)
            let hour = calendar.component(.hour, from: cursor)
            if days[key] != nil || (days.count < 36_600 && DayKey.date(key) != nil) {
                totalSeconds += days[key, default: Day()].add(amount, at: hour, for: id)
            }
            remaining -= amount
            cursor = next
        }
    }

    func summary(_ period: ListeningPeriod, now: Date) -> ListeningSummary {
        let current = DayKey.key(now)
        // Travelling west can make yesterday's local date appear in the future.
        let today = period == .all ? max(current, days.keys.max() ?? current) : current
        var tracks: [String: Double] = [:]
        var played = 0
        func include(_ key: String) -> Double {
            guard let day = days[key] else { return 0 }
            played += 1
            for (id, time) in day.songs where !Mix.retiredIDs.contains(id) { tracks[id, default: 0] += time }
            return day.seconds
        }

        let bins: [ListeningBin]
        if period == .today {
            _ = include(today)
            let hours = days[today]?.hours ?? Day().hours
            bins = hours.enumerated().map { hour, time in
                ListeningBin(id: "\(today)-\(hour)", label: String(format: "%02d", hour),
                             detail: String(format: "%02d:00–%02d:00", hour, hour + 1), seconds: time)
            }
        } else {
            let calendar = DayKey.calendar
            let end = DayKey.date(today) ?? now
            var count = period == .week ? 7 : 30
            if period == .all {
                let first = days.keys.min().flatMap(DayKey.date) ?? end
                count = max(1, (calendar.dateComponents([.day], from: first, to: end).day ?? 0) + 1)
            }
            if count <= 210 {
                // Recent periods require only 7 or 30 dictionary lookups, even
                // with years of stored history.
                let step = count <= 30 ? 1 : 7
                let offsets = (1 - count)...0
                let dates: [Date] = offsets.compactMap { calendar.date(byAdding: .day, value: $0, to: end) }
                func stamp(_ date: Date, short: Bool) -> String {
                    let m = calendar.component(.month, from: date), d = calendar.component(.day, from: date)
                    return short ? "\(m)/\(d)" : "\(m) 月 \(d) 日"
                }
                bins = stride(from: 0, to: dates.count, by: step).map { i in
                    let last = min(i + step, dates.count) - 1
                    let detail = stamp(dates[i], short: false) +
                        (i == last ? "" : "至" + stamp(dates[last], short: false))
                    let seconds = dates[i...last].reduce(0.0) { $0 + include(DayKey.key($1)) }
                    return ListeningBin(id: DayKey.key(dates[i]), label: stamp(dates[i], short: true),
                                        detail: detail, seconds: seconds)
                }
            } else {
                bins = historicalBins(through: today, include: include)
            }
        }
        var songs: [ListeningRank] = tracks.map { ListeningRank(id: $0.key, seconds: $0.value) }
        songs.sort { a, b in
            if a.seconds == b.seconds { return a.id < b.id }
            return a.seconds > b.seconds
        }
        return ListeningSummary(seconds: bins.reduce(0) { $0 + $1.seconds }, songs: songs,
                                bins: bins, dayCount: played)
    }

    // For long histories, group by calendar months, years, or multiple years.
    // Walk only recorded days, including gaps as zero-height bins.
    private func historicalBins(through today: String, include: (String) -> Double) -> [ListeningBin] {
        let keys = days.keys.filter { $0 <= today }.sorted()
        guard let first = keys.first else { return [] }
        func year(_ key: String) -> Int { Int(key.prefix(4)) ?? 0 }
        func month(_ key: String) -> Int { year(key) * 12 + (Int(key.dropFirst(5).prefix(2)) ?? 1) - 1 }
        let monthly = month(today) - month(first) < 30
        let index = monthly ? month : year
        let start = index(first), end = index(today)
        let step = (end - start) / 30 + 1
        var totals = [Double](repeating: 0, count: (end - start) / step + 1)
        for key in keys { totals[(index(key) - start) / step] += include(key) }
        return totals.enumerated().map { i, time in
            let startIndex = start + step * i, last = min(end, startIndex + step - 1)
            if monthly {
                let y = startIndex / 12, m = startIndex % 12 + 1
                return ListeningBin(id: "\(y)-\(m)", label: String(format: "%02d/%d", y % 100, m),
                                    detail: "\(y) 年 \(m) 月", seconds: time)
            }
            let detail = startIndex == last ? "\(last) 年" : "\(startIndex) 至 \(last) 年"
            return ListeningBin(id: String(startIndex), label: String(startIndex), detail: detail, seconds: time)
        }
    }
}

extension ListeningLog {
    // The civil date was recorded when the music played. Comparing ISO day
    // keys preserves that date if a trip has since changed the time zone.
    func review(from first: String, through last: String) -> ListeningSummary {
        var tracks = [String: Double]()
        var bins = [ListeningBin]()
        for (key, day) in days where key >= first && key <= last {
            for (id, seconds) in day.songs where !Mix.retiredIDs.contains(id) { tracks[id, default: 0] += seconds }
            bins.append(ListeningBin(id: key, label: String(key.suffix(2)), detail: key, seconds: day.seconds))
        }
        bins.sort { $0.id < $1.id }
        var songs: [ListeningRank] = []
        for (id, seconds) in tracks {
            songs.append(ListeningRank(id:id, seconds:seconds))
        }
        songs.sort { left, right in
            if left.seconds == right.seconds {return left.id < right.id}
            return left.seconds > right.seconds
        }
        return ListeningSummary(seconds: bins.reduce(0) { $0 + $1.seconds }, songs: songs,
                                bins: bins, dayCount: bins.count)
    }

    func seconds(on key: String) -> Double { days[key]?.seconds ?? 0 }
}

