import Foundation
import CoreGraphics

// The native trackpad supplies momentum events. Coast only for a real
// mouse drag. Integrate by elapsed time, so 30 and 60 fps behave alike.
struct WallMotion {
    var center=CGPoint.zero
    var target=CGPoint.zero
    var zoom:CGFloat=1
    var zoomTarget:CGFloat=1
    var coast=CGPoint.zero
    var drift=CGPoint.zero
    var tracking=false
    var spring=false
    var lastInput:TimeInterval = -10
    var sticky=false
    private var attraction:CGFloat=0.35
    var stationary:Bool {
        center==target && zoom==zoomTarget && coast == .zero && drift == .zero && !sticky
    }
    mutating func halt(){
        target=center;zoomTarget=zoom;coast = .zero;drift = .zero
        tracking=false;spring=false;sticky=false
    }
    mutating func aim(_ point:CGPoint,plan:WallPlan,immediate:Bool){
        halt()
        target=plan.clamped(point);spring=true
        if immediate {center=target}
    }
    mutating func pan(x:CGFloat,y:CGFloat,unit:CGFloat,plan:WallPlan,now:TimeInterval,instant:Bool,reduce:Bool) {
        guard x.isFinite,y.isFinite,unit>0 else {return}
        spring=false
        coast = .zero;lastInput=now
        attraction=min(0.48,14/unit)
        let raw=CGPoint(x:target.x-x/unit,y:target.y-y/unit)
        let stop=plan.clamped(raw)
        if plan.loops || reduce {target=stop}
        else {
            let d=plan.difference(raw,stop)
            let factor=0.39/(1+hypot(d.x,d.y)*0.25)
            target=CGPoint(x:stop.x+d.x*factor,y:stop.y+d.y*factor)
        }
        if reduce || instant {center=target}
        if !reduce {
            let v=max(35,hypot(x,y))
            drift=CGPoint(x:drift.x*0.62+x/v*0.38,y:drift.y*0.62+y/v*0.38)
            sticky=true
        }
    }
    mutating func toss(_ v:CGPoint,unit:CGFloat,now:TimeInterval) {
        guard v.x.isFinite,v.y.isFinite,unit>0 else {return}
        let speed=hypot(v.x,v.y)
        let cap=min(1,3900/max(speed,1))
        coast = speed>70 ? CGPoint(x:-v.x*cap/unit,y:-v.y*cap/unit):.zero
        attraction=min(0.48,14/unit)
        lastInput=now;sticky=true;tracking=false
    }
    mutating func resize(_ size:CGSize,plan:WallPlan) {
        let limits=WallLens.limits(size,plan.period)
        zoom=min(limits.upperBound,max(limits.lowerBound,zoom))
        zoomTarget=min(limits.upperBound,max(limits.lowerBound,zoomTarget))
    }
    mutating func changeScale(_ value:CGFloat,near p:CGPoint,size:CGSize,plan:WallPlan,direct:Bool,reduced:Bool=false){
        guard value.isFinite,p.x.isFinite,p.y.isFinite,size.width>0,size.height>0 else {return}
        let start=direct ? center:target
        let old=WallLens(size:size,center:start,zoom:direct ? zoom:zoomTarget,plan:plan,reduced:reduced).offset(at:p)
        zoomTarget=value;resize(size,plan:plan)
        drift = .zero;coast = .zero;tracking=false;sticky=false;spring=true
        let new=WallLens(size:size,center:start,zoom:zoomTarget,plan:plan,reduced:reduced).offset(at:p)
        target=plan.clamped(CGPoint(x:start.x+old.x-new.x,y:start.y+old.y-new.y))
        if direct {center=target;zoom=zoomTarget}
    }
    mutating func step(dt elapsed:TimeInterval,now:TimeInterval,plan:WallPlan) {
        let dt=CGFloat(min(0.065,max(0.001,elapsed)))
        if coast != .zero {
            let decay=exp(-5.6*dt)
            let distance=(1-decay)/5.6
            let next=CGPoint(x:target.x+coast.x*distance,y:target.y+coast.y*distance)
            let stop=plan.clamped(next)
            if !plan.loops && hypot(next.x-stop.x,next.y-stop.y)>0.15 {
                target=stop;coast = .zero;spring=true
            } else {
                target=stop
                coast=CGPoint(x:coast.x*decay,y:coast.y*decay)
                if hypot(coast.x,coast.y)<0.29 {coast = .zero}
            }
        }
        if !tracking && sticky && coast == .zero && now-lastInput>0.105 {
            sticky=false
            target=plan.clamped(target)
            // A very short attraction range avoids taking control away
            // from a finger that's deliberately stopped between records.
            if let n=plan.nearest(target) {
                let diff=plan.difference(plan.pieces[n].center,target)
                if hypot(diff.x,diff.y)<attraction {target=plan.pieces[n].center}
            }
            spring=true
        }
        let delta=plan.difference(target,center)
        let fraction=1-exp(-dt*(spring ? 14.3:29))
        let x=center.x+delta.x*fraction,y=center.y+delta.y*fraction
        center=hypot(delta.x,delta.y)<0.002 ? target:plan.normalized(CGPoint(x:x,y:y))
        let dz=zoomTarget-zoom
        zoom=abs(dz)<0.00045 ? zoomTarget:zoom+dz*(1-exp(-dt*17))
        let fade=exp(-dt*11)
        drift=hypot(drift.x,drift.y)<0.007 ? .zero:CGPoint(x:drift.x*fade,y:drift.y*fade)
        if !tracking && center==target && zoom==zoomTarget && coast == .zero {spring=false}
    }
}
