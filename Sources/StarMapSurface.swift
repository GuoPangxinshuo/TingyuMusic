import AppKit
import QuartzCore

// The geometry is fitted only when the library or the viewport changes.
// A gesture changes the camera, never Home, the playlist, or the layout.
final class StarMapSurface:NSView {
    private struct Spot {
        let song:SongLine
        let group:Int
        let point:CGPoint
        var link:Int?
    }
    private var chart=StarMapChart([],lists:[])
    private var fields=[CGRect]()
    private var spots=[Spot]()
    private var fittedSize=CGSize.zero
    private var selected:String?
    private var hover:Int?
    private var tracker:NSTrackingArea?
    private var down:CGPoint?
    private var prior=CGPoint.zero
    private var didDrag=false
    private var scale:CGFloat=1
    private var translation=CGPoint.zero
    private var play:((String)->Void)?
    private weak var library:MusicIndex?
    private var lists=[AlbumList]()
    private var total:Double?
    private var command=0
    private var quiet=false
    private weak var pulseLayer:CALayer?
    private var pulseTrack:String?

    override var isFlipped:Bool {true}
    override var mouseDownCanMoveWindow:Bool {false}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}

    func update(_ m:Home,request:StarMapRequest) {
        quiet=m.quietGraphics || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if pulseLayer != nil && (quiet || (selected != m.currentTrack.id && pulseTrack != m.currentTrack.id)) {
            cancelPulse()
        }
        let index=m.library
        let changed=library !== index || lists != index.shelf.lists
        if changed {
            library=index
            lists=index.shelf.lists
            let links=lists.map { AlbumList(id:$0.id,name:$0.name,ids:index.members[$0.id] ?? []) }
            let rows=index.local.compactMap{index.rows[$0]}
            install(StarMapChart(rows,lists:links),current:m.currentTrack.id) { [weak m] id in
                guard let m=m,m.listening.dialog==nil else {return}
                m.playID(id,queue:m.library.local,source:ListenSection.local.key)
            }
        }
        if changed || total != m.data.listeningLog?.totalSeconds {
            total=m.data.listeningLog?.totalSeconds
            let report=m.listeningReport(.all)
            chart.updateTimes(Dictionary(uniqueKeysWithValues:report.songs.map{($0.id,$0.seconds)}))
            needsDisplay=true
        }
        if selected != m.currentTrack.id {
            selected=m.currentTrack.id
            needsDisplay=true
        }
        if command != request.number {
            command=request.number
            performAction(request.action)
        }
    }

    func install(_ chart:StarMapChart,current:String?,play:@escaping (String)->Void) {
        self.chart=chart
        self.play=play
        selected=current
        fittedSize = .zero
        hover=nil
        scale=1
        translation = .zero
        wantsLayer=true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("音乐地图，\(chart.groups.reduce(0){$0+$1.stars.count}) 首歌。双指缩放，点击星星播放")
        fit()
        needsDisplay=true
    }

    override func layout() {
        super.layout()
        fit()
    }
    private func fit() {
        guard bounds.size != fittedSize,bounds.width>16,bounds.height>16 else {return}
        cancelPulse()
        if fittedSize.width>0 && fittedSize.height>0 {
            translation.x*=bounds.width/fittedSize.width
            translation.y*=bounds.height/fittedSize.height
        }
        fittedSize=bounds.size
        spots.removeAll(keepingCapacity:true)
        fields=chart.regions(in:bounds.insetBy(dx:9,dy:3))
        for (i,rect) in fields.enumerated() {
            let songs=chart.groups[i].stars
            let offsets=StarMapChart.offsets(songs.count,phase:CGFloat(i)*0.79)
            let rx=max(1,rect.width/2-14), ry=max(1,rect.height/2-21)
            var priorArtist=[String:Int](),priorAlbum=[String:Int]()
            for (song,offset) in zip(songs,offsets) {
                let center=CGPoint(x:rect.midX+rx*offset.x,y:rect.midY+9+ry*offset.y)
                let artist=ArtistName.members(song.artist).first
                let link=artist.flatMap{priorArtist[$0]} ?? priorAlbum[song.album]
                if let artist=artist {priorArtist[artist]=spots.count}
                if !song.album.isEmpty && song.album != "听屿音乐" {priorAlbum[song.album]=spots.count}
                spots.append(Spot(song:song,group:i,point:center,link:link))
            }
        }
        hover=nil
        needsDisplay=true
    }

    private var middle:CGPoint {CGPoint(x:bounds.midX,y:bounds.midY)}
    private func project(_ p:CGPoint)->CGPoint {
        CGPoint(x:p.x*scale+translation.x,y:p.y*scale+translation.y)
    }
    private func clamp() {
        cancelPulse()
        translation.x=min(bounds.midX,max(bounds.midX-bounds.width*scale,translation.x))
        translation.y=min(bounds.midY,max(bounds.midY-bounds.height*scale,translation.y))
        hover=nil
        needsDisplay=true
    }
    private func zoom(_ factor:CGFloat,at p:CGPoint) {
        let next=min(10,max(1,scale*factor))
        if next==1 {performAction(.reset);return}
        let ratio=next/scale
        translation=CGPoint(x:p.x+(translation.x-p.x)*ratio,y:p.y+(translation.y-p.y)*ratio)
        scale=next
        clamp()
    }
    func performAction(_ action:StarMapRequest.Action) {
        switch action {
        case .grow: zoom(1.35,at:middle)
        case .shrink: zoom(1/1.35,at:middle)
        case .reset:
            scale=1
            translation = .zero
            clamp()
        case .locate:
            guard let i=spots.firstIndex(where:{$0.song.id==selected}) else {return}
            scale=max(1.85,scale)
            translation=CGPoint(x:bounds.midX-spots[i].point.x*scale,y:bounds.midY-spots[i].point.y*scale)
            clamp()
            hover=i
        }
    }

    private func local(_ event:NSEvent)->CGPoint {convert(event.locationInWindow,from:nil)}
    private func nearest(_ p:CGPoint)->Int? {
        guard bounds.contains(p) else {return nil}
        var winner:Int?
        var distance:CGFloat=12*12
        for (i,spot) in spots.enumerated() {
            let center=project(spot.point)
            let x=p.x-center.x,y=p.y-center.y
            let d=x*x+y*y
            if d<distance && bounds.contains(center) {winner=i;distance=d}
        }
        return winner
    }

    override func magnify(with event:NSEvent) {zoom(max(0.2,1+event.magnification),at:local(event))}
    override func smartMagnify(with event:NSEvent) {
        if scale>1.05 {performAction(.reset)} else {zoom(2,at:local(event))}
    }
    override func scrollWheel(with event:NSEvent) {
        if !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.option) {
            let speed:CGFloat=event.hasPreciseScrollingDeltas ? 0.012:0.11
            zoom(exp(event.scrollingDeltaY*speed),at:local(event))
        } else {
            translation.x+=event.scrollingDeltaX
            translation.y+=event.scrollingDeltaY
            clamp()
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old=tracker {removeTrackingArea(old)}
        let area=NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeInKeyWindow,.mouseMoved,.mouseEnteredAndExited],owner:self,userInfo:nil)
        addTrackingArea(area)
        tracker=area
    }
    override func mouseEntered(with event:NSEvent) {mouseMoved(with:event)}
    override func mouseExited(with event:NSEvent) {
        if hover != nil {hover=nil;needsDisplay=true}
        NSCursor.arrow.set()
    }
    override func mouseMoved(with event:NSEvent) {
        let target=nearest(local(event))
        if hover != target {hover=target;needsDisplay=true}
        (target==nil ? NSCursor.openHand:NSCursor.pointingHand).set()
    }
    override func mouseDown(with event:NSEvent) {
        prior=local(event)
        down=prior
        didDrag=false
    }
    override func mouseDragged(with event:NSEvent) {
        let p=local(event)
        guard let start=down,didDrag || hypot(p.x-start.x,p.y-start.y)>3 else {return}
        didDrag=true
        NSCursor.closedHand.set()
        translation.x+=p.x-prior.x
        translation.y+=p.y-prior.y
        prior=p
        clamp()
    }
    override func mouseUp(with event:NSEvent) {
        let p=local(event)
        let start=down
        down=nil
        if bounds.contains(p) {mouseMoved(with:event)} else {NSCursor.arrow.set()}
        guard !didDrag,let origin=start,let i=nearest(origin),nearest(p)==i else {return}
        pulse(spots[i])
        play?(spots[i].song.id)
    }

    private func cancelPulse() {
        guard let burst=pulseLayer else {return}
        burst.sublayers?.forEach{$0.removeAllAnimations()}
        burst.removeFromSuperlayer()
        pulseLayer=nil
        pulseTrack=nil
    }

    // A single tiny layer tree per click. The compositor owns both ripples,
    // including the stagger and cleanup. No display link or chart invalidation.
    private func pulse(_ spot:Spot) {
        cancelPulse()
        guard !quiet,window?.isVisible==true,let parent=layer,
              !ProcessInfo.processInfo.isLowPowerModeEnabled,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {return}
        let point=project(spot.point)
        let burst=CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak burst] in burst?.removeFromSuperlayer() }
        burst.frame=convertToLayer(CGRect(x:point.x-36,y:point.y-36,width:72,height:72))
        parent.addSublayer(burst)
        pulseLayer=burst
        pulseTrack=spot.song.id
        let start=burst.convertTime(CACurrentMediaTime(),from:nil)
        for n in 0..<2 {
            let ring=CAShapeLayer()
            ring.frame=burst.bounds
            ring.contentsScale=window?.backingScaleFactor ?? 2
            ring.fillColor=nil
            ring.strokeColor=rgb(n==0 ? Self.palette[spot.group]:0xe7faff)
            ring.lineWidth=n==0 ? 1.25:0.9
            ring.opacity=0
            burst.addSublayer(ring)
            let inset:CGFloat=n==0 ? 3:10
            let expand=CABasicAnimation(keyPath:"path")
            expand.fromValue=CGPath(ellipseIn:ring.bounds.insetBy(dx:31,dy:31),transform:nil)
            expand.toValue=CGPath(ellipseIn:ring.bounds.insetBy(dx:inset,dy:inset),transform:nil)
            expand.duration=0.58
            expand.timingFunction=CAMediaTimingFunction(name:.easeOut)
            let fade=CAKeyframeAnimation(keyPath:"opacity")
            fade.values=[0,n==0 ? 0.88:0.62,0]
            fade.keyTimes=[0,0.12,1]
            fade.duration=expand.duration
            let wave=CAAnimationGroup()
            wave.animations=[expand,fade]
            wave.beginTime=start+Double(n)*0.13
            wave.duration=expand.duration
            ring.add(wave,forKey:"star.pulse")
        }
        CATransaction.commit()
    }

    private static let palette=[0x63f6e4,0xffca85,0x9abaff,0xf99dba,0xa7e7ff,0xd7b1ff,0xc4ef9c,0xffae85]
    private static let halos=palette.map { tint in
        bitmap(80,80) { p in
            let colors=[rgb(tint,0.98),rgb(tint,0.44),rgb(tint,0.12),rgb(tint,0)]
            guard let gradient=CGGradient(colorsSpace:pixelSpace,colors:colors as CFArray,locations:[0,0.20,0.55,1]) else {return}
            let center=CGPoint(x:40,y:40)
            p.c.drawRadialGradient(gradient,startCenter:center,startRadius:0,endCenter:center,endRadius:40,options:[])
        }
    }
    private func label(_ text:String,in rect:CGRect,size:CGFloat,color:Int,bold:Bool=false,center:Bool=false) {
        let style=NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment=center ? .center:.left
        let font=NSFont.systemFont(ofSize:size,weight:bold ? .semibold:.medium)
        (text as NSString).draw(in:rect,withAttributes:[.font:font,.paragraphStyle:style,.foregroundColor:NSColor(cgColor:rgb(color)) ?? .white])
    }

    override func draw(_ dirtyRect:NSRect) {
        guard let c=NSGraphicsContext.current?.cgContext else {return}
        fit()
        c.setShouldAntialias(true)
        c.interpolationQuality = .low
        c.setLineWidth(0.8)
        for (i,rect) in fields.enumerated() {
            let anchor=project(CGPoint(x:rect.midX,y:rect.minY+11))
            let width=max(0,min(270,rect.width*scale-8))
            let caption=CGRect(x:anchor.x-width/2,y:anchor.y-9,width:width,height:18)
            if dirtyRect.intersects(caption) {
                let group=chart.groups[i]
                let count=String(group.stars.count)
                let title=group.name
                let full=title+"  ·  "+count
                let short=title.count>6 ? String(title.prefix(5))+"…":title
                label(width>136 ? full:short,in:caption,size:width>85 ? 12.5:11.5,color:Self.palette[i],center:true)
            }
        }
        let coordinates=spots.map{project($0.point)}
        for (i,spot) in spots.enumerated() {
            guard let other=spot.link else {continue}
            let p=coordinates[i],q=coordinates[other]
            guard hypot(p.x-q.x,p.y-q.y)<max(80,bounds.width*0.17)*scale else {continue}
            c.setStrokeColor(rgb(Self.palette[spot.group],0.26))
            c.move(to:p)
            c.addLine(to:q)
            c.strokePath()
        }
        for (i,spot) in spots.enumerated() {
            let p=coordinates[i]
            guard dirtyRect.insetBy(dx:-36,dy:-36).contains(p) else {continue}
            let light=chart.brightness(spot.song.id)
            let active=selected==spot.song.id
            let tint=Self.palette[spot.group]
            let radius=(2.05+light*2.45)*min(1.25,sqrt(scale))
            func disc(_ r:CGFloat)->CGRect {CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r)}
            c.setAlpha(0.35+light*0.62)
            c.draw(Self.halos[spot.group],in:disc(4.6*radius))
            c.setAlpha(1)
            c.setFillColor(rgb(tint,0.78+light*0.22))
            c.fillEllipse(in:disc(radius))
            if light>0.08 || active {
                c.setFillColor(rgb(0xffffff,0.4+0.6*light))
                c.fillEllipse(in:disc(radius*(0.34+0.44*light)))
            }
            if light>0.65 {
                c.setStrokeColor(rgb(0xffffff,0.58*light))
                c.setLineWidth(0.8)
                let s=radius*1.9
                c.move(to:CGPoint(x:p.x-s,y:p.y))
                c.addLine(to:CGPoint(x:p.x+s,y:p.y))
                c.move(to:CGPoint(x:p.x,y:p.y-s))
                c.addLine(to:CGPoint(x:p.x,y:p.y+s))
                c.strokePath()
            }
            if active || hover==i {
                c.setLineWidth(active ? 1.55:1)
                c.setStrokeColor(rgb(active ? 0xffffff:tint))
                c.strokeEllipse(in:disc(radius+4.5))
            }
        }
        if let i=hover,spots.indices.contains(i) {
            hint(spots[i],at:coordinates[i],context:c)
        }
    }

    private func hint(_ spot:Spot,at p:CGPoint,context c:CGContext) {
        let song=spot.song
        let duration=chart.seconds[song.id] ?? 0
        let title=song.title as NSString
        let measured=title.size(withAttributes:[.font:NSFont.systemFont(ofSize:14,weight:.semibold)])
        let width=min(bounds.width-12,min(338,max(210,measured.width+36)))
        let x=min(bounds.maxX-6-width,max(6,p.x-width/2))
        let y=p.y>80 ? p.y-78:p.y+16
        let box=CGRect(x:x,y:y,width:width,height:62)
        let path=CGPath(roundedRect:box,cornerWidth:12,cornerHeight:12,transform:nil)
        c.setFillColor(rgb(0x071729,0.96))
        c.setLineWidth(1)
        c.setStrokeColor(rgb(Self.palette[spot.group],0.65))
        c.addPath(path)
        c.drawPath(using:.fillStroke)
        label(song.title,in:CGRect(x:x+13,y:y+10,width:width-26,height:21),size:14,color:0xffffff,bold:true)
        let time=duration>0 ? RecallStyle.duration(duration):"尚无记录"
        label(song.artist+"  ·  "+time,in:CGRect(x:x+13,y:y+33,width:width-26,height:19),size:12,color:0xb0d3e1)
    }

    #if TEST_ROOM
    var mapPositions:[String:CGPoint] {
        Dictionary(uniqueKeysWithValues:spots.map{($0.song.id,project($0.point))})
    }
    var mapHover:String? {hover.map{spots[$0].song.id}}
    func mapNearest(_ point:CGPoint)->String? {nearest(point).map{spots[$0].song.id}}
    #endif
}
