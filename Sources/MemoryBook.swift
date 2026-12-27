import AppKit
import UniformTypeIdentifiers

enum MemoryScope: String, CaseIterable {
    case day = "日历"
    case month = "月报"
    case year = "年报"
}

struct MemoryPeriod {
    struct Interval: Identifiable {
        let id: String
        let label: String
        let seconds: Double
    }

    let title: String
    let start: String
    let end: String
    let summary: ListeningSummary
    let bars: [Interval]

    init(log: ListeningLog, scope: MemoryScope, date: Date) {
        let calendar = DayKey.calendar
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = parts.year ?? 2026
        let month = parts.month ?? 1
        let day = parts.day ?? 1
        let first: String
        let last: String
        let label: String
        var slots: [(String, String)] = []
        let monthKey = String(format: "%04d-%02d", year, month)
        let monthDays = calendar.range(of: .day, in: .month, for: date)?.count ?? 31
        switch scope {
        case .day:
            let key = DayKey.key(date)
            let report = log.summary(.today, now: date)
            start = key
            end = key
            title = "\(year) 年 \(month) 月 \(day) 日"
            summary = report
            bars = report.bins.map { Interval(id: $0.id, label: $0.label + ":00", seconds: $0.seconds) }
            return
        case .month:
            first = monthKey + "-01"
            last = monthKey + "-\(monthDays)"
            label = "\(year) 年 \(month) 月"
            for number in 1...monthDays {
                slots.append((monthKey + String(format: "-%02d", number), "\(number)"))
            }
        case .year:
            first = String(format: "%04d-01-01", year)
            last = String(format: "%04d-12-31", year)
            label = "\(year) 年"
            for number in 1...12 {
                slots.append((String(format: "%04d-%02d", year, number), "\(number) 月"))
            }
        }
        let report = log.review(from: first, through: last)
        var totals = [String: Double]()
        for day in report.bins {
            let key = scope == .month ? day.id : String(day.id.prefix(7))
            totals[key, default: 0] += day.seconds
        }
        title = label
        start = first
        end = last
        summary = report
        bars = slots.map { Interval(id: $0.0, label: $0.1, seconds: totals[$0.0] ?? 0) }
    }
}

// Capture the report once before presenting the save sheet. A song ending
// while it is open won't change the rankings or totals halfway through a PDF.
struct MemoryBook {
    struct Line {
        let song: String
        let artist: String
        let duration: String
    }
    struct Page {
        let period: MemoryPeriod
        let lines: [Line]
    }
    let pages: [Page]

    static func report(_ m: Home, scope: MemoryScope, date: Date) -> MemoryBook {
        let log = m.listeningClock.snapshot(m.data.listeningLog) ?? ListeningLog()
        let library = m.library
        let period = MemoryPeriod(log: log, scope: scope, date: date)
        let tracks = period.summary.songs.prefix(10).map { rank -> Line in
            let row = library.rows[rank.id] ?? library.bins[rank.id]
            return Line(song: row?.title ?? "已移除的歌曲", artist: row?.artist ?? "",
                        duration: RecallStyle.clock(rank.seconds))
        }
        return MemoryBook(pages: [Page(period: period, lines: tracks)])
    }

    func pdf() -> Data? {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let bytes = NSMutableData()
        guard let consumer = CGDataConsumer(data: bytes as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        for (index, page) in pages.enumerated() {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            draw(page, index: index, context: context)
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
        return bytes.length > 0 ? bytes as Data : nil
    }

    private func draw(_ page: Page, index: Int, context: CGContext) {
        let ink = NSColor(srgbRed: 0.07, green: 0.18, blue: 0.22, alpha: 1)
        let soft = NSColor(srgbRed: 0.23, green: 0.36, blue: 0.40, alpha: 1)
        let sea = NSColor(srgbRed: 0, green: 0.38, blue: 0.34, alpha: 1)
        let tint = NSColor(srgbRed: 0.88, green: 0.95, blue: 0.94, alpha: 1)
        func text(_ value: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat,
                  _ color: NSColor, _ weight: NSFont.Weight = .regular) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
            let safe = value.components(separatedBy: .newlines).joined(separator: " ")
            (safe as NSString).draw(in: CGRect(x: x, y: y, width: width, height: size * 1.6), withAttributes: attrs)
        }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        let period = page.period
        let stats = period.summary
        rect(0, 606, 595, 236, tint)
        text("听屿音乐    /    听歌报告", 44, 787, 480, 12, sea, .medium)
        text(period.title, 43, 728, 515, 27, ink, .semibold)
        let days = period.start == period.end ? "" : "    ·    \(stats.dayCount) 天"
        text("\(RecallStyle.duration(stats.seconds))\(days)    ·    \(stats.songs.count) 首",
             44, 697, 495, 15, sea, .medium)
        let step = 507 / CGFloat(max(1, period.bars.count))
        let peak = max(period.bars.map(\.seconds).max() ?? 0, 1)
        for (i, bar) in period.bars.enumerated() {
            let x = 44 + step * CGFloat(i)
            rect(x, 636, step * 0.75, max(1, 45 * bar.seconds / peak), sea)
            if period.bars.count <= 12 || i % 6 == 0 {
                text(bar.label, x, 614, 64, 9, soft)
            }
        }
        text("听得最久的歌", 44, 550, 316, 17, sea, .semibold)
        text("听歌时长", 488, 552, 72, 11, soft)
        if page.lines.isEmpty { text("这段时间还没有听歌记录", 44, 498, 488, 13, soft) }
        for (i, item) in page.lines.enumerated() {
            let y = CGFloat(509 - i * 44)
            rect(44, y + 26, 507, 0.7, tint)
            text(String(format: "%02d", i + 1), 44, y, 29, 11, sea, .medium)
            text(item.song, 78, y, 242, 13, ink, .medium)
            text(item.artist, 327, y, 149, 11, soft)
            text(item.duration, 488, y, 69, 12, ink)
        }
        rect(44, 78, 507, 0.8, tint)
        text("听屿音乐    ·    听歌报告", 44, 45, 340, 10, soft)
        text("\(index + 1)  /  \(pages.count)", 511, 45, 52, 10, soft)
    }
}

extension Home {
    func saveMemoryBook(scope: MemoryScope, date: Date) {
        guard let window = scene?.window else { return }
        let book = MemoryBook.report(self, scope: scope, date: date)
        guard let period = book.pages.first?.period, period.summary.dayCount > 0 else {
            toast("这段时间还没有听歌记录")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.title = "保存听歌报告"
        panel.nameFieldStringValue = "听屿音乐 · \(period.title).pdf"
        panel.message = "包含听歌时长分布和按收听时长排名的前十首歌曲。"
        panel.beginSheetModal(for: window) { [weak self] reply in
            guard reply == .OK, let url = panel.url else { return }
            do {
                guard let bytes = book.pdf() else { throw CocoaError(.fileWriteUnknown) }
                try bytes.write(to: url, options: .atomic)
                self?.toast("已保存听歌报告")
            } catch {
                self?.toast("保存失败，请检查文件权限和可用空间")
            }
        }
    }
}

