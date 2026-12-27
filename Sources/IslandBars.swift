import SwiftUI
import AppKit
import AVFoundation
import Accelerate

// If pause was clicked on the expanded island, fold the last visible
// waveform once when the compact view returns. No audio reference is kept.
final class IslandBarHold {
    static let idle:[CGFloat]=[6,14,11,5]
    static let dots=[CGFloat](repeating:IslandStroke.diameter,count:4)
    var track:String?
    var heights=dots

    func take(for id:String)->[CGFloat]? {
        defer {track=nil}
        return track==id ? heights:nil
    }
}

struct IslandBars:NSViewRepresentable {
    let mix:Mix
    let quiet:Bool
    let playing:Bool
    let track:String
    let hold:IslandBarHold
    @Environment(\.accessibilityReduceMotion) private var still

    func makeNSView(context:Context)->IslandBarView {IslandBarView(frame:.zero)}
    func updateNSView(_ view:IslandBarView,context:Context) {
        view.configure(mix,quiet:quiet,playing:playing,still:still,track:track,hold:hold)
    }
    static func dismantleNSView(_ view:IslandBarView,coordinator:()) {view.stop()}
}

// The equalizer uses AVAudioEngine instead of AVAudioPlayer. Read only the
// player's filtered samples. Never wait for the UI on an audio callback.
private final class IslandRMS {
    private let lock=NSLock()
    private var rms:Float = -1

    func receive(_ buffer:AVAudioPCMBuffer) {
        guard buffer.frameLength>0,let data=buffer.floatChannelData else {return}
        var level:Float=0
        for i in 0..<min(2,Int(buffer.format.channelCount)) {
            var channel:Float=0
            vDSP_rmsqv(data[i],vDSP_Stride(buffer.stride),&channel,vDSP_Length(buffer.frameLength))
            level=max(level,channel)
        }
        if lock.try() {rms=level;lock.unlock()}
    }

    var decibels:Float? {
        lock.lock()
        let value=rms
        lock.unlock()
        return value<0 ? nil:20*log10f(max(0.000001,value))
    }
}

// Follow one pulse. A slow average and its typical deviation keep the
// expression of a heavily compressed master without amplifying a silent tail.
struct IslandEnvelope {
    private var reference:Double?
    private var deviation=0.3
    private var trail=0.0

    mutating func targets(_ db:Double,dt:Double)->[CGFloat] {
        let delta=db-(reference ?? db)
        let scale=max(0.36,deviation*1.18)
        let gate=min(1,max(0,(db+58)/32))
        let beat=gate*max(0,0.47+0.52*tanh(delta/scale))
        if db > -58 {
            reference=(reference ?? db)+delta*(1-exp(-dt/0.36))
            deviation+=(min(abs(delta),5)-deviation)*(1-exp(-dt/0.68))
        }
        // The middle pair exchange the lead. Both shoulders stay close to
        // that same accent, even at the lower sampling rate on battery.
        let tail=trail-beat
        trail+=(-tail)*(1-exp(-dt/0.068))
        return [2.5+10*(beat+0.20*tail),2.5+19*beat,
                2.5+17*(beat+0.45*tail),2.5+9.5*(beat+0.48*tail)]
    }
}

// Continue from the last height AND velocity. Core Animation plays the
// short curve between meter reads, so the UI thread needs no display link.
struct IslandStroke {
    static let diameter:CGFloat=2.5
    static let foldDuration=0.48
    private let duration:Double
    let goal:CGFloat
    private let began:Double
    private let offset,slope,rate:CGFloat

    init(_ height:CGFloat) {
        goal=height;began=0;offset=0;slope=0;rate=0;duration=0
    }
    // A bounded Hermite segment only shortens, ending with zero velocity.
    // Resume can interrupt it at any instant using the same state(at:) API.
    init(folding old:IslandStroke,at now:Double) {
        let point=old.state(at:now)
        goal=Self.diameter
        began=now
        duration=Self.foldDuration
        offset=max(0,point.height-goal)
        slope=min(0,max(-offset,point.velocity*CGFloat(duration)))
        rate=0
    }
    init(from old:IslandStroke,to height:CGFloat,at now:Double,waking:Bool=false) {
        let point=old.state(at:now)
        goal=height
        began=now
        rate=height>point.height ? (waking ? 16:36):24
        duration=waking ? 0.44:0.25
        offset=point.height-height
        slope=point.velocity+rate*offset
    }
    func state(at time:Double)->(height:CGFloat,velocity:CGFloat) {
        let t=max(0,time-began)
        guard t<duration else {return (goal,0)}
        if rate==0 {
            let u=CGFloat(t/duration),v=1-u
            let h=goal+v*v*(offset*(1+2*u)+slope*u)
            let velocity=v*(slope*(1-3*u)-6*offset*u)/CGFloat(duration)
            return (h,velocity)
        }
        let decay=exp(-rate*t)
        let distance=offset+slope*t
        let h=goal+distance*decay
        if h<=2.5 || h>=22 {return (min(22,max(2.5,h)),0)}
        return (h,(slope-rate*distance)*decay)
    }
    func apply(to bar:CALayer,quiet:Bool) {
        let curve=CAKeyframeAnimation(keyPath:"bounds.size.height")
        curve.duration=duration
        curve.beginTime=bar.convertTime(began,from:nil)
        curve.calculationMode = .linear
        curve.timingFunction=CAMediaTimingFunction(name:.linear)
        let steps=Int(ceil(duration*(quiet ? 30:60)))
        curve.values=(0...steps).map {i -> NSNumber in
            let time=began+duration*Double(i)/Double(steps)
            return NSNumber(value:Double(state(at:time).height))
        }
        if quiet {curve.preferredFrameRateRange=CAFrameRateRange(minimum:15,maximum:30,preferred:30)}
        bar.bounds.size.height=goal
        bar.add(curve,forKey:"pulse")
    }
}

final class IslandBarView:NSView {
    private let bars=(0..<4).map { _ in CALayer() }
    private weak var mix:Mix?
    private weak var source:SongOutput?
    private var releaseMeter:(()->Void)?
    private var liveLevel:IslandRMS?
    private var timer:Timer?
    private var envelope=IslandEnvelope()
    private var strokes=IslandBarHold.dots.map {IslandStroke($0)}
    private var hold:IslandBarHold?
    private var track=""
    private var lastSample:TimeInterval?
    private var interval:Double=0
    private var active=false

    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true
        for (i,bar) in bars.enumerated() {
            bar.backgroundColor=rgb(0xbcece2)
            bar.cornerRadius=IslandStroke.diameter/2
            bar.bounds=CGRect(x:0,y:0,width:IslandStroke.diameter,height:strokes[i].goal)
            bar.position=CGPoint(x:2.25+CGFloat(i)*4.5,y:12)
            layer?.addSublayer(bar)
        }
    }
    required init?(coder:NSCoder) {fatalError()}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window==nil {stop()} else {start()}
    }
    deinit {timer?.invalidate();releaseMeter?()}

    func configure(_ mix:Mix,quiet:Bool,playing:Bool,still:Bool,track:String,hold:IslandBarHold) {
        let changed=self.track != track || self.hold !== hold
        var returning=false
        if changed {
            stop()
            self.track=track
            self.hold=hold
            let prior=hold.take(for:track)
            returning=prior != nil
            freeze(prior ?? IslandBarHold.dots)
        }
        let wasActive=active
        self.mix=mix
        active=playing && !still
        interval=quiet ? 0.125:0.08
        if still {
            stopSampling()
            freeze(playing ? IslandBarHold.idle:IslandBarHold.dots)
        } else if playing {
            start()
        } else if wasActive || returning {
            stopSampling()
            fold()
        } else if !changed && strokes.contains(where:{$0.goal != IslandStroke.diameter}) {
            // Reduced motion was switched off while the player was paused.
            freeze(IslandBarHold.dots)
        }
    }
    private func start() {
        guard window != nil,interval>0,active else {return}
        if timer?.timeInterval==interval {return}
        timer?.invalidate()
        let clock=Timer(timeInterval:interval,repeats:true) { [weak self] timer in
            guard let self=self else {timer.invalidate();return}
            self.sample()
        }
        clock.tolerance=interval*0.15
        RunLoop.main.add(clock,forMode:.common)
        timer=clock
        sample()
    }
    func stop() {
        guard timer != nil else {return}
        let now=CACurrentMediaTime()
        let heights=strokes.map{$0.state(at:now).height}
        hold?.track=track
        hold?.heights=heights
        stopSampling()
        freeze(heights)
    }
    private func stopSampling() {
        guard let timer=timer else {return}
        timer.invalidate()
        self.timer=nil
        detach()
    }
    private func fold() {
        // One transaction, no idle timer or delayed completion. A fresh
        // meter reading replaces "pulse" directly if playback resumes.
        let now=CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i,bar) in bars.enumerated() {
            strokes[i]=IslandStroke(folding:strokes[i],at:now)
            strokes[i].apply(to:bar,quiet:interval>0.1)
        }
        CATransaction.commit()
    }
    private func freeze(_ heights:[CGFloat]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i,bar) in bars.enumerated() {
            bar.removeAnimation(forKey:"pulse")
            strokes[i]=IslandStroke(heights[i])
            bar.bounds.size.height=heights[i]
        }
        CATransaction.commit()
    }
    private func detach() {
        releaseMeter?()
        releaseMeter=nil
        liveLevel=nil
        source=nil
        envelope=IslandEnvelope()
        lastSample=nil
    }
    private func attach(_ output:SongOutput) {
        detach()
        if let plain=output as? AVAudioPlayer {
            let old=plain.isMeteringEnabled
            plain.isMeteringEnabled=true
            releaseMeter={ [weak plain] in plain?.isMeteringEnabled=old }
        } else if let eq=output as? TonePlayer {
            let level=IslandRMS()
            guard let release=eq.observeLevel({buffer,_ in level.receive(buffer)}) else {return}
            releaseMeter=release
            liveLevel=level
        }
        source=output
    }

    private func sample() {
        guard let output=mix?.output,output.isPlaying else {detach();return}
        let fresh=source !== output
        if fresh {attach(output)}
        var db:Float = -120
        if let plain=source as? AVAudioPlayer {
            plain.updateMeters()
            for channel in 0..<min(2,plain.numberOfChannels) {
                db=max(db,plain.averagePower(forChannel:channel))
            }
        } else if let value=liveLevel?.decibels {db=value}
        else {return}
        // The first decoder update can be empty immediately after resuming.
        guard db.isFinite,!(fresh && db < -100) else {return}

        let now=CACurrentMediaTime()
        let waking=lastSample==nil
        let dt=lastSample.map{min(0.25,max(0.01,now-$0))} ?? interval
        lastSample=now
        let targets=envelope.targets(Double(db),dt:dt)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i,bar) in bars.enumerated() {
            let next=targets[i]
            let difference=abs(strokes[i].goal-next)
            if !waking && (difference==0 || (difference<0.04 && next>IslandStroke.diameter)) {continue}
            strokes[i]=IslandStroke(from:strokes[i],to:next,at:now,waking:waking)
            strokes[i].apply(to:bar,quiet:interval>0.1)
        }
        CATransaction.commit()
    }

    #if TEST_ROOM
    func visibleLevels(at time:TimeInterval)->[CGFloat] {strokes.map{$0.state(at:time).height}}
    var levelsForTest:[CGFloat] {visibleLevels(at:CACurrentMediaTime())}
    var samplingForTest:Bool {timer != nil && releaseMeter != nil}
    var detachedForTest:Bool {timer==nil && releaseMeter==nil}
    var dotsForTest:Bool {
        detachedForTest && levelsForTest==IslandBarHold.dots &&
        bars.allSatisfy{$0.bounds.width==$0.bounds.height && $0.bounds.width==2*$0.cornerRadius}
    }
    #endif
}
