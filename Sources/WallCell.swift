import AppKit

// One hit target in either renderer. Geometry, recycling and ID ownership
// stay on the main thread. The GPU receives only a value snapshot.
final class WallCell {
    private(set) var index:Int
    private(set) var song:SongLine
    var frame=CGRect.zero
    var loading=false,loaded=false
    private var artwork:WallArtwork?
    #if TEST_ROOM
    var hasArtworkForTest:Bool {artwork != nil}
    #endif
    private var jacket:WallJacket?
    private var number=0
    private var heart=false
    private var buttonScale:CGFloat=1
    private var enter:Double?
    private var touchStart:Double=0
    private var touchFrom:Float=1,touchGoal:Float=1,touch:Float=1
    private var hoverStart:Double=0
    private var hoverFrom:Float=0,hoverGoal:Float=0,lift:Float=0
    private(set) var moving=false
    private(set) var layerOrder=0

    init(_ i:Int,_ item:SongLine,layers:Bool){
        index=i;song=item;number=RecordArt.number(item.id)
        if layers {jacket=WallJacket(i,item)}
    }
    func bind(_ i:Int,_ next:SongLine) {
        index=i;song=next;number=RecordArt.number(next.id)
        artwork=nil;enter=nil;loading=false;loaded=false
        heart=false;moving=false
        lift=0;hoverFrom=0;hoverGoal=0
        touch=1;touchFrom=1;touchGoal=1
        jacket?.bind(i,next)
    }
    func attach(_ surface:CALayer){
        if let jacket=jacket {surface.addSublayer(jacket.root)}
    }
    func detach(){jacket?.root.removeFromSuperlayer()}
    func appear(_ delay:TimeInterval){
        if let jacket=jacket {jacket.appear(delay)}
        else {enter=CACurrentMediaTime()+delay}
    }
    func cover(_ art:WallArtwork?,animate:Bool){
        artwork=art;loaded=true;loading=false
        jacket?.cover(art,animate:animate)
    }
    func hitsHeart(_ point:CGPoint)->Bool {
        if let jacket=jacket {return jacket.hitsHeart(point)}
        guard heart,frame.width>0,frame.height>0 else {return false}
        return hypot((point.x-frame.minX)/frame.width-0.854,(point.y-frame.minY)/frame.height-0.146)<=0.126*buttonScale
    }
    private func tween(_ time:Double,_ start:Double,_ duration:Double)->Float {
        let t=Float(max(0,min(1,(time-start)/duration)))
        return t*t*(3-2*t)
    }
    func place(_ box:CGRect,hover:Bool,pressed:Bool,selected:Bool,playing:Bool,active:Bool,
               opening:Bool,liked:Bool,focus:Float,motion:Bool,low:Bool,light:CGPoint,solid:Bool,now:Double)->JacketPaint? {
        frame=box
        if let jacket=jacket {
            jacket.place(box,hover:hover,pressed:pressed,selected:selected,playing:playing,
                         active:active,opening:opening,liked:liked,focus:focus,motion:motion,
                         low:low,light:light,solid:solid)
            return nil
        }
        moving=false;heart=hover
        layerOrder=hover ? 2:(active ? 1:0)
        let gain:Float=hover ? 1:0
        let scale:Float=pressed ? 0.965:(hover ? 1.026:1)
        if hoverGoal != gain {hoverGoal=gain;hoverFrom=lift;hoverStart=now}
        if touchGoal != scale {touchGoal=scale;touchFrom=touch;touchStart=now}
        var opacity:Float=1,zoom:Float=1
        if motion {
            let a=tween(now,hoverStart,0.139),b=tween(now,touchStart,pressed ? 0.055:0.154)
            lift=hoverFrom+(hoverGoal-hoverFrom)*a
            touch=touchFrom+(touchGoal-touchFrom)*b
            moving=(a<1 && hoverFrom != hoverGoal) || (b<1 && touchFrom != touchGoal)
            zoom=touch
            if let start=enter {
                opacity=tween(now,start,0.204)
                let intro=tween(now,start,0.295)
                zoom*=0.91+0.09*intro
                if intro<1 {moving=true} else {enter=nil}
            }
        } else {
            enter=nil;lift=gain;touch=1
        }
        let f=Float(max(0,min(1,(box.width-112)/48)))
        let detail=f*f*(3-2*f)
        buttonScale=1+0.29*CGFloat(1-detail)
        let center=focus*Float(max(0,min(1,(box.width-74)/20)))
        let caption=song.canPlay ? max(lift,center,(active || selected) ? detail:0):1
        var badge:Float = -1
        if !song.canPlay {badge=song.status == .protected ? 4:3}
        else if active && opening {badge=5}
        else if active && playing {badge=hover ? 1:2}
        else if hover || active {badge=0}
        let heartCode:Float=hover ? (liked ? 7:6):-1
        let rect=SIMD4(Float(box.midX),Float(box.midY),Float(box.width)*zoom,Float(box.height)*zoom)
        let tint=SIMD4(motion ? Float(light.x):0,motion ? Float(light.y):0,caption,detail)
        let badges=SIMD4(badge,heartCode,(active || selected) ? 1:0,lift)
        let paper=SIMD4<Float>(song.canPlay ? 0:1,solid ? 1:0,Float(buttonScale),opacity)
        return JacketPaint(rect:rect,tint:tint,badges:badges,paper:paper,title:song.title,
                           artist:song.artist,sleeve:number,art:artwork)
    }
}
