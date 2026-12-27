import SwiftUI
import AppKit

// On Ventura the NSScrollView inside SwiftUI has its own first-click policy.
// With a background room, a regular list button can require a second click.
// Only receive a click through AppKit when the window was inactive on down.
// Active-window actions, keyboard access and VoiceOver use the native Button.
private struct FirstListClick:NSViewRepresentable {
    let action:()->Void
    final class Region:NSView {
        var action:(()->Void)?
        var trackingPress = false
        override func hitTest(_ point:NSPoint) -> NSView? {
            guard let win = window,!win.isKeyWindow else {return nil}
            return super.hitTest(point)
        }
        override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
        override func mouseDown(with event:NSEvent){trackingPress = true}
        override func mouseUp(with event:NSEvent){
            defer {trackingPress = false}
            if trackingPress && visibleRect.contains(convert(event.locationInWindow,from:nil)) {action?()}
        }
    }
    func makeNSView(context:Context)->Region {
        let result = Region()
        result.setAccessibilityElement(false)
        return result
    }
    func updateNSView(_ view:Region,context:Context) {view.action = action}
}
struct ListAction<Label:View>:View {
    private let action:()->Void
    private let label:Label
    init(action:@escaping ()->Void,@ViewBuilder label:()->Label){
        self.action = action;self.label = label()
    }
    var body:some View {
        Button(action:action) {label}.overlay(FirstListClick(action:action))
    }
}
struct ListTool:View {
    let symbol:String,label:String
    let size:CGFloat
    let action:()->Void
    init(_ symbol:String,_ label:String,_ size:CGFloat = 16,_ action:@escaping ()->Void){
        self.symbol = symbol;self.label = label;self.size = size;self.action = action
    }
    var body:some View {
        ListAction(action:action){Glyph(symbol,size).frame(width:size+17,height:size+17)}
            .help(label).accessibilityLabel(label)
    }
}
