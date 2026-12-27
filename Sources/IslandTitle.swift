import AppKit
import SwiftUI
import QuartzCore

// Only overflow moves. Two identical runs make the end of a lap coincide
// with its start, so the title can rest without snapping or reversing.
struct IslandTitle:NSViewRepresentable {
    enum Line {case title,artist}
    let track:String
    let text:String
    let progress:CGFloat
    let settled:Bool
    let quiet:Bool
    var line:Line = .title
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeNSView(context:Context)->IslandTitleView {IslandTitleView(frame:.zero)}
    func updateNSView(_ view:IslandTitleView,context:Context) {
        view.configure(track:track,text:text,progress:progress,settled:settled,quiet:quiet,reduced:reduced,line:line)
    }
    static func dismantleNSView(_ view:IslandTitleView,coordinator:()) {view.stop()}
}

final class IslandTitleView:NSView {
    private let strip=CALayer()
    private let labels=[CATextLayer(),CATextLayer()]
    private let feather=CAGradientLayer()
    private(set) var line:IslandTitle.Line = .title
    private var title="",track=""
    private var textSize=CGSize.zero
    private var scale:CGFloat=1
    private var settled=false,quiet=false,reduced=false
    private var lap:CGFloat=0
    private var duration:Double=0
    private static let rest=1.8

    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true
        layer?.masksToBounds=true
        strip.anchorPoint=CGPoint(x:0,y:0.5)
        layer?.addSublayer(strip)
        for label in labels {
            label.isWrapped=false
            label.truncationMode = .none
            label.alignmentMode = .left
            strip.addSublayer(label)
        }
        feather.startPoint=CGPoint(x:0,y:0.5)
        feather.endPoint=CGPoint(x:1,y:0.5)
        feather.colors=[rgb(0xffffff),rgb(0xffffff),rgb(0xffffff,0)]
        feather.locations=[0,0.92,1]
    }
    required init?(coder:NSCoder) {fatalError()}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {stop()} else {updateStrip()}
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateStrip()
    }
    override func layout() {
        super.layout()
        updateStrip()
    }
    func configure(track:String,text:String,progress:CGFloat,settled:Bool,quiet:Bool,reduced:Bool,
                   line:IslandTitle.Line = .title) {
        if self.track != track || title != text || self.line != line {
            stop()
            self.track=track
            self.line=line
            title=text
            let font:NSFont = line == .artist ? .systemFont(ofSize:12) : .systemFont(ofSize:14,weight:.semibold)
            let color:NSColor = line == .artist ? (NSColor(cgColor:rgb(0xc6d4db)) ?? .white) : .white
            let value=NSAttributedString(string:text,attributes:[.font:font,.foregroundColor:color])
            textSize=value.size()
            for label in labels {label.string=value}
        }
        let zoom:CGFloat = line == .artist ? 1 : (12+2*progress)/14
        if self.quiet != quiet {stop()}
        self.quiet=quiet
        self.reduced=reduced
        self.settled=settled
        scale=zoom
        updateStrip()
    }
    func stop() {
        strip.removeAnimation(forKey:"titleLap")
        lap=0
    }
    private func updateStrip() {
        guard let window=window,bounds.width>0,bounds.height>0,textSize.width>0 else {stop();return}
        let width=ceil(textSize.width)+1
        let height=ceil(textSize.height)
        let overflow=textSize.width*scale>bounds.width
        let distance=width+22
        let span=distance*scale
        let running=overflow && !reduced && settled
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {CATransaction.commit()}
        strip.bounds=CGRect(x:0,y:0,width:distance+width,height:height)
        strip.position=CGPoint(x:0,y:bounds.midY)
        strip.setAffineTransform(CGAffineTransform(scaleX:scale,y:scale))
        for (i,label) in labels.enumerated() {
            label.contentsScale=window.backingScaleFactor
            label.frame=CGRect(x:CGFloat(i)*distance,y:0,width:width,height:height)
        }
        feather.frame=bounds
        if overflow {
            if layer?.mask==nil {layer?.mask=feather}
        } else if layer?.mask != nil {layer?.mask=nil}
        if !running {
            // Restore the first words as the island changes width or song.
            if lap>0 {
                let x=strip.presentation()?.position.x ?? 0
                stop()
                if !reduced && abs(x)>1 {
                    let fade=CATransition()
                    fade.type = .fade
                    fade.duration=0.16
                    strip.add(fade,forKey:"reset")
                }
            }
            labels[1].isHidden=true
            return
        }
        labels[1].isHidden=false
        guard lap != span else {return}
        lap=span
        duration=Self.rest+Double(span)/27
        let motion=CAKeyframeAnimation(keyPath:"position.x")
        motion.duration=duration
        motion.repeatCount = .infinity
        motion.values=[0,0,NSNumber(value:-Double(span))]
        motion.keyTimes=[0,NSNumber(value:Self.rest/duration),1]
        motion.timingFunctions=[CAMediaTimingFunction(name:.linear),
                                CAMediaTimingFunction(controlPoints:0.11,0,0.89,1)]
        motion.preferredFrameRateRange=quiet
            ? CAFrameRateRange(minimum:12,maximum:24,preferred:20)
            : CAFrameRateRange(minimum:24,maximum:60,preferred:30)
        strip.add(motion,forKey:"titleLap")
    }

    #if TEST_ROOM
    var lapForTest:CGFloat {lap}
    var periodForTest:Double {duration}
    var restForTest:Double {Self.rest}
    var titleForTest:String {title}
    var repeatsForTest:Bool {
        guard let motion=strip.animation(forKey:"titleLap") as? CAKeyframeAnimation,
              let values=motion.values as? [NSNumber],let times=motion.keyTimes else {return false}
        return motion.repeatCount>1_000_000 && values==[0,0,NSNumber(value:-Double(lap))] &&
            times.count==3 && abs(times[1].doubleValue*motion.duration-Self.rest)<0.001 &&
            layer?.masksToBounds==true && labels[1].isHidden==false
    }
    #endif
}
