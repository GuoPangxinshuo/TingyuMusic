import Foundation
import CoreGraphics

// World coordinates are measured in half a small sleeve, independent of
// display scale. The arrangement stays intact across zooms and resizes.
struct WallSlot:Equatable {
    var x,y,side:CGFloat
    var center:CGPoint {CGPoint(x:x,y:y)}
}
struct WallPlan {
    let pieces:[WallSlot]
    let period:CGSize
    let span:CGRect
    var loops:Bool {period.width>0 && period.height>0}

    private struct Tiling {
        let w,h,medium,small:Int
    }
    // Each 6x6 patch contains four 3x3 squares, nine 2x2 squares or a
    // 4x4 square and five 2x2 ones. Find a torus containing *exactly* N
    // sleeves. No placeholder rows, repeated songs or seams at the edges.
    private static func tiling(_ n:Int)->Tiling? {
        if n<70 {return nil}
        var best:Tiling?,lowest=Double.infinity
        let end=max(3,Int(sqrt(Double(n)/4)))
        for h in 3...end {
            let ideal=Int((Double(n)/Double(h)/6.08).rounded())
            for w in max(5,ideal-3)...max(5,ideal+3) {
                let blocks=h*w
                let extra=n-4*blocks
                guard extra>=2,extra<=5*blocks-3 else {continue}
                // Solve 2*hero+5*small = n-4*blocks with hero >= 1.
                let lo=max(0,(n-6*blocks+2)/3),hi=min(blocks-1,(extra-2)/5)
                guard lo<=hi else {continue}
                let preferred=min(hi,max(lo,Int(Double(blocks)*0.23)))
                for small in max(lo,preferred-2)...min(hi,preferred+2) {
                    let rest=extra-5*small
                    guard rest>=2,rest%2==0 else {continue}
                    let hero=rest/2,medium=blocks-hero-small
                    guard medium>=0 else {continue}
                    let aspect=abs(log(Double(w)/Double(h)/1.32))
                    let distribution=abs(Double(hero)/Double(blocks)-0.51)+abs(Double(medium)/Double(blocks)-0.26)
                    let score=aspect*1.8+distribution
                    if score<lowest {
                        best=Tiling(w:w,h:h,medium:medium,small:small)
                        lowest=score
                    }
                }
            }
        }
        return best
    }
    static func wrap(_ v:CGFloat,_ cycle:CGFloat)->CGFloat {
        guard cycle>0 else {return v}
        return v-cycle*(v/cycle).rounded()
    }
    @inline(__always) func difference(_ p:CGPoint,_ q:CGPoint)->CGPoint {
        CGPoint(x:Self.wrap(p.x-q.x,period.width),y:Self.wrap(p.y-q.y,period.height))
    }
    func normalized(_ p:CGPoint)->CGPoint {
        if !loops {return p}
        return CGPoint(x:Self.wrap(p.x,period.width),y:Self.wrap(p.y,period.height))
    }
    func clamped(_ p:CGPoint)->CGPoint {
        if loops {return normalized(p)}
        guard !pieces.isEmpty else {return .zero}
        let q=CGPoint(x:min(max(span.minX,p.x),span.maxX),y:min(max(span.minY,p.y),span.maxY))
        // Finite sets may have empty corners. Stop before the last sleeve
        // leaves the visible part of the canvas.
        if let i=nearest(q) {
            let a=pieces[i].center,dx=q.x-a.x,dy=q.y-a.y
            let r=hypot(dx,dy)
            if r>2.2 {return CGPoint(x:a.x+dx*2.2/r,y:a.y+dy*2.2/r)}
        }
        return q
    }
    func nearest(_ point:CGPoint,dx:Int=0,dy:Int=0)->Int? {
        var best:Int?,score=CGFloat.infinity
        let guiding=dx != 0 || dy != 0
        for (i,p) in pieces.enumerated(){
            let delta=difference(p.center,point)
            // A large sleeve can contain the centre pixel even when a
            // smaller neighbour has the nearer centre. Enter should play
            // the visible jacket underneath the focus.
            if !guiding && abs(delta.x)<p.side/2 && abs(delta.y)<p.side/2 {return i}
            let d=delta.x*delta.x+delta.y*delta.y
            var s=d
            if guiding {
                let forward=delta.x*CGFloat(dx)+delta.y*CGFloat(dy)
                guard forward>0.1 else {continue}
                let cross=delta.y*CGFloat(dx)-delta.x*CGFloat(dy)
                s+=cross*cross*2.9
            }
            if s<score {score=s;best=i}
        }
        return best
    }
    init(count n:Int) {
        if n<=0 {pieces=[];period = .zero;span = .zero;return}
        let grid=Self.tiling(n)
        let size=grid.map{CGSize(width:$0.w*6,height:$0.h*6)} ?? .zero
        period=size
        let range=Int(ceil(sqrt(Double(n)/4)))+1
        let cols=grid?.w ?? (2*range+1),rows=grid?.h ?? (2*range+1)
        var patches=[(x:Int,y:Int,sort:Int)]()
        for j in 0..<rows {
            for i in 0..<cols {
                let x=i-cols/2,y=j-rows/2
                let value=((x+1024)*73856093)^((y+1024)*19349663)
                patches.append((x,y,value%104729))
            }
        }
        patches.sort{a,b in
            if a.x==b.x && a.y==b.y {return false}
            if a.x==0 && a.y==0 {return false}
            if b.x==0 && b.y==0 {return true}
            if a.x == -1 && a.y==0 {return true}
            if b.x == -1 && b.y==0 {return false}
            return a.sort==b.sort ? (a.y==b.y ? a.x<b.x:a.y<b.y):a.sort<b.sort
        }
        let medium=grid?.medium ?? patches.count/3
        let small=grid?.small ?? patches.count/5
        var all=[WallSlot]()
        all.reserveCapacity(max(n,patches.count*6))
        for (k,patch) in patches.enumerated() {
            let x0=patch.x*6-2+(patch.y.isMultiple(of:2) ? 0:1)
            let y0=patch.y*6-2
            func put(_ x:Int,_ y:Int,_ width:Int) {
                let cx=CGFloat(x0+x)+CGFloat(width)*0.5
                let cy=CGFloat(y0+y)+CGFloat(width)*0.5
                all.append(WallSlot(x:Self.wrap(cx,size.width),y:Self.wrap(cy,size.height),side:CGFloat(width)))
            }
            if k<medium {
                for x in [0,3] {for y in [0,3] {put(x,y,3)}}
            } else if k<medium+small {
                for x in [0,2,4] {for y in [0,2,4] {put(x,y,2)}}
            } else {
                let home=patch.x==0 && patch.y==0
                let x=home || patch.sort%2==0 ? 0:2
                let y=home || patch.sort%4<2 ? 0:2
                put(x,y,4)
                for i in [0,2,4] {for j in [0,2,4] {
                    if i<x || i>=x+4 || j<y || j>=y+4 {put(i,j,2)}
                }}
            }
        }
        // Read outward from the centre. A short playlist keeps its first
        // record in front even before there are enough items for a full wall.
        func radius(_ a:WallSlot)->CGFloat { a.x*a.x+1.48*a.y*a.y }
        all.sort{a,b in
            let x=radius(a),y=radius(b)
            if x != y {return x<y}
            return a.x==b.x ? a.y<b.y:a.x>b.x
        }
        let result=Array(all.prefix(n))
        pieces=result
        let xs=result.map(\.x),ys=result.map(\.y)
        let left=xs.min() ?? 0,top=ys.min() ?? 0
        span=CGRect(x:left,y:top,width:(xs.max() ?? 0)-left,height:(ys.max() ?? 0)-top)
    }
}

// A monotonic lens deforms the *shared edges* of the mosaic. Adjacent
// sleeves never intersect or swap order as they pass through the focus.
struct WallLens {
    let viewport:CGSize
    let origin:CGPoint
    let unit:CGFloat
    let period:CGSize
    let still:Bool
    let radius:CGFloat
    let focus:CGPoint
    static func nominal(_ s:CGSize)->CGFloat {min(56,max(31,min(s.width/20.8,s.height/9.25)))}
    static func limits(_ s:CGSize,_ period:CGSize)->ClosedRange<CGFloat> {
        var lo:CGFloat=0.68
        if period.width>0 {
            let base=nominal(s)
            lo=max(lo,s.width/((period.width-4.5)*base),s.height/((period.height-4.5)*base))
        }
        return min(1.5,lo)...1.76
    }
    init(size:CGSize,center:CGPoint,zoom:CGFloat,plan:WallPlan,reduced:Bool,drift:CGPoint = .zero){
        origin=center
        viewport=size
        let range=Self.limits(size,plan.period)
        unit=Self.nominal(size)*min(range.upperBound,max(range.lowerBound,zoom))
        period=plan.period
        still=reduced
        radius=max(65,min(unit*3.4,size.height*0.43))
        focus=CGPoint(x:drift.x*radius*0.35,y:drift.y*radius*0.35)
    }
    @inline(__always) private func bend(_ value:CGFloat,_ shift:CGFloat)->CGFloat {
        if still {return value}
        let v=value-shift
        return value+radius*0.28*(atan(v/radius)+atan(shift/radius))
    }
    // Invert the same optical displacement used by rect(). Newton's
    // method is stable here because its slope stays between 1 and 1.28.
    // This keeps the pixel under two fingertips anchored during a pinch.
    func offset(at point:CGPoint)->CGPoint {
        func invert(_ desired:CGFloat,_ shift:CGFloat)->CGFloat {
            if still {return desired/unit}
            var x=desired
            for _ in 0..<4 {
                let q=(x-shift)/radius
                x-=(bend(x,shift)-desired)/(1+0.28/(1+q*q))
            }
            return x/unit
        }
        return CGPoint(x:invert(point.x-viewport.width/2,focus.x),
                       y:invert(point.y-viewport.height/2,focus.y))
    }
    func rect(_ slot:WallSlot,margin:CGFloat=0)->CGRect? {
        let x=WallPlan.wrap(slot.x-origin.x,period.width)*unit
        let y=WallPlan.wrap(slot.y-origin.y,period.height)*unit
        let hw=viewport.width*0.5,hh=viewport.height*0.5
        let half=slot.side*unit*0.5
        if abs(x)>hw+margin+half+1 || abs(y)>hh+margin+half+1 {return nil}
        let x0=bend(x-half,focus.x),x1=bend(x+half,focus.x)
        let y0=bend(y-half,focus.y),y1=bend(y+half,focus.y)
        if x0>=hw+margin || x1<=(-hw-margin) || y0>=hh+margin || y1<=(-hh-margin) {return nil}
        let gap=min(11,max(5,unit*0.19))
        var w=x1-x0-gap,h=y1-y0-gap
        // The artwork is aspect-filled; never stretch pixels. Limit the
        // difference between the two dimensions to a subtle optical crop.
        let maxSide=min(w,h)*1.09
        w=min(w,maxSide);h=min(h,maxSide)
        return CGRect(x:hw+(x0+x1-w)*0.5,y:hh+(y0+y1-h)*0.5,width:w,height:h)
    }
}
