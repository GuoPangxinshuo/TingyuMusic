import AppKit
import SwiftUI
import QuartzCore

struct CoverStrip:NSViewRepresentable {
    @ObservedObject var m:Home
    let lines:[SongLine]
    func makeNSView(context:Context)->CoverStripView {CoverStripView(m)}
    func updateNSView(_ view:CoverStripView,context:Context) {view.synchronize(lines)}
    static func dismantleNSView(_ view:CoverStripView,coordinator:()) {view.stop()}
}

// Titles live outside the art. Moving the row updates layer geometry only.
// A small, fixed number of sleeves is mounted, including a gutter for prefetch.
private final class StripSleeve {
    let root=CALayer(),art=CALayer(),rim=CALayer(),title=CATextLayer(),artist=CATextLayer()
    let id:String
    var frame=CGRect.zero
    var loaded=false
    private let under=CALayer(),dot=CALayer()
    private var lastSide:CGFloat=0
    init(song:SongLine,scale:CGFloat) {
        id=song.id
        root.addSublayer(under)
        under.addSublayer(art);art.addSublayer(rim)
        under.shadowColor=rgb(0x113748);under.shadowOffset=CGSize(width:0,height:6)
        art.contentsGravity = .resizeAspectFill
        art.masksToBounds=true;art.cornerCurve = .continuous
        art.contents=RecordArt.sleeves[RecordArt.number(song.id)]
        art.magnificationFilter = .nearest
        rim.cornerCurve = .continuous;rim.borderWidth=0.7;rim.borderColor=rgb(0x133746,0.12)
        dot.backgroundColor=rgb(0xb0f8e9);dot.cornerRadius=2.5
        dot.borderColor=rgb(0x173a44);dot.borderWidth=0.7
        root.addSublayer(dot)
        for label in [title,artist] {
            root.addSublayer(label)
            label.contentsScale=scale
            label.shadowColor=rgb(0x061927);label.shadowOpacity=0.98
            label.shadowRadius=1.15;label.shadowOffset=CGSize(width:0,height:0.65)
            label.shouldRasterize=true;label.rasterizationScale=scale
            label.truncationMode = .end
            label.alignmentMode = .center
        }
        title.string=song.title
        title.font=NSFont.systemFont(ofSize:16,weight:.semibold)
        title.fontSize=16;title.foregroundColor=rgb(0xffffff)
        artist.string=song.artist.isEmpty ? song.album:song.artist
        artist.font=NSFont.systemFont(ofSize:13,weight:.medium)
        artist.fontSize=13;artist.foregroundColor=rgb(0xf0f9fd)
    }
    func display(_ photo:CGImage) {
        art.magnificationFilter = .linear;art.contents=photo;loaded=true
    }
    func place(x:CGFloat,y:CGFloat,side:CGFloat,focus:CGFloat,hover:Bool,current:Bool,pressed:Bool,scale:CGFloat) {
        let size=side*(0.79+0.21*focus)*(pressed ? 0.982:1)
        let w=side*0.95
        if side != lastSide {
            lastSide=side
            let rect=CGRect(x:0,y:0,width:side,height:side)
            let r=side*0.057
            under.bounds=rect;art.frame=rect;rim.frame=rect
            art.cornerRadius=r;rim.cornerRadius=r
            under.shadowPath=CGPath(roundedRect:rect,cornerWidth:r,cornerHeight:r,transform:nil)
            title.bounds=CGRect(x:0,y:0,width:w,height:23)
            artist.bounds=CGRect(x:0,y:0,width:w,height:19)
            dot.bounds=CGRect(x:0,y:0,width:5,height:5)
        }
        let mid=y-(hover ? 3:0)
        func align(_ a:CGFloat)->CGFloat {(a*scale).rounded()/scale}
        under.position=CGPoint(x:align(x),y:align(mid))
        under.setAffineTransform(.init(scaleX:size/side,y:size/side))
        under.shadowOpacity=Float(0.10+0.09*focus);under.shadowRadius=7+4*focus
        let bottom=mid+size/2
        let t=0.87+0.13*focus
        title.setAffineTransform(.init(scaleX:t,y:t))
        title.position=CGPoint(x:align(x),y:align(bottom+25))
        artist.position=CGPoint(x:align(x),y:align(bottom+47))
        dot.position=CGPoint(x:align(x),y:align(bottom+65))
        dot.isHidden = !current
        title.foregroundColor=current ? rgb(0xd4fff2):rgb(0xffffff)
        root.opacity=1
        frame=CGRect(x:x-size/2,y:mid-size/2,width:size,height:size+59)
    }
}

final class CoverStripView:NSView {
    private let m:Home
    private var songs=[SongLine]()
    private var tiles=[Int:StripSleeve]()
    private var versions=[String:Int]()
    private var artwork=NSCache<NSString,WallArtwork>()
    private var missing=Set<String>()
    private var pending=[String:Task<Void,Never>]()
    private var page="",query="",playingID=""
    private var revision:Int?
    private var position:CGFloat=0
    private var target:Int?
    private var start:CGFloat=0
    private var started:TimeInterval=0
    private var delay:DispatchWorkItem?
    private var refresh=WallRefresh()
    private var lastSize=CGSize.zero
    private var pressed:Int?,over:Int?
    private var down:CGPoint?,baseline:CGFloat=0,dragging=false
    private var tracked:NSTrackingArea?
    private var closed=false
    private var parked=false
    private var low=false
    private var reduced=false
    private let counter=CATextLayer()
    private var counterText=""
    private var movedByUser=false
    private var last:Int {max(0,songs.count-1)}
    private var nearest:Int {min(last,max(0,Int(position.rounded())))}
    var selection:Int {target ?? nearest}
    var centerID:String? {songs.indices.contains(selection) ? songs[selection].id:nil}
    private var interactive:Bool {!closed && !parked && m.liveGraphics && m.usingRow && !songs.isEmpty}
    private var side:CGFloat {max(72,min(352,min((bounds.height-117).rounded(.down),(bounds.width*0.305).rounded(.down))))}
    private var step:CGFloat {side*0.996+8}
    private var scale:CGFloat {window?.backingScaleFactor ?? 2}
    override var isFlipped:Bool {true}
    override var acceptsFirstResponder:Bool {true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    init(_ model:Home) {
        m=model
        super.init(frame:.zero)
        wantsLayer=true;layer?.masksToBounds=true
        artwork.countLimit=32;artwork.totalCostLimit=34*1024*1024
        counter.alignmentMode = .center
        counter.font=NSFont.monospacedDigitSystemFont(ofSize:12,weight:.medium);counter.fontSize=12
        counter.foregroundColor=rgb(0xffffff)
        counter.shadowColor=rgb(0x061927);counter.shadowOpacity=0.98
        counter.shadowRadius=1.15;counter.shadowOffset=CGSize(width:0,height:0.65)
        counter.shouldRasterize=true
        layer?.addSublayer(counter)
        // Fade the outgoing tile itself (see render), keeping the rest of
        // the window free of a screen-sized transparent gradient.
        refresh.advance={ [weak self] _ in self?.advance() }
        setAccessibilityElement(true);setAccessibilityRole(.group)
        setAccessibilityLabel("横排封面")
        setAccessibilityHelp("左右滑动或按方向键挑选，按回车或点封面播放。")
    }
    required init?(coder:NSCoder){fatalError()}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window==nil {park()}
        else if !closed && m.usingRow && m.panel == .music {
            parked=false;m.activeRow=self;render()
        }
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        clear();render()
    }
    override func layout() {
        super.layout()
        guard lastSize != bounds.size else {return}
        lastSize=bounds.size
        render()
    }
    func activityChanged() {
        guard !closed,!parked else {return}
        if m.surfaceVisible {render()}
        else {
            let restore=selection
            halt();position=CGFloat(restore);over=nil;pressed=nil;down=nil;dragging=false
        }
    }
    #if TEST_ROOM
    var animating:Bool {refresh.running}
    var centerHasArtworkForTest:Bool {tiles[selection]?.loaded == true}
    #endif
    // SwiftUI may retain an outgoing NSView while it fades. Relinquish
    // keyboard ownership and decoding immediately, keeping only the last
    // composited pixels for the transition. A quick reversal can reuse them.
    func park() {
        parked=true
        let index=selection
        halt();position=CGFloat(index);pressed=nil;dragging=false;over=nil;down=nil
        if m.activeRow===self {m.activeRow=nil}
        for job in pending.values {job.cancel()}
        pending.removeAll()
    }
    func stop() {
        park();closed=true;refresh.disconnect();clear()
    }
    private func clear() {
        for tile in tiles.values {tile.root.removeFromSuperlayer()}
        tiles.removeAll(keepingCapacity:true)
        over=nil;pressed=nil;down=nil;dragging=false
    }
    func remember() {
        guard !closed,page==m.listening.page.key,query==m.listening.query,
              let rev=revision,rev==m.listening.scroll,let id=centerID else {return}
        m.songReturn=SongReturn(page:page,query:query,revision:rev,first:id,fraction:0,selection:id)
    }
    func synchronize(_ rows:[SongLine]) {
        guard !closed else {return}
        guard m.usingRow,m.panel == .music else {park();return}
        let returning=parked
        parked=false
        if window != nil {m.activeRow=self}
        let ui=m.listening
        let newPage=revision==nil || ui.page.key != page
        let lookup=query != ui.query
        let locate=revision != ui.scroll
        let changed=rows != songs || newPage || lookup
        let newID=m.currentTrack.id
        if ui.dialog != nil {halt();pressed=nil;over=nil}
        let wasLow=low
        low=m.quietGraphics
        reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if (low != wasLow || reduced),let aim=target {halt();position=CGFloat(aim)}
        if versions != m.artworkVersions {
            for (id,n) in m.artworkVersions where versions[id] != n {
                artwork.removeObject(forKey:id as NSString);missing.remove(id)
                pending.removeValue(forKey:id)?.cancel()
                for item in tiles.values where item.id==id {item.loaded=false}
            }
            versions=m.artworkVersions
        } else if !returning && !changed && !locate && newID==playingID && wasLow==low && ui.dialog==nil {return}
        let prior=centerID
        let keep=selection
        let wasFollowing=prior==playingID && !movedByUser
        if changed || locate {
            halt();clear()
            page=ui.page.key;query=ui.query;revision=ui.scroll;songs=rows
            var focus=(newPage || locate || lookup) ? ui.location:prior
            if newPage || lookup || locate {movedByUser=false}
            if newPage || (lookup && query.isEmpty),let back=m.songReturn,
               back.page==page,back.revision==revision,back.query==query {
                focus=back.selection ?? back.first
            }
            let fallback=(newPage || lookup || locate) ? (songs.firstIndex{$0.id==newID} ?? 0):min(keep,last)
            position=CGFloat(focus.flatMap{key in songs.firstIndex{$0.id==key}} ?? fallback)
        } else if playingID != newID,wasFollowing,let i=songs.firstIndex(where:{$0.id==newID}) {
            select(i,manual:false)
        }
        playingID=newID;render()
    }
    private func render() {
        guard m.surfaceVisible,!closed,!parked,!songs.isEmpty,bounds.width>2,bounds.height>2,let layer=layer else {return}
        let size=side,stride=step,density=scale
        let reach=Int((bounds.midX/stride).rounded(.up))+1
        let visible=max(0,nearest-reach)...min(last,nearest+reach)
        let y=bounds.midY-39
        CATransaction.begin();CATransaction.setDisableActions(true)
        for i in tiles.keys where !visible.contains(i) {tiles.removeValue(forKey:i)?.root.removeFromSuperlayer()}
        for i in visible {
            let item:StripSleeve
            if let t=tiles[i] {item=t}
            else {
                item=StripSleeve(song:songs[i],scale:density)
                if let cached=artwork.object(forKey:item.id as NSString) {item.display(cached.photo)}
                tiles[i]=item;layer.insertSublayer(item.root,below:counter)
            }
            let shift=CGFloat(i)-position
            let x=bounds.midX+shift*stride
            let f=max(0,1-abs(shift))
            item.place(x:x,y:y,side:size,focus:f*f*(3-2*f),hover:i==over,current:item.id==playingID,pressed:i==pressed,scale:density)
            // Keep neighbouring art in the prefetch gutter but do not expose
            // a disconnected sliver when the row has come to rest.
            let exposed=item.frame.intersection(bounds).width
            let intoView=min(1,max(0,(exposed-8)/max(32,size*0.32)))
            item.root.opacity *= Float(intoView*intoView*(3-2*intoView))
        }
        let next="\(nearest+1)  /  \(songs.count)"
        if counterText != next {counter.string=next;counterText=next}
        counter.contentsScale=density;counter.rasterizationScale=density
        counter.frame=CGRect(x:bounds.midX-68,y:min(bounds.height-19,y+size/2+76),width:136,height:18)
        CATransaction.commit()
        load()
    }
    private func load() {
        let maxJobs=low ? 1:2
        guard pending.count<maxJobs,interactive else {return}
        for i in tiles.keys.sorted(by:{abs($0-nearest)<abs($1-nearest)}) {
            guard let item=tiles[i],!item.loaded,songs[i].canPlay else {continue}
            let key=item.id
            guard !missing.contains(key),pending[key]==nil else {continue}
            let notes=m.notesFor(key)
            pending[key]=Task { @MainActor [weak self] in
                let picture=await notes.wallCover(side:336)
                guard !Task.isCancelled,let self=self,!self.closed else {return}
                self.pending[key]=nil
                if let art=picture {
                    self.artwork.setObject(art,forKey:key as NSString,cost:art.cost)
                    CATransaction.begin();CATransaction.setDisableActions(true)
                    for tile in self.tiles.values where tile.id==key {tile.display(art.photo)}
                    CATransaction.commit()
                } else {self.missing.insert(key)}
                self.load()
            }
            if pending.count>=maxJobs {break}
        }
    }
    // Respect native trackpad momentum. A short debounce also covers a mouse
    // wheel without phase events, then the nearest sleeve settles at centre.
    private func halt() {
        delay?.cancel();delay=nil
        refresh.pause();target=nil
    }
    private func select(_ index:Int,manual:Bool=true) {
        guard !songs.isEmpty else {return}
        let i=max(0,min(last,index))
        if manual {movedByUser=songs[i].id != m.currentTrack.id}
        delay?.cancel();delay=nil;over=nil
        if !m.surfaceVisible || reduced || abs(position-CGFloat(i))<0.002 || abs(position-CGFloat(i))>5 {
            halt();position=CGFloat(i);render();return
        }
        start=position;started=CACurrentMediaTime();target=i
        refresh.start(window?.screen,low:low)
    }
    private func advance() {
        guard let aim=target,interactive else {halt();return}
        let t=min(1,max(0,CGFloat((CACurrentMediaTime()-started)/0.255)))
        let rest=1-t
        position=CGFloat(aim)+(start-CGFloat(aim))*rest*rest*rest
        if t>=1 {halt()}
        render()
    }
    override func scrollWheel(with event:NSEvent) {
        guard interactive else {return}
        let dx=event.scrollingDeltaX,dy=event.scrollingDeltaY
        let amount=abs(dx)>=abs(dy) ? dx:dy
        guard amount != 0 else {return}
        if !event.hasPreciseScrollingDeltas {select(selection+(amount>0 ? -1:1));return}
        halt();over=nil;pressed=nil;movedByUser=true
        position=max(0,min(CGFloat(last),position-amount/step))
        render()
        let job=DispatchWorkItem { [weak self] in
            guard let self=self,self.interactive else {return}
            self.select(self.nearest)
        }
        delay=job
        DispatchQueue.main.asyncAfter(deadline:.now()+0.105,execute:job)
    }
    func key(_ event:NSEvent)->Bool {
        guard interactive else {return false}
        switch event.keyCode {
        case 123,124:select(selection+(event.keyCode==123 ? -1:1))
        case 115:select(0)
        case 119:select(last)
        case 36,76:if !event.isARepeat {play(selection)}
        default:return false
        }
        return true
    }
    private func hit(_ point:CGPoint)->Int? {tiles.first{$0.value.frame.contains(point)}?.key}
    private func point(_ event:NSEvent)->CGPoint {convert(event.locationInWindow,from:nil)}
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old=tracked {removeTrackingArea(old)}
        let next=NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.inVisibleRect,.mouseEnteredAndExited,.mouseMoved],owner:self,userInfo:nil)
        addTrackingArea(next);tracked=next
    }
    override func mouseEntered(with event:NSEvent) {mouseMoved(with:event)}
    override func mouseMoved(with event:NSEvent) {
        guard interactive,!dragging,target==nil else {return}
        let i=hit(point(event))
        guard over != i else {return}
        over=i;(i==nil ? NSCursor.openHand:NSCursor.pointingHand).set();render()
    }
    override func mouseExited(with event:NSEvent) {
        if over != nil {over=nil;render()}
        if !dragging {NSCursor.arrow.set()}
    }
    override func mouseDown(with event:NSEvent) {
        guard interactive else {return}
        window?.makeFirstResponder(self)
        halt();down=point(event);pressed=hit(point(event));baseline=position;dragging=false;render()
    }
    override func mouseDragged(with event:NSEvent) {
        guard interactive,let anchor=down else {return}
        let delta=point(event).x-anchor.x
        guard dragging || abs(delta)>4 else {return}
        dragging=true;pressed=nil;over=nil;movedByUser=true;NSCursor.closedHand.set()
        position=max(0,min(CGFloat(last),baseline-delta/step));render()
    }
    override func mouseUp(with event:NSEvent) {
        let was=pressed,drag=dragging
        down=nil;pressed=nil;dragging=false;NSCursor.arrow.set()
        guard interactive else {return}
        if drag {select(nearest);return}
        if event.clickCount==2,let id=centerID,id==m.currentTrack.id {m.showPlayer(true);return}
        if let i=was,hit(point(event))==i {play(i)} else {select(nearest)}
    }
    override func rightMouseDown(with event:NSEvent) {
        guard interactive,let i=hit(point(event)) else {return}
        halt();m.setDialog(.details(songs[i].id))
    }
    private func play(_ index:Int) {
        guard interactive,songs.indices.contains(index) else {return}
        let entry=songs[index]
        select(index);movedByUser=false
        if entry.canPlay {m.playLine(entry)} else {m.setDialog(.details(entry.id))}
    }
    override func accessibilityChildren()->[Any]? {
        guard let window=window else {return []}
        return tiles.keys.sorted().compactMap { i -> NSAccessibilityElement? in
            guard let tile=tiles[i],tile.frame.intersects(bounds) else {return nil}
            let song=songs[i]
            let item=StripAccessibilityItem()
            item.setAccessibilityParent(self);item.setAccessibilityRole(.button)
            item.setAccessibilityLabel(song.title+" · "+song.artist+(selection==i ? "，已选中":""))
            item.setAccessibilityFrame(window.convertToScreen(convert(tile.frame.intersection(bounds),to:nil)))
            item.press={ [weak self] in
                guard let self=self,self.interactive,let j=self.songs.firstIndex(where:{$0.id==song.id}) else {return false}
                self.play(j);return true
            }
            return item
        }
    }
}
private final class StripAccessibilityItem:NSAccessibilityElement {
    var press:(()->Bool)?
    override func accessibilityPerformPress()->Bool {press?() ?? false}
}
