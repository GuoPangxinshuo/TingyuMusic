import Foundation
import AVFoundation

// Both decks expose the clock at the source, before time stretching. The
// lyric, history, A/B and system transports always read the same clock.
protocol SongOutput: AnyObject {
    var duration: TimeInterval { get }
    var currentTime: TimeInterval { get set }
    var enableRate: Bool { get }
    var rate: Float { get set }
    var volume: Float { get set }
    var isPlaying: Bool { get }
    func play() -> Bool
    func pause()
    func stop()
}
extension AVAudioPlayer: SongOutput {}

// One graph per audible EQ deck. Only a visible compact meter requests a tap.
// A stopped graph keeps the decoder available for a subsequent seek.
final class TonePlayer: SongOutput {
    private let file: AVAudioFile
    private let engine = AVAudioEngine()
    private let source = AVAudioPlayerNode()
    private let stretch = AVAudioUnitTimePitch()
    private let filter = AVAudioUnitEQ(numberOfBands: SoundProfile.hertz.count)
    private let sampleRate: Double
    private var offset: AVAudioFramePosition = 0
    private var serial = 0
    private var scheduled = false
    private var deviceObserver: NSObjectProtocol?
    private var lastPosition: AVAudioFramePosition = 0
    var completed: ((Bool) -> Void)?

    init?(_ file: AVAudioFile, bands: [Double]) {
        let format = file.processingFormat
        guard (1...2).contains(format.channelCount), (8000...192000).contains(format.sampleRate),
              file.length > 0, file.length <= Int64(UInt32.max) else { return nil }
        self.file = file
        sampleRate = format.sampleRate
        engine.attach(source)
        engine.attach(stretch)
        engine.attach(filter)
        engine.connect(source, to: stretch, format: format)
        engine.connect(stretch, to: filter, format: format)
        engine.connect(filter, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0
        stretch.bypass = true
        for (band, hz) in zip(filter.bands, SoundProfile.hertz) {
            band.filterType = .parametric
            band.frequency = min(hz, Float(sampleRate * 0.45))
            band.bandwidth = 1
        }
        update(bands)
        deviceObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.recoverDevice() }
        }
    }
    deinit {
        if let observer = deviceObserver { NotificationCenter.default.removeObserver(observer) }
        engine.stop()
    }

    func update(_ gains: [Double]) {
        let bands = SoundProfile.valid(gains)
        // Reserve headroom for adjacent filters with positive gain.
        let peak = max(0, bands.max() ?? 0)
        filter.globalGain = -Float(peak * 1.25)
        for (index, band) in filter.bands.enumerated() {
            band.gain = Float(bands[index])
            band.bypass = bands[index] == 0 || SoundProfile.hertz[index] > Float(sampleRate * 0.45)
        }
    }
    private var observingLevel=false
    // Read the existing EQ output before master volume, never the input device.
    func observeLevel(_ block:@escaping AVAudioNodeTapBlock)->(()->Void)? {
        guard !observingLevel,isPlaying else {return nil}
        let format=filter.outputFormat(forBus:0)
        guard format.channelCount>0,format.sampleRate>0 else {return nil}
        filter.installTap(onBus:0,bufferSize:2048,format:nil,block:block)
        observingLevel=true
        return { [weak self] in
            guard let self=self,self.observingLevel else {return}
            self.filter.removeTap(onBus:0)
            self.observingLevel=false
        }
    }
    var fileURL: URL { file.url }
    let enableRate = true
    var rate: Float {
        get { stretch.rate }
        set {
            stretch.rate = newValue
            stretch.bypass = newValue == 1
        }
    }
    var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = runQA ? 0 : newValue }
    }
    var isPlaying: Bool { scheduled && engine.isRunning && source.isPlaying }
    var duration: TimeInterval { Double(file.length) / sampleRate }
    private var position: AVAudioFramePosition {
        guard scheduled, let render = source.lastRenderTime,
              let timestamp = source.playerTime(forNodeTime: render) else { return lastPosition }
        lastPosition = min(file.length, max(lastPosition, offset + timestamp.sampleTime))
        return lastPosition
    }
    var currentTime: TimeInterval {
        get { Double(position) / sampleRate }
        set {
            guard newValue.isFinite else { return }
            let restart = scheduled
            if restart { pause() }
            offset = Int64((max(0, min(duration, newValue)) * sampleRate).rounded())
            lastPosition = offset
            if restart && !play() { completed?(false) }
        }
    }
    func pause() {
        let here = position
        // stop() may complete a previous schedule asynchronously.
        serial &+= 1
        scheduled = false
        source.stop()
        engine.stop()
        offset = here
        lastPosition = here
    }
    func stop() {
        pause()
        offset = 0
        lastPosition = 0
    }
    func play() -> Bool {
        if isPlaying { return true }
        guard engine.outputNode.outputFormat(forBus: 0).channelCount > 0 else { return false }
        do { try engine.start() } catch { return false }
        if offset >= file.length { offset = 0 }
        lastPosition = offset
        serial &+= 1
        let token = serial
        let count = AVAudioFrameCount(file.length - offset)
        scheduled = true
        source.scheduleSegment(file, startingFrame: offset, frameCount: count, at: nil,
                               completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self, self.serial == token, self.scheduled else { return }
                if !self.engine.isRunning { self.recoverDevice(); return }
                self.stop()
                self.completed?(true)
            }
        }
        source.play()
        return true
    }
    private func recoverDevice() {
        guard scheduled, !engine.isRunning else { return }
        pause()
        if !play() { completed?(false) }
    }
}
