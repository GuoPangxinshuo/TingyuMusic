import AppKit
import QuartzCore

// The camera has one display clock. No SwiftUI layout, state writes,
// network requests or artwork decoding inside the pan/zoom transform loop.
final class AlbumCanvas:NSView {
    let m:Home
    private(set) var lines=[SongLine]()
    private(set) var plan=WallPlan(count:0)
    private(set) var camera=WallMotion()
    private(set) var tiles=[Int:WallCell]()
    private(set) var rendered=0
    private(set) var peakCells=0
    private let refresh=WallRefresh()
    private var pending=false
    // Keep the exact physical displacement for gestures, and sample the
    // position used by the renderer once per display tick.
    private var sampler=WallSampler()
    private var filtered:CGPoint?
    private(set) var paintCenter=CGPoint.zero
    private var visibleCenter:CGPoint {filtered ?? camera.center}
    private var lastDraw:TimeInterval=0
    private var recycled=[WallCell]()
    private let wallArt=NSCache<NSString,WallArtwork>()
    private var lastTick:TimeInterval=0
    private var lastPage="",lastQuery=""
    private var revision:Int?
    private var lastSize=CGSize.zero
    private var reduced=false,low=false,solid=false
    private var hover:Int?,pressed:Int?,keyboard:Int?
    private var heartHit=false
    private var lastTap:(id:String,resume:Bool)?
    private var down=CGPoint.zero,previous=CGPoint.zero,speed=CGPoint.zero
    private var previousTime:TimeInterval=0
    private var dragged=false
    private var padActive=false
    private var current="",playing=false,opening=false
    private var hearts=Set<String>()
    private var tracked:NSTrackingArea?
    private var entering=true,closed=false,hasDialog=false
    private var inFlight=[String:Task<Void,Never>]()
    private var noCover=Set<String>()
    private var artworkVersions=[String:Int]()
    private var renderer:WallRenderer?
    private let surface=CALayer()
    private let feather=CALayer()
    // One stretchable, alpha-only edge treatment. All four edges fade
    // smoothly into the sheet even when a large sleeve is clipped.
    private static let veil=bitmap(224,144) {p in
        let c=p.c
        let colors=[rgb(0xffffff,0),rgb(0xffffff,0.40),rgb(0xffffff,0.84),
                    rgb(0xffffff),rgb(0xffffff,0.84),rgb(0xffffff,0.40),rgb(0xffffff,0)]
        guard let g=CGGradient(colorsSpace:pixelSpace,colors:colors as CFArray,locations:[0,0.09,0.24,0.5,0.76,0.91,1]) else {return}
        c.drawLinearGradient(g,start:.zero,end:CGPoint(x:224,y:0),options:[])
        c.setBlendMode(.destinationIn)
        c.drawLinearGradient(g,start:.zero,end:CGPoint(x:0,y:144),options:[])
    }

    override var isFlipped:Bool {true}
    override var acceptsFirstResponder:Bool {true}
    override func acceptsFirstMouse(for e:NSEvent?)->Bool {true}
    var running:Bool {refresh.running}
    var middle:Int? {plan.nearest(visibleCenter)}
    var centerID:String? {middle.map{lines[$0].id}}
    var canInteract:Bool { !closed && m.liveGraphics && m.usingWall && !m.usingRow && !lines.isEmpty }
    var unit:CGFloat {WallLens.nominal(bounds.size)*camera.zoom}

    #if TEST_ROOM
    static var createdForTests=0
    #endif
    init(_ model:Home) {
        #if TEST_ROOM
        Self.createdForTests += 1
        #endif
        m=model;low=model.quietGraphics
        super.init(frame:.zero)
        wantsLayer=true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        wallArt.countLimit=164;wallArt.totalCostLimit=68*1024*1024
        refresh.advance={ [weak self] frame in self?.tick(frame) }
        feather.contents=Self.veil;feather.contentsScale=2
        feather.contentsCenter=CGRect(x:0.495,y:0.492,width:0.01,height:0.016)
        surface.mask=feather
        surface.masksToBounds=true
        layer?.addSublayer(surface)
        renderer=WallRenderer()
        if let renderer=renderer {
            surface.isHidden=true
            layer?.addSublayer(renderer.screen)
            renderer.fallback={ [weak self] in self?.useLayers() }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("封面墙")
        setAccessibilityHelp("双指向各方向滑动并捏合缩放，或用方向键选择唱片，按回车播放。")
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(accessChanged),name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
    }
    required init?(coder:NSCoder){fatalError()}
    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }
    private func useLayers(){
        guard !closed,let renderer=renderer else {return}
        renderer.disconnect();self.renderer=nil
        for t in tiles.values {t.detach()}
        tiles.removeAll();recycled.removeAll();surface.isHidden=false
        render()
    }
    func activityChanged(){
        guard !closed else {return}
        if !m.surfaceVisible {
            interruptMotion();pauseTicks();renderer?.cancelPending()
        } else if canInteract {
            render()
        }
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        lastSize = .zero;needsLayout=true
    }
    @objc private func accessChanged(){
        reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        solid=NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if reduced {camera.halt();pauseTicks()}
        render()
    }
    func stop(){
        closed=true;pauseTicks();refresh.disconnect();renderer?.disconnect();renderer=nil;wallArt.removeAllObjects();recycled.removeAll()
        for job in inFlight.values {job.cancel()}
        inFlight.removeAll()
        clear()
        if m.activeWall===self {m.activeWall=nil}
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        if window==nil {
            pauseTicks()
            if m.activeWall===self {m.activeWall=nil}
        } else {
            if !closed && m.usingWall && !m.usingRow {m.activeWall=self}
            lastSize = .zero;needsLayout=true
        }
    }
    override func layout() {
        super.layout()
        guard lastSize != bounds.size,!closed else {return}
        lastSize=bounds.size
        CATransaction.begin();CATransaction.setDisableActions(true)
        surface.frame=bounds;feather.frame=surface.bounds
        renderer?.size(bounds,window?.backingScaleFactor ?? 2,quiet:low)
        CATransaction.commit()
        camera.resize(bounds.size,plan:plan)
        render()
    }
    func remember(){
        guard !closed,lastPage==m.listening.page.key,lastQuery==m.listening.query,
              let revision=revision,revision==m.listening.scroll,let i=middle else {return}
        let id=lines[i].id
        let delta=plan.difference(visibleCenter,plan.pieces[i].center)
        m.wallBookmark=WallBookmark(page:lastPage,query:lastQuery,anchor:id,revision:revision,delta:delta,zoom:camera.zoom)
        m.songReturn=SongReturn(page:lastPage,query:lastQuery,revision:revision,first:id,fraction:0,selection:keyboard.map{lines[$0].id})
    }
    private func clear(){
        for t in tiles.values {t.detach()}
        tiles.removeAll(keepingCapacity:true)
        resetSampling()
        hover=nil;pressed=nil;keyboard=nil;dragged=false
    }
    func synchronize(_ items:[SongLine]) {
        guard !closed else {return}
        let state=m.listening
        if window != nil && m.panel == .music && m.usingWall && !m.usingRow && m.activeWall == nil {m.activeWall=self}
        let first=revision==nil
        let pageChange=first || lastPage != state.page.key
        let endSearch=lastQuery != state.query && state.query.isEmpty
        let reset=pageChange || lastQuery != state.query
        let changed=reset || lines != items
        let freshFocus=revision != state.scroll
        let power=m.quietGraphics
        let still=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let opaque=NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let likes=m.library.liked
        // The cover loader may finish while a modal edit suspends the wall.
        // Always submit the latest textures once that edit is dismissed.
        let leavingDialog=hasDialog && state.dialog==nil
        hasDialog=state.dialog != nil
        // A duplicate import can supply art without changing any song row.
        // Keep the camera and untouched tiles, invalidate just those IDs.
        let artworkChanged=artworkVersions != m.artworkVersions
        if artworkChanged {
            for (id,version) in m.artworkVersions where artworkVersions[id] != version {
                noCover.remove(id);wallArt.removeObject(forKey:id as NSString)
                inFlight.removeValue(forKey:id)?.cancel()
                for cell in tiles.values where cell.song.id==id {cell.loaded=false;cell.loading=false}
            }
            artworkVersions=m.artworkVersions
        }
        let needs=changed || artworkChanged || leavingDialog || freshFocus || power != low || still != reduced || opaque != solid ||
            current != m.currentTrack.id || opening != m.opening || playing != m.playing || hearts != likes
        if state.dialog != nil {
            if hover != nil || pressed != nil {hover=nil;pressed=nil;render()}
            camera.halt();pauseTicks()
        }
        guard needs else {return}
        current=m.currentTrack.id;playing=m.playing;opening=m.opening;hearts=likes
        if low != power || still != reduced {pauseTicks();camera.halt()}
        if power != low {
            CATransaction.begin();CATransaction.setDisableActions(true)
            renderer?.size(bounds,window?.backingScaleFactor ?? 2,quiet:power)
            CATransaction.commit()
        }
        low=power;reduced=still;solid=opaque
        lastQuery=state.query;lastPage=state.page.key;revision=state.scroll
        if changed {
            let prior=reset ? nil:middle
            let old=prior.map{lines[$0].id}
            clear()
            camera.halt()
            lines=items
            if plan.pieces.count != lines.count {plan=WallPlan(count:lines.count)}
            camera.resize(bounds.size,plan:plan)
            var id=(reset || freshFocus) ? state.location:old
            var delta=CGPoint.zero
            let saved=m.wallBookmark
            if first || endSearch,let back=m.songReturn,back.page==lastPage,back.revision==revision,back.query==lastQuery {
                id=back.first
                if let saved=saved,saved.anchor==id,saved.page==lastPage,saved.revision==revision,saved.query==lastQuery {
                    delta=saved.delta;camera.zoom=saved.zoom;camera.zoomTarget=saved.zoom
                    camera.resize(bounds.size,plan:plan)
                }
            }
            if !lines.isEmpty {
                let idx=id.flatMap{key in items.firstIndex{$0.id==key}} ?? min(prior ?? 0,items.count-1)
                let p=plan.pieces[idx]
                camera.aim(CGPoint(x:p.x+delta.x,y:p.y+delta.y),plan:plan,immediate:true)
            }
            entering=pageChange
        } else if freshFocus,let key=state.location,let i=items.firstIndex(where:{$0.id==key}) {
            select(i)
        }
        if freshFocus && !changed && state.location==nil {resetSampling();camera.aim(.zero,plan:plan,immediate:reduced)}
        render()
        if !camera.stationary {schedule()}
    }
    private func render() {
        guard m.surfaceVisible else {return}
        pending=false;lastDraw=CACurrentMediaTime()
        paintCenter=visibleCenter
        #if TEST_ROOM
        paintProbe?(lastDraw)
        #endif
        let size=bounds.size
        guard !closed,size.width>1,size.height>1,!lines.isEmpty else {return}
        let lens=WallLens(size:size,center:paintCenter,zoom:camera.zoom,plan:plan,reduced:reduced)
        let margin:CGFloat=low ? 23:43
        var seen=Set<Int>()
        seen.reserveCapacity(70)
        var pieces=[JacketPaint](),front:JacketPaint?,above:JacketPaint?
        if renderer != nil {pieces.reserveCapacity(max(35,tiles.count))}
        CATransaction.begin();CATransaction.setDisableActions(true)
        for (i,slot) in plan.pieces.enumerated() {
            guard let rect=lens.rect(slot,margin:margin) else {continue}
            seen.insert(i)
            let tile:WallCell
            if let old=tiles[i] {tile=old}
            else {
                if let previous=recycled.popLast() {tile=previous;tile.bind(i,lines[i])}
                else {tile=WallCell(i,lines[i],layers:renderer==nil)}
                tiles[i]=tile
                if let img=wallArt.object(forKey:tile.song.id as NSString) {tile.cover(img,animate:false)}
                tile.attach(surface)
                if entering && !reduced && !low && bounds.intersects(rect) {
                    let dist=hypot(rect.midX-size.width*0.5,rect.midY-size.height*0.5)
                    tile.appear(min(0.13,Double(dist)*0.00026))
                }
            }
            let x=abs(rect.midX-size.width*0.5),y=abs(rect.midY-size.height*0.5)
            let distance=max(x/rect.width,y/rect.height)
            let radius=max(0,min(1,(0.51-distance)/0.25))
            let focus=Float(radius*radius*(3-2*radius))
            if let value=tile.place(rect,hover:hover==i,pressed:pressed==i,selected:keyboard==i,playing:playing,
                       active:current==tile.song.id,opening:opening,liked:hearts.contains(tile.song.id),
                       focus:focus,motion:!reduced && !low,low:low,
                       light:CGPoint(x:tanh((size.width/2-rect.midX)/200+camera.drift.x*0.55),
                                     y:tanh((size.height/2-rect.midY)/150+camera.drift.y*0.53)),solid:solid,now:lastDraw) {
                if tile.layerOrder==2 {above=value}
                else if tile.layerOrder==1 {front=value}
                else {pieces.append(value)}
                if tile.moving {pending=true}
            }
        }
        for i in tiles.keys where !seen.contains(i) {
            if let previous=tiles.removeValue(forKey:i) {
                previous.detach()
                if recycled.count<14 {recycled.append(previous)}
            }
        }
        CATransaction.commit()
        if let renderer=renderer {
            if let item=front {pieces.append(item)}
            if let item=above {pieces.append(item)}
            #if TEST_ROOM
            var frame=WallFrame(size:size,records:pieces)
            if let probe=presentProbe {
                let stamp=lastDraw
                frame.presented={probe(stamp,$0)}
            }
            #else
            let frame=WallFrame(size:size,records:pieces)
            #endif
            let visible=m.liveGraphics && window?.occlusionState.contains(.visible)==true && (window?.alphaValue ?? 0)>0
            renderer.submit(frame,visible:visible)
            if pending {schedule()}
        }
        entering=false
        rendered &+= 1
        peakCells=max(peakCells,tiles.count)
        loadArt()
    }

    // Only fetch sleeves near the viewport, in centre-first order. Each
    // task owns its ID. Fast reversals cannot attach art to the wrong cell.
    private func loadArt(){
        let cap=low ? 2:3
        guard canInteract,inFlight.count<cap else {return}
        while inFlight.count<cap {
            var candidate:WallCell?,distance=CGFloat.infinity
            for t in tiles.values where !t.loaded && !t.loading {
                if !t.song.canPlay || noCover.contains(t.song.id) {t.loaded=true;continue}
                if inFlight[t.song.id] != nil {continue}
                let d=hypot(t.frame.midX-bounds.midX,t.frame.midY-bounds.midY)
                if d<distance {distance=d;candidate=t}
            }
            guard let tile=candidate else {break}
            let key=tile.song.id
            let notes=m.notesFor(key)
            let extent=plan.pieces[tile.index].side
            let side:CGFloat=extent>=4 ? 197:(extent>=3 ? 142:110)
            tile.loading=true
            inFlight[key]=Task { @MainActor [weak self] in
                let art=await notes.wallCover(side:side)
                guard !Task.isCancelled,let self=self,!self.closed else {return}
                self.inFlight[key]=nil
                if let art=art {self.wallArt.setObject(art,forKey:key as NSString,cost:art.cost)}
                else {self.noCover.insert(key)}
                // A fast reversal can bring the same record back on a
                // different layer before decoding its artwork has finished.
                if let match=self.tiles.values.first(where:{$0.song.id==key}){
                    match.cover(art,animate:!self.low && !self.reduced && !self.running)
                    if self.renderer != nil && art != nil {self.pending=true;self.schedule()}
                }
                self.loadArt()
            }
        }
    }
    private func schedule(){
        guard canInteract,!running,(!camera.stationary || pending || sampler.active) else {return}
        lastTick=CACurrentMediaTime()
        refresh.start(window?.screen,low:low)
    }
    private func resetSampling(){sampler.reset();filtered=nil}
    private func interruptMotion(){
        let center=visibleCenter
        resetSampling()
        camera.center=center
        camera.halt()
    }
    private func pauseTicks(){refresh.pause();pending=false;resetSampling()}
    private func tick(_ frame:TimeInterval){
        let now=CACurrentMediaTime()
        guard canInteract,window != nil else {camera.halt();pauseTicks();return}
        let dt=now-lastTick;lastTick=now
        let old=paintCenter,zoom=camera.zoom,drift=camera.drift
        camera.step(dt:dt,now:now,plan:plan)
        if sampler.active {
            let point=sampler.sample(at:frame,plan:plan)
            filtered=sampler.active ? point:nil
        }
        let settling=now-camera.lastInput>0.034 && camera.drift != drift
        if pending || visibleCenter != old || camera.zoom != zoom || settling {render()}
        if !pending && !sampler.active && (camera.stationary || (camera.tracking && camera.drift == .zero && camera.center==camera.target)) {pauseTicks()}
    }
    private func select(_ i:Int){
        guard plan.pieces.indices.contains(i) else {return}
        hover=nil;keyboard=i
        interruptMotion()
        camera.aim(plan.pieces[i].center,plan:plan,immediate:reduced)
        render();schedule()
    }
    private func shift(_ dx:CGFloat,_ dy:CGFloat,precise:Bool,stamp:TimeInterval?=nil){
        guard canInteract else {return}
        if hover != nil {toolTip=nil}
        hover=nil;keyboard=nil
        let now=CACurrentMediaTime()
        if !precise {resetSampling()}
        camera.pan(x:dx,y:dy,unit:unit,plan:plan,now:now,instant:precise,reduce:reduced)
        if precise && !reduced,let input=stamp {
            let t=input.isFinite && input>0 && abs(input-now)<0.15 ? input:now
            sampler.push(camera.center,at:t,plan:plan)
        }
        if precise || reduced {directFeedback()} else {schedule()}
    }
    // One immediate response on contact. Combine further input samples
    // before the next refresh when the pad reports faster than the display.
    private func directFeedback() {
        if !running && CACurrentMediaTime()-lastDraw>(low ? 0.029:0.012) {render()}
        else {pending=true}
        schedule()
    }
    override func scrollWheel(with e:NSEvent){
        guard canInteract else {return}
        let precise=e.hasPreciseScrollingDeltas
        let phase=e.momentumPhase.isEmpty ? e.phase:e.momentumPhase
        if precise && e.momentumPhase.isEmpty &&
            (phase.contains(.began) || (!padActive && !camera.tracking && (camera.spring || camera.coast != .zero))) {
            // A finger touching down during an automatic recenter takes
            // control exactly where the covers are, not at the destination.
            interruptMotion()
        }
        if precise && !phase.isEmpty {
            if phase.contains(.began) || phase.contains(.changed) {
                padActive=true;camera.tracking=true
            } else if phase.contains(.ended) || phase.contains(.cancelled) {
                padActive=false;camera.tracking=false
                schedule()
            }
        } else if padActive {padActive=false;camera.tracking=false}
        var dx=e.scrollingDeltaX,dy=e.scrollingDeltaY
        if e.modifierFlags.contains(.shift),abs(dx)<0.001 {dx=dy;dy=0}
        if e.modifierFlags.contains(.option) {
            changeZoom((precise ? camera.zoom:camera.zoomTarget)*exp(dy*(precise ? 0.007:0.085)),point:local(e),direct:precise)
        } else if dx != 0 || dy != 0 {
            let multiplier:CGFloat=precise ? 1:36
            shift(dx*multiplier,dy*multiplier,precise:precise,stamp:e.timestamp)
        }
    }
    private func changeZoom(_ z:CGFloat,point:CGPoint,direct:Bool){
        guard canInteract else {return}
        keyboard=nil;hover=nil
        if sampler.active {interruptMotion()}
        camera.changeScale(z,near:point,size:bounds.size,plan:plan,direct:direct || reduced,reduced:reduced)
        if direct || reduced {directFeedback()} else {schedule()}
    }
    func zoomStep(_ direction:Int) {
        let next=direction==0 ? 1:camera.zoomTarget*(direction<0 ? 1/1.2:1.2)
        changeZoom(next,point:CGPoint(x:bounds.midX,y:bounds.midY),direct:false)
    }
    override func magnify(with event:NSEvent) {
        changeZoom(camera.zoom*max(0.2,1+event.magnification),point:local(event),direct:true)
    }
    override func smartMagnify(with event:NSEvent) {
        changeZoom(camera.zoom>1.12 ? 1:1.52,point:local(event),direct:false)
    }
    private func local(_ e:NSEvent)->CGPoint {convert(e.locationInWindow,from:nil)}
    private func hit(_ p:CGPoint)->WallCell? {
        guard bounds.contains(p) else {return nil}
        return tiles.values.first{$0.frame.contains(p)}
    }
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let area=tracked {removeTrackingArea(area)}
        let area=NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.inVisibleRect,.mouseMoved,.mouseEnteredAndExited],owner:self,userInfo:nil)
        addTrackingArea(area);tracked=area
    }
    override func mouseEntered(with e:NSEvent){mouseMoved(with:e)}
    override func mouseMoved(with e:NSEvent){
        guard canInteract,!dragged,!camera.tracking,!sampler.active else {return}
        let found=hit(local(e))
        if found?.index != hover {
            hover=found?.index
            toolTip=found.map{$0.song.title+" · "+$0.song.artist+"  ｜  右键管理歌曲"}
            render()
        }
        if found != nil {NSCursor.pointingHand.set()}else{NSCursor.openHand.set()}
    }
    override func mouseExited(with e:NSEvent){
        if hover != nil {hover=nil;render()}
        if !dragged {NSCursor.arrow.set()}
    }
    override func mouseDown(with e:NSEvent){
        guard canInteract else {return}
        window?.makeFirstResponder(self)
        if e.clickCount<=1 {lastTap=nil}
        down=local(e);previous=down;previousTime=e.timestamp
        padActive=false;interruptMotion();pauseTicks();camera.tracking=true
        speed = .zero;dragged=false;keyboard=nil
        let tile=hit(down)
        pressed=tile?.index;heartHit=tile?.hitsHeart(down)==true
        render()
    }
    override func mouseDragged(with e:NSEvent){
        guard canInteract,camera.tracking else {return}
        let p=local(e)
        guard dragged || hypot(p.x-down.x,p.y-down.y)>4 else {return}
        dragged=true;pressed=nil;NSCursor.closedHand.set()
        let dx=p.x-previous.x,dy=p.y-previous.y
        let dt=max(0.005,e.timestamp-previousTime)
        let a=CGFloat(dt>0.095 ? 1:0.44)
        speed=CGPoint(x:speed.x*(1-a)+dx/CGFloat(dt)*a,y:speed.y*(1-a)+dy/CGFloat(dt)*a)
        previous=p;previousTime=e.timestamp
        shift(dx,dy,precise:true)
    }
    override func mouseUp(with e:NSEvent){
        let selected=pressed
        pressed=nil;camera.tracking=false
        let didDrag=dragged
        dragged=false
        guard canInteract else {return}
        let pos=local(e)
        let found=hit(pos)
        if found==nil {NSCursor.openHand.set()} else {NSCursor.pointingHand.set()}
        if didDrag {
            if !reduced && e.timestamp-previousTime<0.092 {camera.toss(speed,unit:unit,now:CACurrentMediaTime())}
            schedule();return
        }
        render()
        // A first click starts centring the cover. The second can land
        // over a gap or another cover as the whole sheet slides underneath.
        if e.clickCount==2,let tap=lastTap,tap.id==m.currentTrack.id {
            lastTap=nil
            if tap.resume && !m.playing && !m.opening {m.togglePlay()}
            m.showPlayer(true)
            return
        }
        guard let tile=found,tile.index==selected else {
            if e.clickCount==2 {zoomStep(0)}
            return
        }
        if heartHit && tile.hitsHeart(pos) {m.toggleLike(tile.song.id);return}
        if tile.song.canPlay {lastTap=(tile.song.id,m.currentTrack.id==tile.song.id && (m.playing || m.opening))}
        play(tile.index)
    }
    private func play(_ i:Int){
        guard lines.indices.contains(i) else {return}
        let song=lines[i]
        if song.canPlay {
            select(i)
            m.playLine(song)
        } else {m.setDialog(.details(song.id))}
    }
    override func rightMouseDown(with e:NSEvent){
        guard canInteract,let tile=hit(local(e)) else {return}
        lastTap=nil;interruptMotion();pauseTicks()
        m.setDialog(.details(tile.song.id))
    }
    func key(_ e:NSEvent)->Bool {
        guard canInteract else {return false}
        if e.keyCode==36 || e.keyCode==76 {
            guard let i=keyboard ?? middle else {return false}
            if !e.isARepeat {play(i)};return true
        }
        if e.keyCode==51 || e.keyCode==117 {
            guard let i=keyboard else {return false}
            if !e.isARepeat {m.requestRemove([lines[i].id])};return true
        }
        guard [123,124,125,126].contains(e.keyCode) else {return false}
        let dx=e.keyCode==123 ? -1:(e.keyCode==124 ? 1:0)
        let dy=e.keyCode==125 ? 1:(e.keyCode==126 ? -1:0)
        let p=keyboard.map{plan.pieces[$0].center} ?? visibleCenter
        if let i=plan.nearest(p,dx:dx,dy:dy) {select(i)}
        return true
    }
    #if TEST_ROOM
    // A fixed camera step for isolated render tests. This never reads the
    // desktop, screen, other windows or an audio stream.
    var paintProbe:((TimeInterval)->Void)?
    var presentProbe:((TimeInterval,TimeInterval)->Void)?
    var usesMetal:Bool {renderer != nil}
    var gpuName:String {renderer?.deviceName ?? "Core Animation"}
    var lowPowerDevice:Bool {renderer?.isIntegrated == true}
    var targetSize:CGSize {renderer?.screen.drawableSize ?? .zero}
    var submittedFrames:Int {renderer?.submissions ?? 0}
    func beginWallCapture(scale:CGFloat)->()->Void {
        guard let engine=renderer else {return {}}
        if pending {render()}
        guard let image=engine.capture(scale:scale) else {
            print("wall capture failed");return {}
        }
        let photo=CALayer()
        photo.frame=bounds;photo.contentsScale=scale
        photo.contents=image
        layer?.addSublayer(photo)
        engine.screen.isHidden=true
        return {photo.removeFromSuperlayer();engine.screen.isHidden=false}
    }
    var reflectedSong:String {current}
    var reflectedPlaying:Bool {playing}
    var reflectedRevision:Int? {revision}
    var awaitingArt:Bool {!inFlight.isEmpty}
    func inspect(_ motion:WallMotion) {
        pauseTicks()
        camera=motion
        camera.resize(bounds.size,plan:plan)
        render()
    }
    #endif
    override func accessibilityChildren()->[Any]? {
        guard let window=window else {return []}
        let visible=tiles.values.filter{$0.frame.intersects(bounds)}.sorted{$0.index<$1.index}
        return visible.map { tile -> NSAccessibilityElement in
            let element=WallItem()
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel(tile.song.title+" · "+tile.song.artist)
            let rect=window.convertToScreen(convert(tile.frame.intersection(bounds),to:nil))
            element.setAccessibilityFrame(rect)
            let id=tile.song.id
            element.trigger={ [weak self] in
                guard let self=self,self.canInteract,let i=self.lines.firstIndex(where:{$0.id==id}) else {return false}
                self.play(i);return true
            }
            return element
        }
    }
}

private final class WallItem:NSAccessibilityElement {
    var trigger:(()->Bool)?
    override func accessibilityPerformPress()->Bool {trigger?() ?? false}
}
