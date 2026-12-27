import AppKit
import SwiftUI

// Use the rendered row bounds. This keeps a correct hit map across scroll,
// window sizes, the presence of Recently Deleted and changes in text length.
struct PlaylistArea:NSViewRepresentable {
    let key:String
    func makeNSView(context:Context)->RailSpot {RailSpot()}
    func updateNSView(_ spot:RailSpot,context:Context) {spot.key=key}
}
final class RailSpot:NSView {
    var key=""
    private static let rows=NSHashTable<RailSpot>.weakObjects()
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        if window==nil {Self.rows.remove(self)} else {Self.rows.add(self)}
    }
    static func shown(in window:NSWindow)->[RailSpot] {
        rows.allObjects.filter{$0.window===window && !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty && !$0.box.isEmpty}
    }
    var box:NSRect {
        let frame=convert(visibleRect,to:nil)
        guard let clip=enclosingScrollView?.contentView else {return frame}
        return frame.intersection(clip.convert(clip.bounds,to:nil))
    }
}

private final class DragOutline:NSView {
    override func hitTest(_ point:NSPoint)->NSView? {nil}
}
private final class SongBadge:NSView {
    var caption="" {didSet {if oldValue != caption {needsDisplay=true}}}
    var icon:NSImage?
    override var isFlipped:Bool {true}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    override func draw(_ rect:NSRect) {
        let shape=NSBezierPath(roundedRect:bounds.insetBy(dx:0.6,dy:0.6),xRadius:10,yRadius:10)
        NSColor(srgbRed:0.18,green:0.13,blue:0.23,alpha:0.97).setFill();shape.fill()
        let ink=NSColor(srgbRed:1,green:0.82,blue:0.56,alpha:1)
        ink.withAlphaComponent(0.85).setStroke();shape.lineWidth=1;shape.stroke()
        let dst=NSRect(x:6,y:6,width:24,height:24)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect:dst,xRadius:5,yRadius:5).addClip()
        icon?.draw(in:dst,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        NSGraphicsContext.restoreGraphicsState()
        let paragraph=NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let style:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:12.5,weight:.medium),.foregroundColor:ink,.paragraphStyle:paragraph]
        (caption as NSString).draw(in:NSRect(x:38,y:10,width:bounds.width-46,height:19),withAttributes:style)
    }
}

// Local to one window. A drag carries IDs only in memory, never a file
// path, audio data, or playlist contents on a system pasteboard.
@MainActor final class SongDrag {
    private enum Landing {
        case list(String)
        case gap(Int)
        case outside
    }
    private weak var table:SongsView?
    private let badge=SongBadge(frame:NSRect(x:0,y:0,width:183,height:36))
    private let marker=DragOutline()
    private let keys:[String],source:String
    private let reference:[String]
    private let name:String
    private var last=NSPoint.zero
    private var timer:Timer?
    private var landing=Landing.outside
    private let amber=NSColor(srgbRed:1,green:0.78,blue:0.47,alpha:1)

    init?(_ table:SongsView,row:Int,start:NSPoint) {
        guard let adapter=table.events,adapter.lines.indices.contains(row),let view=table.window?.contentView else {return nil}
        let model=adapter.m,entry=adapter.lines[row],point=table.convert(start,from:nil)
        guard model.panel == .music,model.listening.dialog==nil,!model.importing,entry.status != .trash,table.row(at:point)==row,
              point.x>=68,point.x<SongColumns(w:table.bounds.width).format-2,
              !model.listening.selecting || model.listening.marked.contains(entry.id) else {return nil}
        self.table=table
        source=model.listening.page.key
        keys=model.listening.selecting ? model.chosenSongs:[entry.id]
        guard !keys.isEmpty else {return nil}
        reference=adapter.lines.map(\.id)
        name=keys.count==1 ? entry.title:"\(keys.count) 首歌"
        let cell=table.view(atColumn:0,row:row,makeIfNecessary:false) as? TrackCell
        badge.icon=cell?.artwork ?? RecordArt.covers[RecordArt.number(entry.id)]
        badge.wantsLayer=true
        marker.wantsLayer=true
        marker.layer?.borderColor=amber.cgColor
        marker.layer?.borderWidth=2
        view.addSubview(marker,positioned:.above,relativeTo:nil)
        view.addSubview(badge,positioned:.above,relativeTo:nil)
        let clock=Timer(timeInterval:0.16,repeats:true){[weak self] timer in
            guard self != nil else {timer.invalidate();return}
            Task { @MainActor [weak self] in self?.scrollEdge() }
        }
        timer=clock
        RunLoop.main.add(clock,forMode:.common)
    }
    func stop() {
        timer?.invalidate();timer=nil
        badge.removeFromSuperview()
        marker.removeFromSuperview()
    }
    private func scrollEdge() {
        guard timer != nil,let t=table,let window=t.window else {stop();return}
        let main=t.enclosingScrollView,rail=RailSpot.shown(in:window).first?.enclosingScrollView
        for case let scroll? in [main,rail] {
            let clip=scroll.contentView
            guard let doc=scroll.documentView else {continue}
            let p=doc.convert(last,from:nil),bounds=scroll.documentVisibleRect
            guard bounds.contains(p) else {continue}
            let dy:CGFloat=p.y<bounds.minY+16 ? -1:(p.y>bounds.maxY-16 ? 1:0)
            guard dy != 0 else {return}
            let step=scroll===main ? t.rowHeight:36
            let top=min(max(0,doc.bounds.height-bounds.height),max(0,bounds.minY+dy*step))
            guard abs(top-bounds.minY)>1 else {return}
            clip.scroll(to:NSPoint(x:bounds.minX,y:top))
            scroll.reflectScrolledClipView(clip)
            follow(last)
            return
        }
    }
    func follow(_ point:NSPoint) {
        last=point;landing = .outside;marker.isHidden=true
        guard let t=table,let model=t.events?.m,let w=t.window,let view=w.contentView,
              model.panel == .music,model.listening.dialog==nil,!model.importing,model.listening.page.key==source else {return}
        let local=view.convert(point,from:nil)
        let x=local.x+badge.frame.width+14<view.bounds.maxX ? local.x+14:local.x-badge.frame.width-14
        let y=min(view.bounds.height-badge.frame.height-6,max(6,local.y-badge.frame.height/2))
        badge.setFrameOrigin(NSPoint(x:round(max(5,x)),y:round(y)))
        badge.caption="拖到左侧歌单 · "+name
        if let area=RailSpot.shown(in:w).first(where:{$0.box.contains(point)}) {
            landing = .list(area.key)
            marker.layer?.cornerRadius=9
            marker.frame=view.convert(area.box,from:nil)
            marker.isHidden=false
            // Leave the entire name visible, including its count on the right.
            badge.setFrameOrigin(NSPoint(x:round(marker.frame.maxX+10),y:round(y)))
            badge.caption="加入「"+(model.library.lists[area.key]?.name ?? "我喜欢的音乐")+"」"
            return
        }
        let at=t.convert(point,from:nil)
        guard model.canArrangeSongs,t.visibleRect.contains(at),t.numberOfRows==reference.count else {return}
        let target=t.row(at:at)
        let gap=target<0 ? t.numberOfRows:target+(at.y>=t.rect(ofRow:target).midY ? 1:0)
        let lineY=gap==0 ? t.rect(ofRow:0).minY:t.rect(ofRow:gap-1).maxY
        let line=NSRect(x:9,y:min(t.visibleRect.maxY-2,max(t.visibleRect.minY,lineY-1)),width:t.bounds.width-18,height:2)
        marker.layer?.cornerRadius=1
        marker.frame=t.convert(line,to:view)
        marker.isHidden=false
        badge.caption="调整顺序 · "+name
        landing = .gap(gap)
    }
    func commit() {
        defer {stop()}
        guard let adapter=table?.events else {return}
        let m=adapter.m
        guard m.panel == .music,m.listening.dialog==nil,!m.importing,m.listening.page.key==source else {return}
        switch landing {
        case .outside:break
        case .list(let key):
            guard key=="likes" || m.library.lists[key] != nil else {return}
            let count=m.addSongs(keys,to:key,quiet:true)
            let name=m.library.lists[key]?.name ?? "我喜欢的音乐"
            m.clearSelection()
            m.toast(count>0 ? "已加入「\(name)」\(count) 首":"所选歌曲已在「\(name)」")
        case .gap(let gap):
            guard m.library.idList(m.listening.page)==reference else {return}
            m.arrangeSongs(keys,before:gap)
        }
    }
}
