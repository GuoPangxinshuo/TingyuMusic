import Foundation
import AVFoundation
import Accelerate

// Read a few short sections on demand. Measurements are local, keyed to
// the actual file revision, and discarded with the player.
enum SongBalance {
    private static let reader = DispatchQueue(label: "studio.afterclass.level", qos: .utility)
    private static var cache = [URL: (NextSong.Stamp, Float)]()
    final class Request {}

    static func measure(_ url: URL, for request: Request, result: @escaping (Float) -> Void) {
        reader.async { [weak request] in
            guard request != nil, let stamp = NextSong.Stamp(url) else { return }
            let gain: Float
            if let saved = cache[url], saved.0 == stamp {
                gain = saved.1
            } else {
                guard let value = try? analyze(url, cancelled: { request == nil }),
                      request != nil, NextSong.Stamp(url) == stamp else { return }
                gain = value
                if cache.count >= 256 { cache.removeAll(keepingCapacity: true) }
                cache[url] = (stamp, gain)
            }
            DispatchQueue.main.async { [weak request] in
                if request != nil { result(gain) }
            }
        }
    }

    static func analyze(_ url: URL, cancelled: () -> Bool) throws -> Float? {
        let track = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = track.processingFormat
        guard track.length > 0, (1...8).contains(format.channelCount),
              (4000...384000).contains(format.sampleRate) else { return nil }
        let size = min(track.length, 48_000, Int64(format.sampleRate * 0.8))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size)),
              let samples = buffer.floatChannelData else { return nil }
        var sections = [Float]()
        for fraction in [0.15, 0.38, 0.56, 0.72, 0.85] {
            if cancelled() { return nil }
            track.framePosition = Int64(Double(track.length - size) * fraction)
            try track.read(into: buffer, frameCount: AVAudioFrameCount(size))
            if buffer.frameLength == 0 { continue }
            var meanSquare = Float.zero
            for channel in 0..<Int(format.channelCount) {
                var rms = Float.zero
                vDSP_rmsqv(samples[channel], 1, &rms, vDSP_Length(buffer.frameLength))
                meanSquare += rms * rms
            }
            let rms = sqrtf(meanSquare / Float(format.channelCount))
            if rms.isFinite && rms > 0.001 { sections.append(rms) }
            if track.length == size { break }
        }
        // Ignore a quiet intro and a single unusually loud transient.
        guard !sections.isEmpty else { return 1 }
        let level = sections.sorted()[sections.count * 2 / 3]
        return min(1, max(0.16, 0.10 / level))
    }
}

// A single short-lived clock drives both the overlap and the transition
// into a newly measured level. No listener, timer or audio tap runs at rest.
final class SongFader {
    private weak var current: SongOutput?
    private var previous: SongOutput?
    private var timer: DispatchSourceTimer?
    private var blendBegan = 0.0
    private var blendDuration = 0.0
    private var previousGain: Float = 1
    private var gain: Float = 1
    private var fromGain: Float = 1
    private var targetGain: Float = 1
    private var gainBegan = 0.0
    private var master: Float = 0
    private var measurement: SongBalance.Request?
    private var leveling = false
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var blending: Bool { previous != nil }

    deinit { timer?.cancel(); previous?.stop() }

    func attach(_ output: SongOutput, data: RoomState, overlap: TimeInterval, measured: Float?) {
        finishBlend()
        if overlap > 0 {
            previous = current
            previousGain = gain
            blendBegan = now
            blendDuration = overlap
        }
        current = output
        measurement = nil
        // A prefetched track begins at its measured level, including the first beat.
        leveling = data.extras.sound.leveling && measured != nil
        gain = leveling ? (measured ?? 1) : 1
        targetGain = gain
        update(data)
    }
    func replace(_ output: SongOutput) {
        current = output
        render()
    }
    func clear() {
        current = nil
        measurement = nil
        leveling = false
        finishBlend()
        stopClock()
    }
    func finishBlend() {
        previous?.stop()
        previous = nil
        render()
    }

    func update(_ data: RoomState) {
        master = runQA || data.isMuted ? 0 : Float(data.volume)
        let enabled = data.extras.sound.leveling
        if enabled != leveling, let output = current {
            leveling = enabled
            measurement = nil
            if enabled, let url = (output as? AVAudioPlayer)?.url ?? (output as? TonePlayer)?.fileURL {
                let request = SongBalance.Request()
                measurement = request
                SongBalance.measure(url, for: request) { [weak self] value in
                    self?.setGain(value)
                }
            } else {
                setGain(1)
            }
        }
        render()
    }
    private func setGain(_ next: Float) {
        fromGain = gain
        targetGain = next
        gainBegan = now
        if current?.isPlaying != true { gain = next }
        render()
    }
    private func render() {
        let time = now
        if gain != targetGain {
            let weight = Float(min(1, (time - gainBegan) / 0.46))
            gain = weight >= 1 ? targetGain : fromGain + (targetGain - fromGain) * weight
        }
        if let tail = previous {
            let angle = min(1, (time - blendBegan) / blendDuration) * .pi / 2
            if angle >= .pi / 2 || !tail.isPlaying {
                tail.stop()
                previous = nil
            } else {
                tail.volume = master * previousGain * Float(cos(angle))
                current?.volume = master * gain * Float(sin(angle))
            }
        }
        if previous == nil { current?.volume = master * gain }
        if previous == nil && gain == targetGain {
            stopClock()
        } else if timer == nil {
            let clock = DispatchSource.makeTimerSource(queue: .main)
            clock.schedule(deadline: .now() + .milliseconds(25), repeating: .milliseconds(25),
                           leeway: .milliseconds(3))
            clock.setEventHandler { [weak self] in self?.render() }
            timer = clock
            clock.resume()
        }
    }
    private func stopClock() {
        timer?.cancel()
        timer = nil
    }
}
