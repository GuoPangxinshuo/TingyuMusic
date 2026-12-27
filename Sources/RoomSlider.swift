import SwiftUI
import AppKit

// Native keyboard / VoiceOver and a single AppKit target for the painted
// bar and thumb. Track pointer events explicitly, including a release outside
// the view, so ending a drag does not depend on a nested event loop.
private final class AmberCell:NSSliderCell {
    private var slider:RoomSlider? {controlView as? RoomSlider}
    private var hovered:Bool {slider?.hovered==true || slider?.dragging==true}
    private var fine:Bool {slider?.volume==true}
    private static let light=NSColor(srgbRed:1,green:0.89,blue:0.71,alpha:1)
    private static let fill=NSGradient(starting:NSColor(srgbRed:1,green:0.58,blue:0.53,alpha:1),
                                       ending:NSColor(srgbRed:1,green:0.82,blue:0.55,alpha:1))
    override func drawBar(inside rect:NSRect,flipped:Bool) {
        guard slider?.liquid==nil else {return}
        let thumb=knobRect(flipped:flipped)
        let height:CGFloat=hovered ? 5:3.5
        let pad:CGFloat=thumb.width/2
        guard let frame=controlView?.bounds,frame.width>2*pad else {return}
        let bar=NSRect(x:frame.minX+pad,y:frame.midY-height/2,width:frame.width-2*pad,height:height)
        let track=NSBezierPath(roundedRect:bar,xRadius:height/2,yRadius:height/2)
        if slider?.paper==true {
            NSColor(cgColor:rgb(0xd5e5e3))?.setFill();track.fill()
            let value=NSRect(x:bar.minX,y:bar.minY,width:max(0,min(bar.width,thumb.midX-bar.minX)),height:bar.height)
            NSColor(cgColor:rgb(0x09766e))?.setFill()
            NSBezierPath(roundedRect:value,xRadius:height/2,yRadius:height/2).fill()
            return
        }
        NSColor.black.withAlphaComponent(0.28).setFill()
        NSBezierPath(roundedRect:bar.insetBy(dx:-0.5,dy:-0.5),xRadius:height/2+0.5,yRadius:height/2+0.5).fill()
        NSColor.white.withAlphaComponent(0.25).setFill();track.fill()
        let w=min(bar.width,max(0,thumb.midX-bar.minX))
        if w>0 {
            let value=NSRect(x:bar.minX,y:bar.minY,width:w,height:bar.height)
            let path=NSBezierPath(roundedRect:value,xRadius:height/2,yRadius:height/2)
            if fine {Self.light.withAlphaComponent(0.91).setFill();path.fill()}
            else {Self.fill?.draw(in:path,angle:0)}
        }
        if let x=slider?.previewX,abs(x-thumb.midX)>7 {
            let marker=NSRect(x:x-1,y:bar.midY-4,width:2,height:8)
            Self.light.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect:marker,xRadius:1,yRadius:1).fill()
        }
    }
    override func drawKnob(_ rect:NSRect) {
        guard slider?.liquid==nil else {return}
        let center=NSPoint(x:rect.midX,y:controlView?.bounds.midY ?? rect.midY)
        let radius:CGFloat=hovered ? 6:(fine ? 4:5)
        if slider?.paper==true {
            let rim=NSBezierPath(ovalIn:NSRect(x:center.x-radius-0.5,y:center.y-radius-0.5,width:radius*2+1,height:radius*2+1))
            NSColor.white.setFill();rim.fill()
            NSColor(cgColor:rgb(0x09766e))?.setStroke()
            rim.lineWidth=1.8;rim.stroke();return
        }
        func circle(_ r:CGFloat,_ opacity:CGFloat) {
            Self.light.withAlphaComponent(opacity).setFill()
            NSBezierPath(ovalIn:NSRect(x:center.x-r,y:center.y-r,width:2*r,height:2*r)).fill()
        }
        circle(radius+2,hovered ? 0.25:0.1)
        circle(radius,1)
        NSColor.white.withAlphaComponent(0.82).setFill()
        NSBezierPath(ovalIn:NSRect(x:center.x-radius*0.58,y:center.y-radius*0.68,width:radius*0.84,height:radius*0.53)).fill()
        NSColor.white.withAlphaComponent(0.46).setStroke()
        let rim=NSBezierPath(ovalIn:NSRect(x:center.x-radius+0.25,y:center.y-radius+0.25,width:2*radius-0.5,height:2*radius-0.5))
        rim.lineWidth=0.6;rim.stroke()
    }
}

final class RoomSlider:NSSlider {
    var write:((Double)->Void)?
    var editing:((Bool)->Void)?
    var paper=false
    var volume=false
    var preview:((Int?)->Void)?
    private(set) var previewX:CGFloat?
    private var previewSecond:Int?
    private(set) var dragging=false
    private(set) var hovered=false
    private var area:NSTrackingArea?
    private(set) var liquid:LiquidTrack?
    var playRate=0.0
    var motionAllowed=true
    var highContrast=false
    var padding:CGFloat {
        let thumb=(cell as? NSSliderCell)?.knobRect(flipped:isFlipped)
        return max(5,(thumb?.width ?? 12)/2)
    }
    override func layout() {
        super.layout()
        refreshTrack()
    }
    func refreshTrack() {
        guard volume || preview != nil else {return}
        if liquid==nil {
            wantsLayer=true
            if let surface=layer {liquid=LiquidTrack(surface)}
        }
        liquid?.draw(self,speed:playRate,animated:motionAllowed,contrast:highContrast)
    }
    override var intrinsicContentSize:NSSize {NSSize(width:NSView.noIntrinsicMetric,height:18)}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let prior=area {removeTrackingArea(prior)}
        var options:NSTrackingArea.Options=[.activeInKeyWindow,.inVisibleRect,.mouseEnteredAndExited]
        if preview != nil {options.insert(.mouseMoved)}
        let next=NSTrackingArea(rect:.zero,options:options,owner:self,userInfo:nil)
        addTrackingArea(next);area=next
    }
    private func hidePreview() {
        guard previewX != nil || previewSecond != nil else {return}
        previewX=nil;previewSecond=nil;preview?(nil)
        needsDisplay=true;refreshTrack()
    }
    override func mouseEntered(with event:NSEvent){
        hovered=true;needsDisplay=true;refreshTrack()
        if preview != nil {mouseMoved(with:event)}
    }
    override func mouseExited(with event:NSEvent){hovered=false;hidePreview();needsDisplay=true;refreshTrack()}
    override func mouseMoved(with event:NSEvent) {
        guard let preview=preview,!dragging,isEnabled else {return}
        let point=convert(event.locationInWindow,from:nil)
        guard bounds.contains(point) else {hidePreview();return}
        let (value,x)=targetPosition(event)
        if previewX != x {previewX=x;needsDisplay=true;refreshTrack()}
        let second=Int(value)
        if previewSecond != second {previewSecond=second;preview(second)}
    }
    override func keyDown(with event:NSEvent) {
        // On the song timeline the arrow keys have a time-based step even
        // for long recordings. Other controls use native slider increments.
        if preview != nil,isEnabled,!dragging,event.keyCode==123 || event.keyCode==124 {
            hidePreview()
            let seconds=event.modifierFlags.contains(.option) ? 1.0:5.0
            let target=doubleValue+(event.keyCode==123 ? -seconds:seconds)
            doubleValue=min(maxValue,max(minValue,target))
            write?(doubleValue)
            needsDisplay=true;refreshTrack()
        } else {super.keyDown(with:event)}
    }
    override func mouseDown(with event:NSEvent) {
        guard isEnabled else {return}
        window?.makeFirstResponder(self)
        hidePreview()
        dragging=true;editing?(true)
        trackPosition(event)
    }
    private func targetPosition(_ event:NSEvent)->(Double,CGFloat) {
        let point=convert(event.locationInWindow,from:nil)
        let pad=padding
        let fraction=min(1,max(0,(point.x-bounds.minX-pad)/max(1,bounds.width-2*pad)))
        return (minValue+Double(fraction)*(maxValue-minValue),bounds.minX+pad+fraction*max(1,bounds.width-2*pad))
    }
    private func trackPosition(_ event:NSEvent) {
        let (newValue,_)=targetPosition(event)
        if newValue != doubleValue {
            doubleValue=newValue;write?(newValue)
        }
        needsDisplay=true;refreshTrack()
    }
    override func mouseDragged(with event:NSEvent) {
        if dragging {trackPosition(event)}
    }
    override func mouseUp(with event:NSEvent) {
        guard dragging else {return}
        trackPosition(event)
        dragging=false;editing?(false);needsDisplay=true;refreshTrack()
    }
    @objc func changed(_ sender:NSSlider) {
        write?(doubleValue)
        needsDisplay=true;refreshTrack()
    }
}

struct AmberSlider:NSViewRepresentable {
    @Binding var value:Double
    let range:ClosedRange<Double>
    let label:String
    let volume:Bool
    let playRate:Double
    let preview:((Int?)->Void)?
    let onEditingChanged:(Bool)->Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.coastalPaper) private var paper
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.roomLight) private var light
    init(_ label:String,value:Binding<Double>,in range:ClosedRange<Double>,volume:Bool=false,playRate:Double=0,preview:((Int?)->Void)?=nil,onEditingChanged:@escaping (Bool)->Void={_ in}) {
        self._value=value;self.range=range;self.label=label;self.volume=volume;self.playRate=playRate;self.preview=preview;self.onEditingChanged=onEditingChanged
    }
    func makeNSView(context:Context)->RoomSlider {
        let control=RoomSlider(frame:NSRect(x:0,y:0,width:100,height:18))
        control.cell=AmberCell()
        control.preview=preview
        control.controlSize = .small
        control.isContinuous=true;control.isVertical=false
        control.target=control;control.action=#selector(RoomSlider.changed(_:))
        control.setContentHuggingPriority(.defaultLow,for:.horizontal)
        control.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        control.setAccessibilityLabel(label)
        return control
    }
    func updateNSView(_ control:RoomSlider,context:Context) {
        control.isEnabled=enabled
        if control.paper != paper {control.paper=paper;control.needsDisplay=true}
        control.volume=volume
        control.preview=preview
        control.editing=onEditingChanged
        control.write={x in value=x}
        if !control.dragging {
            if control.minValue != range.lowerBound {control.minValue=range.lowerBound}
            if control.maxValue != range.upperBound {control.maxValue=range.upperBound}
            let next=min(range.upperBound,max(range.lowerBound,value))
            if control.doubleValue != next {control.doubleValue=next}
        }
        control.playRate=playRate
        control.motionAllowed = !reduced && light?.low != true
        control.highContrast=contrast == .increased
        control.refreshTrack()
    }
    static func dismantleNSView(_ control:RoomSlider,coordinator:()) {
        control.write=nil;control.editing=nil;control.preview=nil
    }
}
