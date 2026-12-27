import Foundation
import AVFoundation
import Accelerate
import Darwin
import Combine

struct SignalFrame {
    let bands: [Float]
    let left, right, correlation: Float
}

// Only the compact display values survive decoding. The playhead can jump
// in either direction without touching the file, decoder or audio output.
struct SignalData {
    let duration, sampleRate: Double
    let channels: Int
    let waveform: [Float]
    let envelope: [Float]
    let bandEdges: [Double]
    var lowHz: Double { bandEdges[0] }
    var highHz: Double { bandEdges[Self.bandCount] }
    fileprivate let interval: Double
    fileprivate let rows: [UInt8]
    static let bandCount = 32
    fileprivate static let stride = bandCount + 3

    func frame(at seconds: Double) -> SignalFrame {
        let width = Self.stride, last = rows.count / width - 1
        let time = seconds.isFinite ? seconds : 0
        let position = min(Double(last), max(0, time / interval - 0.5))
        let a = Int(position) * width, b = min(last * width, a + width)
        let fraction = Float(position - floor(position))
        func value(_ index: Int) -> Float {
            let first = Float(rows[a + index])
            return first + fraction * (Float(rows[b + index]) - first)
        }
        return SignalFrame(bands: (0..<Self.bandCount).map { value($0) / 255 },
                           left: value(width - 3) / 255, right: value(width - 2) / 255,
                           correlation: (value(width - 1) - 127) / 127)
    }
}

// UI requests are main-thread only. The queue is shared across remounted
// views. Dropping the request token also invalidates queued UI updates.
final class SignalScan: ObservableObject {
    @Published private(set) var data: SignalData?
    @Published private(set) var preview: SignalData?
    @Published private(set) var progress = 0.0
    @Published private(set) var error: String?

    private final class Request {}
    private var request: Request?
    private static let worker = DispatchQueue(label: "studio.afterclass.signal", qos: .utility,
                                              autoreleaseFrequency: .workItem)
    private struct Stamp: Equatable {
        let path: String
        let size, node: UInt64
        let date: Date

        init?(_ url: URL) {
            guard url.isFileURL,
                  let info = try? FileManager.default.attributesOfItem(atPath: url.path),
                  info[.type] as? FileAttributeType == .typeRegular,
                  let size = info[.size] as? NSNumber, size.uint64Value > 0,
                  let node = info[.systemFileNumber] as? NSNumber,
                  let date = info[.modificationDate] as? Date else { return nil }
            path = url.path
            self.size = size.uint64Value
            self.node = node.uint64Value
            self.date = date
        }
    }
    // Accessed only on worker. Cache one file, including after the view closes.
    private static var cached: (Stamp, SignalData)?

    func cancel() {
        request = nil
        data = nil
        preview = nil
        progress = 0
        error = nil
    }

    func start(_ url: URL) {
        cancel()
        let ticket = Request()
        request = ticket
        Self.worker.async { [weak self, weak ticket] in
            guard ticket != nil else { return }
            let result: SignalData?
            if let stamp = Stamp(url) {
                if let cached = Self.cached, cached.0 == stamp {
                    result = cached.1
                } else if let scan = try? SignalReader.read(url, cancelled: { ticket == nil }, progress: { amount, partial in
                    DispatchQueue.main.async { [weak self, weak ticket] in
                        guard ticket != nil else { return }
                        self?.preview = partial
                        self?.progress = amount
                    }
                }), ticket != nil, Stamp(url) == stamp {
                    Self.cached = (stamp, scan)
                    result = scan
                } else { result = nil }
            } else { result = nil }
            DispatchQueue.main.async { [weak self, weak ticket] in
                guard let self = self, let ticket = ticket, ticket === self.request else { return }
                self.request = nil
                self.progress = result == nil ? 0 : 1
                self.data = result
                self.preview = nil
                if result == nil { self.error = "暂时无法分析这首歌的音频" }
            }
        }
    }
}

private enum SignalReader {
    enum Failure: Error { case invalid }
    // Keep at most 1.1 MiB of rows. Long recordings group adjacent windows.
    static let maxRows = 32_768

    static func read(_ url: URL, cancelled: () -> Bool, progress: (Double, SignalData) -> Void) throws -> SignalData {
        if cancelled() { throw CancellationError() }
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        if cancelled() { throw CancellationError() }
        let format = file.processingFormat, rate = format.sampleRate
        let channels = Int(format.channelCount), total = Int(file.length)
        guard (4000...768000).contains(rate), (1...32).contains(channels),
              total > 0, total <= Int.max / 4096 else { throw Failure.invalid }
        let power = Int(log2(rate / 20).rounded())
        let size = 1 << power
        let windows = (total + size - 1) / size
        let group = (windows + maxRows - 1) / maxRows
        guard !cancelled(), let fft = SignalFFT(power: power, rate: rate),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size)),
              let pcm = buffer.floatChannelData else { throw Failure.invalid }

        var rows = [UInt8]()
        rows.reserveCapacity(((windows + group - 1) / group) * SignalData.stride)
        let span = (total + 1535) / 1536
        var waveform = [Float](repeating: 0, count: (total + span - 1) / span)
        var energy = [Float](repeating: 0, count: waveform.count)
        var offset = 0, accumulated = 0
        var pacing = ReaderPace()
        var lastUpdate = ProcessInfo.processInfo.systemUptime
        let boundaries=fft.edges.map { Double($0) * rate / Double(size) }
        // Preview arrays keep their full time axis. Only completed FFT rows
        // are shown, so seeking into unread audio never shows a frozen frame.
        func snapshot(final: Bool) -> SignalData {
            let used = (offset + span - 1) / span
            var levels = [Float](repeating: 0, count: waveform.count)
            var strongest: Float = 0.20
            for index in 0..<used {
                let samples = min(span, offset - index * span)
                let rms = sqrtf(max(0, energy[index]) / Float(samples))
                levels[index] = rms.isFinite ? min(1, rms) : 0
                strongest = max(strongest, levels[index])
            }
            for index in 0..<used {
                levels[index] = 0.86 * (levels[index] / strongest) + 0.14 * waveform[index]
            }
            return SignalData(duration: Double(final ? offset:offset-accumulated) / rate,
                              sampleRate: rate, channels: channels,
                              waveform: waveform, envelope: levels, bandEdges: boundaries,
                              interval: Double(size * group) / rate, rows: rows)
        }
        while offset < total {
            if cancelled() { throw CancellationError() }
            try file.read(into: buffer, frameCount: AVAudioFrameCount(min(size, total - offset)))
            let count = Int(buffer.frameLength)
            if count == 0 { break }
            guard count <= min(size, total - offset) else { throw Failure.invalid }
            let left = pcm[0], right = channels == 1 ? left : pcm[1]
            var position = offset
            while position < offset + count {
                let index = position / span, start = position - offset
                let next = min((index + 1) * span, offset + count)
                let length = vDSP_Length(next - position)
                var a: Float = 0, b: Float = 0
                vDSP_maxmgv(left + start, 1, &a, length)
                if channels > 1 { vDSP_maxmgv(right + start, 1, &b, length) }
                let peak = max(a, b)
                if peak.isFinite { waveform[index] = min(1, max(waveform[index], peak)) }
                // A loud mastered track may hit full scale in nearly every
                // bucket. Keep the real peak and the average energy separate.
                var l: Float = 0, r: Float = 0
                vDSP_svesq(left + start, 1, &l, length)
                if channels > 1 { vDSP_svesq(right + start, 1, &r, length) } else { r = l }
                let value = (l + r) * 0.5
                if value.isFinite { energy[index] += value }
                position = next
            }
            fft.add(left: left, right: right, count: count)
            offset += count
            accumulated += count
            if accumulated >= size * group {
                fft.appendRow(to: &rows, count: accumulated)
                accumulated = 0
            }

            // Yield even on an otherwise idle machine. Decode is serial and
            // cancellable per window, including during long high-rate FLACs.
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastUpdate >= 0.32, offset < total, !rows.isEmpty {
                progress(min(0.999, Double(offset) / Double(total)), snapshot(final: false))
                lastUpdate = now
            }
            if offset < total { pacing.yieldIfNeeded(now) }
        }
        // An incomplete file must not stretch its first few seconds over
        // the entire playhead. Lossy codecs can have a short padded tail.
        guard offset > 0, total - offset <= max(size,4096) else { throw Failure.invalid }
        if accumulated > 0 { fft.appendRow(to: &rows, count: accumulated) }
        let used = (offset + span - 1) / span
        if used < waveform.count { waveform.removeLast(waveform.count - used) }
        return snapshot(final: true)
    }
}

// Count CPU spent by this worker only. On a busy or older Mac, the OS can
// extend a 15 ms sleep into 100+ ms. Credit that wait (and I/O) instead of
// imposing another delay after every small decode burst.
private struct ReaderPace {
    private let start = ProcessInfo.processInfo.systemUptime
    private let cpuStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    private var next = 0.0
    private let share: Double
    init() {
        let info = ProcessInfo.processInfo
        let hot = info.thermalState == .serious || info.thermalState == .critical
        share = hot ? 0.20 : (info.isLowPowerModeEnabled ? 0.31 : 0.47)
        next = start + 0.018
    }
    mutating func yieldIfNeeded(_ now: Double) {
        guard now >= next else { return }
        let cpu = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) &- cpuStart) * 0.000000001
        let excess = cpu / share - (now - start)
        if excess > 0.0025 { Thread.sleep(forTimeInterval: min(0.065, excess)) }
        next = ProcessInfo.processInfo.systemUptime + 0.018
    }
}

// A Hann-windowed real FFT per channel. Summing powers keeps opposite-phase
// signals visible. Levels and correlation use unwindowed samples.
private final class SignalFFT {
    private let setup: FFTSetup
    private let power: vDSP_Length
    private let size: Int
    let edges: [Int]
    private var window, input, real, imaginary, magnitude, combined: [Float]
    private var peaks = [Float](repeating: 0, count: SignalData.bandCount)
    private var l2: Float = 0, r2: Float = 0, cross: Float = 0

    init?(power: Int, rate: Double) {
        guard let plan = vDSP_create_fftsetup(vDSP_Length(power), FFTRadix(kFFTRadix2)) else { return nil }
        setup = plan
        self.power = vDSP_Length(power)
        let n = 1 << power
        size = n
        window = [Float](repeating: 0, count: n)
        input = window
        real = [Float](repeating: 0, count: n / 2)
        imaginary = real
        magnitude = real
        combined = real
        // A shifted logarithmic scale allows each bass band at least one bin.
        var bins = [1]
        let limit = min(rate / 2, 18_000)
        for i in 1...SignalData.bandCount {
            let hz = 140 * (pow(1 + limit / 140, Double(i) / Double(SignalData.bandCount)) - 1)
            bins.append(min(n / 2, max(bins[i - 1] + 1, Int((hz * Double(n) / rate).rounded()))))
        }
        edges = bins
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_DENORM))
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    private func transform(_ samples: UnsafePointer<Float>, count: Int) {
        let half = vDSP_Length(size / 2)
        vDSP_vmul(samples, 1, window, 1, &input, 1, vDSP_Length(count))
        if count < size {
            input.withUnsafeMutableBufferPointer { p in
                vDSP_vclr(p.baseAddress! + count, 1, vDSP_Length(size - count))
            }
        }
        real.withUnsafeMutableBufferPointer { r in
            imaginary.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                input.withUnsafeBufferPointer { values in
                    values.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: Int(half)) { pairs in
                        vDSP_ctoz(pairs, 2, &split, 1, half)
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, power, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &magnitude, 1, half)
            }
        }
    }

    func add(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) {
        var a: Float = 0, b: Float = 0, c: Float = 0
        let length = vDSP_Length(count), half = vDSP_Length(size / 2)
        vDSP_svesq(left, 1, &a, length)
        transform(left, count: count)
        if left == right {
            b = a
            c = a
            vDSP_vadd(magnitude, 1, magnitude, 1, &combined, 1, half)
        } else {
            vDSP_svesq(right, 1, &b, length)
            vDSP_dotpr(left, 1, right, 1, &c, length)
            swap(&combined, &magnitude)
            transform(right, count: count)
            combined.withUnsafeMutableBufferPointer { values in
                let sum = values.baseAddress!
                vDSP_vadd(magnitude, 1, sum, 1, sum, 1, half)
            }
        }
        l2 += a
        r2 += b
        cross += c
        combined.withUnsafeBufferPointer { values in
            for i in peaks.indices {
                var peak: Float = 0
                vDSP_maxv(values.baseAddress! + edges[i], 1, &peak, vDSP_Length(edges[i + 1] - edges[i]))
                peaks[i] = max(peaks[i], peak)
            }
        }
    }

    func appendRow(to rows: inout [UInt8], count: Int) {
        // Packed-real vDSP scales by two and the Hann coherent gain is 0.5.
        // Convert mean channel power to a -72...0 dB display range.
        func level(_ energy: Float) -> UInt8 {
            guard energy.isFinite, energy > 0 else { return 0 }
            let db = 10 * log10f(energy)
            return UInt8((255 * min(1, max(0, 1 + db / 72))).rounded())
        }
        let scale = 2 / Float(size * size)
        for i in peaks.indices {
            rows.append(level(peaks[i] * scale))
            peaks[i] = 0
        }
        rows.append(level(l2 / Float(count)))
        rows.append(level(r2 / Float(count)))
        let norm = sqrtf(l2 * r2)
        let phase = norm > 0 ? cross / norm : 0
        rows.append(phase.isFinite ? UInt8((127 * (1 + min(1, max(-1, phase)))).rounded()) : 127)
        l2 = 0
        r2 = 0
        cross = 0
    }
}
