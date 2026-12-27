import AppKit
import SwiftUI

struct MusicProbe:NSViewRepresentable {
    final class Marker:NSView {
        var name=""
        override func hitTest(_ point:NSPoint)->NSView? {nil}
    }
    let name:String
    func makeNSView(context:Context)->Marker {Marker(frame:.zero)}
    func updateNSView(_ view:Marker,context:Context) {view.name=name}
}

extension RoomTests {
    // Resolve markers in the tested window only. Markers do not receive
    // events or perform actions, so an obscured button still fails the test.
    static func musicView<T:NSView>(_ root:NSView,matching:(T)->Bool)->T? {
        if root.isHiddenOrHasHiddenAncestor {return nil}
        if let match=root as? T,matching(match),!match.visibleRect.isEmpty {return match}
        for child in root.subviews {
            if let match=musicView(child,matching:matching) {return match}
        }
        return nil
    }
    static func musicBox(_ w:NSWindow,_ name:String)->NSRect? {
        let root=w.contentView!
        root.layoutSubtreeIfNeeded()
        guard let target:MusicProbe.Marker=musicView(root,matching:{$0.name==name}) else {
            check(false,"missing music control: "+name);return nil
        }
        return target.convert(target.bounds,to:nil)
    }
    static func checkMusicPage(_ w:NSWindow,back:String) {
        guard let frame=musicBox(w,"music.page"),let button=musicBox(w,back) else {return}
        let host=w.contentView!,viewport=host.convert(host.bounds,to:nil)
        check(abs(frame.minX-viewport.minX)<1 && abs(frame.maxX-viewport.maxX)<1 &&
              abs(frame.minY-viewport.minY)<1 && abs(frame.maxY-viewport.maxY)<1,
              "music fills entire window at "+NSStringFromSize(viewport.size))
        check(viewport.contains(button) && viewport.maxY-button.maxY>=24,"navigation clears title bar")
    }
    static func clickMusic(_ w:NSWindow,_ name:String) async {
        guard let box=musicBox(w,name) else {return}
        await click(w,box.midX,w.contentView!.bounds.height-box.midY)
    }
    enum RowAction {case title,play,heart,menu,restore,sort}
    static func clickSong(_ w:NSWindow,_ index:Int,_ action:RowAction = .title,twice:Bool=false) async {
        guard let table=findTable(w.contentView!),index>=0,index<table.numberOfRows else {
            check(false,"missing song row \(index)");return
        }
        let c=SongColumns(w:table.bounds.width)
        var point=NSPoint(x:c.title+30,y:table.rect(ofRow:index).midY)
        switch action {
        case .title:break
        case .heart:point.x=c.heart+6
        case .play:point.x=c.number+6
        case .menu:point.x=c.menu+9
        case .restore:point.x=c.format+22
        case .sort:point.x=c.art+12;point.y=table.visibleRect.minY-15
        }
        let at=table.convert(point,to:nil),y=w.contentView!.bounds.height-at.y
        if twice {await doubleClick(w,at.x,y)}
        else {await click(w,at.x,y)}
    }
    static func musicSlider(_ w:NSWindow,volume:Bool=false)->NSRect? {
        guard let slider:RoomSlider=musicView(w.contentView!,matching:{volume ? $0.volume:$0.preview != nil}) else {
            check(false,"missing music slider");return nil
        }
        let thumb=(slider.cell as? NSSliderCell)?.knobRect(flipped:slider.isFlipped)
        let bar=slider.bounds.insetBy(dx:max(5,(thumb?.width ?? 12)/2),dy:0)
        return slider.convert(bar,to:nil)
    }
}
