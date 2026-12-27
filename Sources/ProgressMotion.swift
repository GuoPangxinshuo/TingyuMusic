import AppKit
import QuartzCore

// Let Core Animation interpolate the two small playback indicators. Their
// model values always stay at the last real audio sample, so a seek, pause,
// track or speed change never interpolates from a stale song position.
final class ProgressMotion {
    private var start=0.0,position=0.0,seconds=0.0,rate=0.0
    private var endPoint:CGFloat=0

    func update(_ progress:CAShapeLayer,_ point:CALayer,property:String,from:CGFloat,to:CGFloat,
                value:Double,total:Double,speed:Double) {
        let fraction=total>0 ? CGFloat(min(1,max(0,value/total))):0
        let now=CACurrentMediaTime()
        let duration=speed>0 ? (total-value)/speed:0
        progress.strokeEnd=fraction
        let here=from+(to-from)*fraction
        if property=="position.x" {point.position.x=here}
        else {point.setAffineTransform(CGAffineTransform(rotationAngle:here))}
        if speed>0,rate==speed,seconds==total,endPoint==to,
           abs(position+(now-start)*rate-value)<0.12,progress.animation(forKey:"track") != nil {
            return
        }
        start=now;position=value;rate=speed;seconds=total;endPoint=to
        progress.removeAnimation(forKey:"track")
        point.removeAnimation(forKey:"track")
        guard duration.isFinite,duration>0.04 else {return}
        func run(_ layer:CALayer,_ path:String,_ a:CGFloat,_ b:CGFloat) {
            let animation=CABasicAnimation(keyPath:path)
            animation.fromValue=a;animation.toValue=b
            // On a five-minute song the indicator moves only a few pixels
            // each second. This advisory range applies to playback alone;
            // pointer tracking and scrubbing are still driven by input.
            let quick=total/max(0.01,speed)<55
            animation.preferredFrameRateRange=quick
                ? CAFrameRateRange(minimum:12,maximum:30,preferred:24)
                : CAFrameRateRange(minimum:6,maximum:20,preferred:12)
            animation.duration=duration
            animation.timingFunction=CAMediaTimingFunction(name:.linear)
            animation.isRemovedOnCompletion=false;animation.fillMode = .forwards
            layer.add(animation,forKey:"track")
        }
        run(progress,"strokeEnd",fraction,1)
        run(point,property,here,to)
    }
}
