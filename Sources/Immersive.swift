import SwiftUI
import AppKit

extension Home {
    var onRecordPage:Bool {
        panel == .music && lounge == nil && listening.showingPlayer && !listening.studio &&
        !listening.choosingScene && library.rows[currentTrack.id]?.canPlay==true
    }
    var immersiveMusic:Bool {immersiveRequested && onRecordPage}
}

struct PlayerFullButton:View {
    @ObservedObject var m:Home
    var body:some View {
        let full=m.immersiveMusic
        return ListTool(full ? "as.collapse":"as.expand",
                    full ? "退出沉浸全屏  Esc":"沉浸全屏",16){m.toggleLandscape?()}
            .foregroundColor(.waterText).musicTarget(full ? "player.exitFull":"player.enterFull")
    }
}

// The photo is still the player's own backing view. No second window, shared
// system presentation options, global events or independent audio session.
final class ListeningScreen {
    private weak var window:NSWindow?
    private weak var model:Home?
    private var monitor:Any?
    private var hideWork:DispatchWorkItem?
    private var lastMotion=0.0
    private var previousMouseEvents=false
    private var alreadyFull=false
    // Native window zoom must never implicitly opt into hiding the player.
    private var requestedByPlayer=false
    private var initialPoint=NSPoint.zero
    private var initialTime=0.0
    private var cursorHidden=false
    private static let idle=2.4

    func connect(_ window:NSWindow,_ model:Home) {
        self.window=window;self.model=model
        model.toggleLandscape={ [weak self] in self?.toggle() }
        model.endLandscape={ [weak self] in self?.leave() }
    }

    func toggle() {
        guard let w=window,let m=model,w.attachedSheet==nil else {return}
        guard !requestedByPlayer,m.onRecordPage else {return}
        if m.immersiveRequested {
            if alreadyFull || !w.styleMask.contains(.fullScreen) {leave()}
            else {w.toggleFullScreen(nil)}
        } else if w.styleMask.contains(.fullScreen) {
            enter(alreadyFull:true)
        } else {
            requestedByPlayer=true
            w.toggleFullScreen(nil)
        }
    }

    func didEnterFullScreen() {
        guard requestedByPlayer else {return}
        requestedByPlayer=false
        enter()
    }

    func enter(alreadyFull:Bool=false) {
        guard let w=window,let m=model,m.onRecordPage,monitor==nil else {return}
        if w.firstResponder is NSSlider {w.makeFirstResponder(nil)}
        self.alreadyFull=alreadyFull
        previousMouseEvents=w.acceptsMouseMovedEvents
        w.acceptsMouseMovedEvents=true
        initialPoint=w.mouseLocationOutsideOfEventStream
        initialTime=ProcessInfo.processInfo.systemUptime
        let voice=NSWorkspace.shared.isVoiceOverEnabled
        m.changeMusicView(0.24) {
            m.fullControls=voice
            m.immersiveRequested=true
        }
        if !voice {hideCursor()}
        monitor=NSEvent.addLocalMonitorForEvents(matching:[.mouseMoved,.leftMouseDown,.leftMouseUp,
                                                             .leftMouseDragged,.keyDown]) { [weak self] event in
            guard let self=self,let w=self.window,event.window === w,
                  self.model?.immersiveMusic==true,w.attachedSheet==nil else {return event}
            if event.type == .keyDown && event.keyCode != 48 {return event}
            if event.type == .mouseMoved && ProcessInfo.processInfo.systemUptime-self.initialTime<0.35 {
                let p=event.locationInWindow
                if abs(p.x-self.initialPoint.x)+abs(p.y-self.initialPoint.y)<2 {return event}
            }
            self.reveal()
            return event
        }
    }

    func leave() {
        requestedByPlayer=false
        hideWork?.cancel();hideWork=nil
        showCursor()
        if let monitor=monitor {
            NSEvent.removeMonitor(monitor);self.monitor=nil
            window?.acceptsMouseMovedEvents=previousMouseEvents
        }
        alreadyFull=false
        if let m=model,m.immersiveRequested || m.fullControls {
            m.changeMusicView(0.22) {
                m.immersiveRequested=false
                m.fullControls=false
            }
        }
    }

    func reveal() {
        guard let m=model,m.immersiveMusic else {return}
        lastMotion=ProcessInfo.processInfo.systemUptime
        showCursor()
        if !m.fullControls {m.changeMusicView(0.16){m.fullControls=true}}
        if hideWork==nil && !NSWorkspace.shared.isVoiceOverEnabled {schedule(Self.idle)}
    }

    private func schedule(_ seconds:Double) {
        // A single pending work item survives a long mouse movement.
        let work=DispatchWorkItem{ [weak self] in self?.hideIfIdle() }
        hideWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds,execute:work)
    }

    private func hideIfIdle() {
        hideWork=nil
        guard let m=model,m.immersiveRequested,m.fullControls else {return}
        guard m.immersiveMusic else {m.fullControls=false;return}
        if NSWorkspace.shared.isVoiceOverEnabled {return}
        let remaining=Self.idle-(ProcessInfo.processInfo.systemUptime-lastMotion)
        if remaining>0.02 {schedule(remaining);return}
        if NSEvent.pressedMouseButtons != 0 || window?.attachedSheet != nil ||
            m.listening.dialog != nil {schedule(0.6);return}
        if let w=window,w.firstResponder is NSSlider {w.makeFirstResponder(nil)}
        m.changeMusicView(0.30){m.fullControls=false}
        hideCursor()
    }

    private func hideCursor() {
        guard let w=window,w.isKeyWindow,NSApp.isActive,w.attachedSheet==nil,
              let host=w.contentView,host.bounds.contains(host.convert(w.mouseLocationOutsideOfEventStream,from:nil))
        else {return}
        NSCursor.setHiddenUntilMouseMoves(true);cursorHidden=true
    }
    func showCursor() {
        if cursorHidden {NSCursor.setHiddenUntilMouseMoves(false);cursorHidden=false}
    }
}
