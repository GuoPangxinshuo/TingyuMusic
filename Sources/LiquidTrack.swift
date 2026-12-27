import AppKit
import QuartzCore

// The NSSlider remains responsible for hit testing, keyboard focus, VoiceOver
// and drag tracking. These layers replace only its two music-specific paints.
final class LiquidTrack {
    let bed=CAShapeLayer(),ink=CAShapeLayer(),handle=CALayer(),tick=CALayer()
    private let motion=ProgressMotion()
    private var emphasis=false
    private var outlined=false
    private var previousBox=CGRect.zero

    init(_ surface:CALayer) {
        for line in [bed,ink] {
            line.lineCap = .round;line.fillColor=nil
            surface.addSublayer(line)
        }
        bed.strokeColor=rgb(0xe6f4f7,0.20)
        ink.strokeColor=rgb(0xeefaFF,0.94)
        surface.addSublayer(tick)
        tick.backgroundColor=rgb(0xfcffff,0.85);tick.cornerRadius=1
        surface.addSublayer(handle)
        handle.backgroundColor=rgb(0xf8ffff,0.96)
        handle.borderColor=rgb(0xffffff);handle.borderWidth=0.8
        handle.shadowColor=rgb(0x061720);handle.shadowOpacity=0.48
        handle.shadowRadius=1.35;handle.shadowOffset=CGSize(width:0,height:0.75)
    }

    func draw(_ view:RoomSlider,speed:Double,animated:Bool,contrast:Bool) {
        let box=view.bounds
        let pad=view.padding
        guard box.width>pad*2,box.height>=1 else {return}
        let fine=view.volume
        let active=view.hovered || view.dragging
        let x=box.minX+pad,w=box.width-2*pad,y=box.midY
        let height:CGFloat=active || contrast ? 4.5:(fine ? 2.8:3.2)
        let scale=view.window?.backingScaleFactor ?? 2
        CATransaction.begin();CATransaction.setDisableActions(true)
        defer {CATransaction.commit()}
        if previousBox != box || bed.contentsScale != scale {
            previousBox=box
            let path=CGMutablePath()
            path.move(to:CGPoint(x:x,y:y));path.addLine(to:CGPoint(x:x+w,y:y))
            for line in [bed,ink] {line.contentsScale=scale;line.frame=box;line.path=path}
            handle.position.y=y
        }
        if active != emphasis || contrast != outlined || handle.bounds.width==0 {
            let changes=handle.bounds.width != 0 && active != emphasis
            emphasis=active;outlined=contrast
            let h:CGFloat=active ? 10:(fine ? 7:8)
            let width:CGFloat=active ? min(15,pad*2):h
            if animated && changes {
                let move=CABasicAnimation(keyPath:"transform.scale")
                move.fromValue=active ? 0.82:1.15;move.toValue=1
                move.duration=0.16;move.timingFunction=CAMediaTimingFunction(name:.easeOut)
                handle.add(move,forKey:"roll")
                for line in [bed,ink] {
                    let rise=CABasicAnimation(keyPath:"lineWidth")
                    rise.fromValue=line.lineWidth;rise.toValue=height;rise.duration=0.15
                    line.add(rise,forKey:"pressure")
                }
            }
            bed.lineWidth=height;ink.lineWidth=height
            handle.bounds=CGRect(x:0,y:0,width:width,height:h);handle.cornerRadius=h*0.5
            handle.backgroundColor=active ? rgb(0xd8f8f5):rgb(0xf8ffff)
            bed.strokeColor=rgb(0xe6f4f7,contrast ? 0.38:0.22)
        }
        let range=view.maxValue-view.minValue
        motion.update(ink,handle,property:"position.x",from:x,to:x+w,value:view.doubleValue-view.minValue,
                      total:range,speed:animated && !view.dragging && !fine ? speed:0)
        if let preview=view.previewX,abs(preview-handle.position.x)>7 {
            tick.isHidden=false;tick.frame=CGRect(x:preview-1,y:y-4.5,width:2,height:9)
        } else {tick.isHidden=true}
    }
}
