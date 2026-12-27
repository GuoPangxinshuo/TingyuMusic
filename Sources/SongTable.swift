import AppKit
import SwiftUI
import CoreText

struct SongColumns {
    let w:CGFloat
    var number:CGFloat {17}
    var heart:CGFloat {47}
    var art:CGFloat {73}
    var title:CGFloat {w<680 ? 108:113}
    var albumShown:Bool {w>=680}
    var room:CGFloat {max(272,w-title-148)}
    var artist:CGFloat {title+floor(room*(albumShown ? 0.43:0.60))}
    var album:CGFloat {title+floor(room*0.715)}
    func onArtist(_ x:CGFloat)->Bool {x>=artist && x<(albumShown ? album:format)-10}
    var format:CGFloat {w-139}
    var time:CGFloat {w-82}
    var menu:CGFloat {w-34}
}

struct SongHeader:View {
    @ObservedObject var m:Home
    var body:some View {
        GeometryReader {g in
            let c=SongColumns(w:g.size.width)
            ZStack(alignment:.leading) {
                Color(0xeaf3f1)
                Text(m.listening.selecting ? "选":"#").offset(x:c.number)
                header("歌名",.title,c.art,width:c.title-c.art+44)
                header("歌手",.artist,c.artist)
                if c.albumShown {header("专辑",.album,c.album)}
                Text("来源").offset(x:c.format+7)
                header("时长",.length,c.time)
            }
        }.font(.system(size:12,weight:.medium)).foregroundColor(Color(0x48636c)).frame(height:30)
    }
    func header(_ text:String,_ kind:SongOrder,_ x:CGFloat,width:CGFloat?=nil)->some View {
        Button{m.selectOrdering(kind)}label:{
            HStack(spacing:3){
                Text(text)
                if m.listening.order==kind {Glyph(m.listening.reverse ? "chevron.down":"chevron.up",9)}
            }.frame(width:width,height:26,alignment:.leading).contentShape(Rectangle())
        }.offset(x:x).help("按"+text+"排序")
    }
}

private extension NSColor {
    static func station(_ hex:Int,_ alpha:CGFloat=1)->NSColor {
        NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:alpha)
    }
}
// Only a small, fixed set of symbols appears in the list. Creating and
// configuring a system image for each row on every frame is costly on Intel.
// Cache one raster at Retina resolution per glyph, size and palette.
enum RowStyle {
    private struct Key:Hashable {let symbol:String;let size:CGFloat;let tint:NSColor}
    private static var symbols=[Key:NSImage]()
    // These rows are always one line. Reuse the shaped glyph runs for
    // timestamps, titles and artists on a return trip through the table.
    private final class TextLine {
        let line:CTLine
        let width:CGFloat
        init(_ raw:CTLine) {
            line=raw;width=CGFloat(CTLineGetTypographicBounds(raw,nil,nil,nil))
        }
    }
    private static let textCache:NSCache<NSString,TextLine> = {
        let c=NSCache<NSString,TextLine>();c.countLimit=768;return c
    }()
    private static func layout(_ text:String,_ font:NSFont)->TextLine {
        let key="\(font.fontName)@\(font.pointSize):\(text)" as NSString
        if let cached=textCache.object(forKey:key) {return cached}
        let attributes:[NSAttributedString.Key:Any]=[
            .font:font,NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String):true
        ]
        let run=TextLine(CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:attributes)))
        textCache.setObject(run,forKey:key)
        return run
    }
    static func drawText(_ value:String,_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,_ font:NSFont,_ color:NSColor,center:Bool) {
        guard width>1,let context=NSGraphicsContext.current?.cgContext else {return}
        let model=layout(value,font)
        var line=model.line
        if model.width>width {
            guard let clipped=CTLineCreateTruncatedLine(line,Double(width),.end,layout("…",font).line) else {return}
            line=clipped
        }
        let old=context.textMatrix
        context.saveGState()
        context.textMatrix=CGAffineTransform(scaleX:1,y:-1)
        context.setFillColor(color.cgColor)
        context.textPosition=CGPoint(x:round(x+(center ? max(0,width-model.width)/2:0)),y:round(y+(font.ascender+font.descender)/2))
        CTLineDraw(line,context)
        context.restoreGState()
        context.textMatrix=old
    }
    static func icon(_ name:String,_ size:CGFloat,_ tint:NSColor)->NSImage? {
        let key=Key(symbol:name,size:size,tint:tint)
        if let cached=symbols[key] {return cached}
        if let mark=PlayerMark(rawValue:name),let image=mark.bitmap(size,tint) {
            symbols[key]=image
            return image
        }
        let inks=name=="checkmark.circle.fill" ? [NSColor.station(0xffffff),tint]:[tint]
        let cfg=NSImage.SymbolConfiguration(pointSize:size,weight:.medium).applying(.init(paletteColors:inks))
        guard let image=NSImage(systemSymbolName:name,accessibilityDescription:nil)?.withSymbolConfiguration(cfg) else {return nil}
        let logical=NSSize(width:ceil(image.size.width),height:ceil(image.size.height))
        guard let ctx=CGContext(data:nil,width:Int(logical.width*2),height:Int(logical.height*2),
                                bitsPerComponent:8,bytesPerRow:0,space:pixelSpace,
                                bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return image}
        ctx.scaleBy(x:2,y:2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:false)
        image.draw(in:NSRect(origin:.zero,size:logical),from:.zero,operation:.sourceOver,fraction:1)
        NSGraphicsContext.restoreGraphicsState()
        guard let pixels=ctx.makeImage() else {return image}
        let result=NSImage(cgImage:pixels,size:logical)
        symbols[key]=result
        return result
    }
}
final class TrackCell:NSTableCellView {
    var item:SongLine?
    var number=0
    var current=false,playing=false,opening=false,liked=false,marked=false,selecting=false,highlight=false,pointed=false
    private(set) var artwork:NSImage?
    private var loading:Task<Void,Never>?
    private var coverKey:String?
    private(set) var artworkVersion=0
    func displayCover(_ notes:SongNotes) {
        let key=notes.artKey
        artworkVersion=notes.artworkVersion
        if coverKey==key {return}
        coverKey=key
        loading?.cancel()
        artwork=notes.cachedRowArt
        guard artwork==nil else {return}
        // A bundled track can have an attached cover without a cloud ID or local audio URL.
        loading=Task { @MainActor [weak self] in
            // A fast fling reassigns this view before the next thumbnail
            // is visible. Cancel the old job before doing any disk access.
            do {try await Task.sleep(nanoseconds:55_000_000)} catch {return}
            guard !Task.isCancelled,let result=await notes.cover(side:32),
                  !Task.isCancelled,let view=self,view.coverKey==key else {return}
            view.artwork=result
            view.setNeedsDisplay(NSRect(x:70,y:0,width:36,height:view.bounds.height))
        }
    }
    deinit {loading?.cancel()}
    private func drawCover(_ line:SongLine,_ c:SongColumns,y:CGFloat) {
        let size:CGFloat=(bounds.height<41 || c.w<680) ? 27:31
        let frame=NSRect(x:c.art,y:floor(y-size/2),width:size,height:size)
        let border=NSBezierPath(roundedRect:frame,xRadius:5,yRadius:5)
        let cover=artwork ?? RecordArt.covers[RecordArt.number(line.id)]
        let source=cover.size
        let side=min(source.width,source.height)
        guard side>0 else {return}
        let part=NSRect(x:(source.width-side)/2,y:(source.height-side)/2,width:side,height:side)
        NSGraphicsContext.saveGraphicsState()
        border.addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        cover.draw(in:frame,from:part,operation:.sourceOver,fraction:line.status == .listed ? 0.82:1,respectFlipped:true,hints:nil)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.station(0x214551,0.24).setStroke()
        border.lineWidth=0.6;border.stroke()
    }
    override var isFlipped:Bool {true}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    override func draw(_ rect:NSRect) {
        guard let line=item else {return}
        let c=SongColumns(w:bounds.width),y=bounds.midY
        let gold=NSColor.station(0x006c66), pink=NSColor.station(0xb73f50)
        let primary=NSColor.station(0x162f39),secondary=NSColor.station(0x314f59)
        let muted=NSColor.station(0x526971)
        let hot=current && line.canPlay
        if highlight || pointed || hot {
            let plate=NSBezierPath(roundedRect:bounds.insetBy(dx:5,dy:1.5),xRadius:10,yRadius:10)
            if hot && !highlight {
                NSColor.station(0x006c66,pointed ? 0.17:0.10).setFill();plate.fill()
                NSColor.station(0x127c77,0.16).setStroke()
                plate.lineWidth=0.7;plate.stroke()
            } else {
                let bg=highlight ? NSColor.station(0x79bcb2,0.22):NSColor.station(0x6ab3a8,0.11)
                bg.setFill();plate.fill()
            }
        } else if number%2==0 {
            NSColor.station(0xffffff,0.49).setFill();bounds.fill()
        }
        if hot {
            gold.setFill()
            NSBezierPath(roundedRect:NSRect(x:5,y:y-9,width:3,height:18),xRadius:1.5,yRadius:1.5).fill()
        }
        if rect.minX>=68 && rect.maxX<=c.title {
            drawCover(line,c,y:y);return
        }
        func text(_ value:String,_ x:CGFloat,_ width:CGFloat,_ type:NSFont,_ color:NSColor,mid:Bool=false) {
            RowStyle.drawText(value,x,y,width,type,color,center:mid)
        }
        func symbol(_ name:String,_ x:CGFloat,_ size:CGFloat,_ tint:NSColor) {
            guard let image=RowStyle.icon(name,size,tint) else {return}
            let dst=NSRect(x:round(x-image.size.width/2),y:round(y-image.size.height/2),width:image.size.width,height:image.size.height)
            image.draw(in:dst,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        }
        if selecting {symbol(marked ? "checkmark.circle.fill":"circle",23,15,marked ? gold:muted)}
        else if pointed && line.status == .protected {symbol("arrow.up.right.square",23,13,pink)}
        else if hot && opening {symbol(pointed ? "stop.fill":"hourglass",23,13,gold)}
        else if pointed && line.canPlay {symbol(hot && playing ? "pause.fill":"play.fill",23,13,gold)}
        else if hot {symbol(playing ? "as.record":"pause.fill",23,13,gold)}
        else {text(String(format:"%02d",number),4,37,.monospacedDigitSystemFont(ofSize:11,weight:.medium),muted,mid:true)}
        if line.status != .trash {symbol(liked ? "as.liked":"as.heart",53,13,liked ? pink:muted)}
        drawCover(line,c,y:y)
        text(line.title,c.title,c.artist-c.title-14,.systemFont(ofSize:13.5,weight:hot ? .semibold:.medium),hot ? gold:primary)
        text(line.artist.isEmpty ? "—":line.artist,c.artist,(c.albumShown ? c.album:c.format)-c.artist-11,.systemFont(ofSize:12.5),pointed && !selecting && line.status != .trash ? gold:secondary)
        if c.albumShown {
            text(line.album.isEmpty ? "—":line.album,c.album,c.format-c.album-8,.systemFont(ofSize:12.5),muted)
        }
        let color: NSColor
        switch line.status {
        case .protected:color=pink
        case .local:color=line.format=="FLAC" ? .station(0x006861):.station(0x2b5c79)
        case .system:color = .station(0x455d67)
        case .missing:color = .station(0x983d26)
        case .trash:color=gold
        case .listed:color = .station(0x4b6570)
        }
        let label = line.status == .protected ? "云音乐 ↗":line.detail
        let width:CGFloat = label.count>3 ? 49:40
        let left=c.format+22-width/2
        let tag=NSBezierPath(roundedRect:NSRect(x:left,y:y-9,width:width,height:18),xRadius:7,yRadius:7)
        NSColor.station(0xffffff,0.60).setFill();tag.fill()
        color.withAlphaComponent(line.status == .protected && pointed ? 0.17:0.065).setFill()
        tag.fill()
        color.withAlphaComponent(0.20).setStroke();tag.lineWidth=0.65;tag.stroke()
        text(label,left,width,.systemFont(ofSize:10,weight:.medium),color,mid:true)
        text(line.seconds>0 ? DayKey.timer(Int(line.seconds)):"--:--",c.time-5,45,.monospacedDigitSystemFont(ofSize:12,weight:.regular),hot ? gold:secondary,mid:true)
        symbol("ellipsis",c.menu+9,14,pointed ? primary:muted)
    }
}
final class ListBackground:NSTableRowView {
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func drawSelection(in dirtyRect:NSRect) {}
    override func drawBackground(in dirtyRect:NSRect) {}
    override var isEmphasized:Bool {get{false} set{}}
}
final class SongsView:NSTableView {
    weak var events:SongTable.Adapter?
    var hovered:Int = -1 {didSet {if oldValue != hovered {events?.refresh(oldValue);events?.refresh(hovered)}}}
    var tracker:NSTrackingArea?
    private var pressed:Int?
    private var start=NSPoint.zero
    private var drag:SongDrag?
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let old=tracker {removeTrackingArea(old)}
        let area=NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.inVisibleRect,.mouseMoved,.mouseEnteredAndExited],owner:self,userInfo:nil)
        addTrackingArea(area);tracker=area
    }
    override func mouseMoved(with e:NSEvent) {
        let p=convert(e.locationInWindow,from:nil)
        hovered=row(at:p)
        if let model=events,model.lines.indices.contains(hovered) {
            let s=model.lines[hovered]
            let c=SongColumns(w:bounds.width)
            if s.status == .trash {toolTip="双击恢复歌曲与歌单位置"}
            else if s.status == .protected && (p.x<40 || (p.x>c.format-2 && p.x<c.time-4)) {toolTip="用网易云音乐打开本地 NCM 文件"}
            else if p.x<40 {toolTip=s.canPlay ? (s.id==model.current ? model.m.playAction:"播放"):"查看详情"}
            else if p.x<68 {toolTip="喜欢或取消喜欢"}
            else if p.x>c.menu-8 {toolTip="歌曲操作"}
            else if c.onArtist(p.x),!model.m.listening.selecting,!ArtistName.members(s.artist).isEmpty {toolTip="查看歌手主页 · "+s.artist}
            else {
                let action=s.canPlay ? "双击播放":(s.status == .protected ? "双击用网易云打开":"双击查看")
                let hint=model.m.canArrangeSongs ? "拖动换序或加入左侧歌单":"可拖入左侧歌单"
                toolTip=[s.title,s.artist,s.album,action,hint].filter{!$0.isEmpty}.joined(separator:" · ")
            }
        }
    }
    override func mouseExited(with e:NSEvent) {hovered = -1;toolTip=nil}
    override func mouseDown(with event:NSEvent) {
        cancelDrag()
        window?.makeFirstResponder(self)
        start=event.locationInWindow
        let i=row(at:convert(start,from:nil))
        pressed=i>=0 ? i:nil
    }
    override func mouseDragged(with event:NSEvent) {
        guard let row=pressed else {return}
        let p=event.locationInWindow
        if drag==nil {
            guard hypot(p.x-start.x,p.y-start.y)>6 else {return}
            guard let session=SongDrag(self,row:row,start:start) else {pressed=nil;return}
            drag=session;hovered = -1;toolTip=nil
        }
        drag?.follow(p)
    }
    @discardableResult func cancelDrag()->Bool {
        let active=drag != nil
        drag?.stop();drag=nil;pressed=nil
        return active
    }
    override func viewWillMove(toWindow newWindow:NSWindow?) {
        if newWindow==nil {cancelDrag()}
        super.viewWillMove(toWindow:newWindow)
    }
    override func mouseUp(with event:NSEvent) {
        defer{pressed=nil}
        if let session=drag {
            drag=nil
            session.follow(event.locationInWindow);session.commit()
            return
        }
        let p=convert(event.locationInWindow,from:nil),i=row(at:p)
        guard let start=pressed,start==i else {return}
        events?.act(i,x:p.x,flags:event.modifierFlags,count:event.clickCount)
    }
    override func rightMouseDown(with event:NSEvent) {
        let i=row(at:convert(event.locationInWindow,from:nil))
        events?.options(i)
    }
    override func keyDown(with event:NSEvent) {
        if events?.key(event)==true {return}
        super.keyDown(with:event)
    }
    override func selectAll(_ sender:Any?) {events?.selectAll()}
}

// The underlying table disappears while the full sleeve is visible. Store
// a stable song ID plus the clipped fraction, never an absolute pixel offset.
struct SongReturn {
    let page:String
    let query:String
    let revision:Int
    let first:String
    let fraction:CGFloat
    let selection:String?
}

struct SongTable:NSViewRepresentable {
    @ObservedObject var m:Home
    var lines:[SongLine]
    let compact:Bool
    func makeCoordinator()->Adapter { Adapter(m) }
    func makeNSView(context:Context)->NSScrollView {
        let scroll=NSScrollView()
        scroll.hasVerticalScroller=true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers=true
        scroll.drawsBackground=false
        scroll.borderType = .noBorder
        scroll.horizontalScrollElasticity = .none
        let table=SongsView(frame:scroll.contentView.bounds)
        table.style = .plain
        table.headerView=nil
        table.focusRingType = .none
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors=false
        table.selectionHighlightStyle = .none
        table.allowsMultipleSelection=false
        table.allowsEmptySelection=true
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.usesAutomaticRowHeights=false
        table.autoresizingMask=[.width]
        let col=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("Song"))
        col.resizingMask=[.autoresizingMask];col.minWidth=100
        col.width=max(100,scroll.contentView.bounds.width)
        table.addTableColumn(col)
        table.delegate=context.coordinator
        table.dataSource=context.coordinator
        table.events=context.coordinator
        context.coordinator.table=table
        m.activeSongs=context.coordinator
        table.setAccessibilityLabel("歌曲列表，双击或按回车播放")
        scroll.documentView=table
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        context.coordinator.update(lines,compact:compact)
    }
    final class Adapter:NSObject,NSTableViewDataSource,NSTableViewDelegate {
        let m:Home
        weak var table:SongsView?
        var lines=[SongLine]()
        var likes=Set<String>(),marked=Set<String>()
        var selected:String?
        var current="",running=false,opening=false,selecting=false
        var lastPage="",query=""
        var scrollIndex:Int?
        var artworkVersions=[String:Int]()
        var anchor:Int?
        init(_ m:Home){self.m=m}
        func numberOfRows(in tableView:NSTableView)->Int {lines.count}
        func tableView(_ tv:NSTableView,rowViewForRow row:Int)->NSTableRowView? {ListBackground()}
        func tableView(_ tv:NSTableView,viewFor column:NSTableColumn?,row:Int)->NSView? {
            guard lines.indices.contains(row) else {return nil}
            let id=NSUserInterfaceItemIdentifier("AudioCell")
            let v=(tv.makeView(withIdentifier:id,owner:self) as? TrackCell) ?? TrackCell()
            v.identifier=id
            configure(v,row)
            return v
        }
        func configure(_ v:TrackCell,_ row:Int) {
            guard lines.indices.contains(row) else {return}
            let song=lines[row]
            if v.item?.id != song.id || v.item?.cloudID != song.cloudID || v.artworkVersion != (m.artworkVersions[song.id] ?? 0) {
                v.displayCover(m.notesFor(song.id))
            }
            v.item=song;v.number=row+1
            v.current=current==song.id;v.playing=running;v.opening=opening
            v.selecting=selecting;v.marked=marked.contains(song.id);v.liked=likes.contains(song.id)
            v.highlight=selecting ? v.marked:(selected==song.id)
            v.pointed=table?.hovered==row
            v.setAccessibilityElement(true)
            v.setAccessibilityRole(.staticText)
            v.setAccessibilityLabel("\(row+1) · \(song.title) · \(song.artist) · \(song.detail)")
            v.needsDisplay=true
        }
        func refresh(_ row:Int) {
            guard let t=table,row>=0,row<t.numberOfRows,let v=t.view(atColumn:0,row:row,makeIfNecessary:false) as? TrackCell else {return}
            configure(v,row)
        }
        func redraw() {
            guard let t=table else {return}
            let shown=t.rows(in:t.visibleRect)
            if shown.location==NSNotFound || shown.length==0 {return}
            for i in shown.location..<NSMaxRange(shown) {refresh(i)}
        }
        func remember() {
            guard let t=table,let revision=scrollIndex,!lines.isEmpty,
                  lastPage==m.listening.page.key,query==m.listening.query,revision==m.listening.scroll else {return}
            let y=max(0,t.visibleRect.minY)
            let index=min(lines.count-1,Int(y/max(1,t.rowHeight)))
            let clip=max(0,min(0.999,(y-t.rect(ofRow:index).minY)/max(1,t.rowHeight)))
            m.songReturn=SongReturn(page:lastPage,query:query,revision:revision,first:lines[index].id,
                                    fraction:clip,selection:selected)
        }
        private func restoreReturn(_ point:SongReturn,in t:SongsView)->Bool {
            guard point.page==lastPage,point.query==query,point.revision==scrollIndex,
                  let row=lines.firstIndex(where:{$0.id==point.first}) else {return false}
            if let id=point.selection,let index=lines.firstIndex(where:{$0.id==id}) {
                selected=id;anchor=index
            }
            let y=t.rect(ofRow:row).minY+point.fraction*t.rowHeight
            t.scroll(NSPoint(x:0,y:y))
            return true
        }
        func update(_ new:[SongLine],compact:Bool) {
            guard let t=table else {return}
            let ui=m.listening,height:CGFloat=compact ? 38:43
            let reset=lastPage != ui.page.key || query != ui.query
            let dirty=lines != new || t.rowHeight != height
            let hearts=m.library.liked
            let change=dirty || reset || artworkVersions != m.artworkVersions || current != m.currentTrack.id || running != m.playing || opening != m.opening || likes != hearts || marked != ui.marked || selecting != ui.selecting
            artworkVersions=m.artworkVersions
            lastPage=ui.page.key;query=ui.query
            if reset {selected=nil;anchor=nil;t.hovered = -1}
            lines=new;current=m.currentTrack.id;running=m.playing;opening=m.opening
            likes=hearts;marked=ui.marked;selecting=ui.selecting
            if dirty {
                t.rowHeight=height
                t.reloadData()
                t.sizeLastColumnToFit()
            }
            if reset || scrollIndex != ui.scroll {
                let point=scrollIndex==nil ? m.songReturn:nil
                scrollIndex=ui.scroll
                if let point=point {
                    m.songReturn=nil
                    if restoreReturn(point,in:t) {redraw();return}
                }
                let which=ui.location.flatMap {id in lines.firstIndex(where:{$0.id==id})} ?? 0
                if ui.location != nil {selected=ui.location}
                if lines.indices.contains(which) {
                    t.scrollRowToVisible(which)
                    if which==0 {t.scroll(.zero)}
                }
            }
            if change {redraw()}
        }
        func options(_ row:Int) {
            guard lines.indices.contains(row) else {return}
            let song=lines[row]
            selected=song.id;redraw()
            if song.status == .trash {m.restoreSong(song.id)}
            else {m.setDialog(.details(song.id))}
        }
        func choose(_ row:Int) {
            guard lines.indices.contains(row) else {return}
            selected=lines[row].id;anchor=row;table?.scrollRowToVisible(row);redraw()
        }
        func selectAll() {
            var ui=m.listening
            ui.selecting=true;ui.marked=Set(lines.map(\.id))
            m.listening=ui
        }
        func act(_ row:Int,x:CGFloat,flags:NSEvent.ModifierFlags,count:Int) {
            guard let t=table,lines.indices.contains(row),m.listening.dialog==nil else {return}
            let c=SongColumns(w:t.bounds.width)
            let song=lines[row]
            if selecting || flags.contains(.command) || flags.contains(.shift) {
                var ui=m.listening
                ui.selecting=true
                if flags.contains(.shift),let from=anchor,lines.indices.contains(from) {
                    ui.marked.formUnion(lines[min(from,row)...max(from,row)].map(\.id))
                } else {if ui.marked.remove(song.id)==nil {ui.marked.insert(song.id)};anchor=row}
                m.listening=ui;return
            }
            if song.status == .trash {
                if x>=c.format-3 || count>=2 {m.restoreSong(song.id)} else {choose(row)}
                return
            }
            if c.onArtist(x),count==1,!ArtistName.members(song.artist).isEmpty {
                m.openArtist(song.artist);return
            }
            if x<39 && count==1 {m.playLine(song);return}
            if x>=39 && x<68 {if count==1 {m.toggleLike(song.id)};return}
            if x>=c.menu-4 {options(row);return}
            if !song.canPlay && x>=c.format-2 && x<c.time-4 {
                if song.status == .protected {if count==1 {m.openNetEase(song.id)}} else {options(row)}
                return
            }
            if count>=2 && x>=68 {m.playLine(song)}
            choose(row)
        }
        func key(_ event:NSEvent)->Bool {
            guard m.listening.dialog==nil else {return false}
            let row=selected.flatMap{id in lines.firstIndex(where:{$0.id==id})}
            if event.modifierFlags.contains(.option),event.keyCode==125 || event.keyCode==126,let i=row,m.permitsReorder {
                m.moveSong(lines[i].id,step:event.keyCode==125 ? 1:-1);return true
            }
            switch event.keyCode {
            case 125:choose(min(lines.count-1,(row ?? -1)+1));return true
            case 126:choose(max(0,(row ?? 1)-1));return true
            case 36,76:if let i=row {m.playLine(lines[i])};return true
            case 51,117:
                let ids=selecting ? m.chosenSongs:selected.map{[$0]} ?? []
                if !ids.isEmpty {m.requestRemove(ids)}
                return true
            case 0:if event.modifierFlags.contains(.command) {selectAll();return true}
            default:break
            }
            return false
        }
    }
}
