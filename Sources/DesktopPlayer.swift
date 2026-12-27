import AppKit
import SwiftUI
import QuartzCore

// These two surfaces share the room's transport. Neither takes keyboard
// focus, requests accessibility permissions nor monitors other apps.
private final class PlayerPanel:NSPanel {
    override var canBecomeKey:Bool {false}
    override var canBecomeMain:Bool {false}

    init(title:String) {
        super.init(contentRect:NSRect(x:0,y:0,width:160,height:36),
                   styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        self.title=title
        isReleasedWhenClosed=false
        isRestorable=false
        isExcludedFromWindowsMenu=true
        isFloatingPanel=true
        becomesKeyOnlyIfNeeded=true
        hidesOnDeactivate=false
        hasShadow=false
        backgroundColor = .clear
        isOpaque=false
        level = .floating
        collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        if runQA {
            alphaValue=0
            ignoresMouseEvents=true
        }
    }

    // Receive trackpad events before the inactive button regions. Captions
    // have no gesture handler and retain their usual pass-through behaviour.
    var scroll:((NSEvent)->Void)?
    override func sendEvent(_ event:NSEvent) {
        if event.type == .scrollWheel,let scroll=scroll,event.hasPreciseScrollingDeltas,
           event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty {
            scroll(event)
            return
        }
        super.sendEvent(event)
    }

    func present(_ rect:NSRect) {
        if frame != rect {setFrame(rect,display:true)}
        if !runQA && !isVisible {orderFrontRegardless()}
    }

    func retire() {
        orderOut(nil)
        contentView=nil
    }
}

final class DesktopPlayer:NSObject {
    private weak var model:Home?
    private var island:PlayerPanel?
    private var details:PlayerPanel?
    private var pendingDetails:DispatchWorkItem?
    private var retiringDetails:DispatchWorkItem?
    private var insideDetails=false
    private var swipe=IslandSwipe()
    private var endVolume:DispatchWorkItem?
    private var edgeTask:Task<Void,Never>?
    private var picker:IslandSearchPanel?
    private var searchMotion:(from:CGFloat,began:TimeInterval)?
    private var shortcut:IslandSearchShortcut?
    private var captions:PlayerPanel?
    // An explicit request on a still-visible island can reveal captions
    // even after Cmd-H. Clear this exception on the next return to the app.
    private var revealFromIsland=false
    private let layout=IslandLayout()
    private var pendingIsland:DispatchWorkItem?
    private var collapse:DispatchWorkItem?
    private var motion:Timer?
    private var resize: IslandResize?
    private var slide: IslandSlide?
    private var expanded=false
    private var hovering=false
    private var previewUntil:TimeInterval=0
    private var sleeping=false

    override init() {
        super.init()
        let workspace=NSWorkspace.shared.notificationCenter
        workspace.addObserver(self,selector:#selector(sleepDisplays),name:NSWorkspace.screensDidSleepNotification,object:nil)
        workspace.addObserver(self,selector:#selector(wakeDisplays),name:NSWorkspace.screensDidWakeNotification,object:nil)
        let center=NotificationCenter.default
        // Changing focus between our own windows and sheets is not an app switch.
        for name in [NSApplication.didBecomeActiveNotification,NSApplication.didResignActiveNotification,
                     NSApplication.didHideNotification,NSApplication.didUnhideNotification] {
            center.addObserver(self,selector:#selector(resync),name:name,object:nil)
        }
        workspace.addObserver(self,selector:#selector(resync),
                              name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
    }

    @objc private func sleepDisplays() {sleeping=true;resync()}
    @objc private func wakeDisplays() {sleeping=false;resync()}
    @objc private func resync() {if let m=model {sync(m)}}

    private func appState(_ m:Home)->(active:Bool,hidden:Bool) {
        #if TEST_ROOM
        // The offscreen desktop fixture never activates the real application.
        // Entering cinema represents returning to it unless a test sets focus.
        if runQA {return testFocus ?? (m.immersiveRequested,false)}
        #endif
        return (NSApp.isActive,NSApp.isHidden)
    }

    func sync(_ m:Home) {
        sync(m,afterDelay:false)
    }

    private func sync(_ m:Home,afterDelay:Bool) {
        model=m
        let settings=m.data.extras
        guard !sleeping,let screen=m.scene?.window?.screen ?? NSScreen.main else {
            dismissIsland()
            dismissCaptions()
            return
        }
        let area=screen.visibleFrame
        let app=appState(m)
        if !settings.island || (app.active && !app.hidden) {
            dismissIsland()
        } else if island == nil && !afterDelay {
            scheduleIsland()
        } else {
            let track=m.currentTrack
            if island == nil {
                layout.pages = [IslandPage(id: 0, track: track)]
                let panel=PlayerPanel(title:"播放控制")
                panel.canHide=false
                shortcut=IslandSearchShortcut { [weak self] in self?.showSearch() }
                let view=IslandView(m:m,layout:layout,hasShortcut:shortcut != nil,
                                    search:{ [weak self] in self?.toggleSearch() },
                                    lyrics:{ [weak self] in self?.toggleIslandCaptions() })
                let host=IslandHost(rootView:view)
                host.sizingOptions=[]
                host.hover={ [weak self] inside in self?.hover(inside) }
                panel.scroll={ [weak self] event in self?.scroll(event) }
                panel.acceptsMouseMovedEvents=true
                panel.contentView=host
                island=panel
            }
            if reduceMotion && motion != nil { settle() }
            if layout.pages.last?.track.id != track.id {
                let change = IslandSlide(pages: layout.pages, track: track, backwards: m.selectingPreviousTrack)
                if reduceMotion || change.distance == 0 {
                    slide = nil
                    layout.pages = [change.destination]
                } else {
                    slide = change
                    layout.pages = change.pages
                    startClock(m)
                }
                flashEdge(m,track:track)
                preview()
            }
            positionIsland(in:area)
        }
        let suppressed=app.hidden || m.immersiveRequested
        if !suppressed || !settings.captions || island==nil {revealFromIsland=false}
        if settings.captions && (!suppressed || revealFromIsland) {
            if captions == nil {
                let panel=PlayerPanel(title:"桌面歌词")
                let host=CaptionHost(rootView:DesktopLyrics(m:m))
                host.sizingOptions=[]
                host.model=m
                panel.contentView=host
                captions=panel
            }
            captions?.canHide = !revealFromIsland
            captions?.ignoresMouseEvents=runQA || settings.passClicks
            let font=CGFloat(settings.captionSize)
            let width=min(area.width,max(540,min(area.width*0.84,34*font)))
            let height=min(area.height,ceil(font*2.85+24))
            let x=area.minX+(area.width-width)*CGFloat(settings.captionX)
            let y=area.minY+(area.height-height)*CGFloat(settings.captionHeight)
            if (captions?.contentView as? CaptionHost)?.dragging != true {
                captions?.present(NSRect(x:x.rounded(),y:y.rounded(),width:width.rounded(.down),height:height))
            }
        } else {dismissCaptions()}
        if layout.showingLyrics != (captions != nil) {layout.showingLyrics = captions != nil}
    }

    private func toggleIslandCaptions() {
        guard let m=model,island != nil,expanded else {return}
        let show=captions==nil
        revealFromIsland=show && (appState(m).hidden || m.immersiveRequested)
        if m.data.extras.captions==show {sync(m)}
        else {m.configure{$0.captions=show}}
    }

    // Coalesce resign/hide notifications and brief switches. Check the latest
    // preference, focus, screen and track again before creating a window.
    private func scheduleIsland() {
        guard pendingIsland == nil else {return}
        let work=DispatchWorkItem { [weak self] in
            guard let self=self,let m=self.model else {return}
            self.pendingIsland=nil
            self.sync(m,afterDelay:true)
        }
        pendingIsland=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:work)
    }

    private func positionIsland(in area:NSRect) {
        let restingSize = expanded ? IslandShape.openSize : IslandShape.closedSize
        let size = resize == nil ? restingSize : IslandShape.motionSize
        let width=min(size.width,area.width)
        let rect=NSRect(x:(area.midX-width*0.5).rounded(),y:area.maxY-size.height-6,
                        width:width,height:size.height)
        island?.present(rect)
        if let details=details {
            details.present(NSRect(x:rect.minX,y:rect.minY-62,width:rect.width,height:57))
        }
        picker?.position(in:area)
    }

    private func toggleSearch() {
        if picker == nil || picker?.closing == true {showSearch()} else {hideSearch()}
    }

    private func showSearch() {
        guard let m=model,let island=island,!sleeping,m.data.extras.island,
              let screen=m.scene?.window?.screen ?? island.screen ?? NSScreen.main else {return}
        let app=appState(m)
        guard !app.active || app.hidden else {return}
        collapse?.cancel()
        collapse=nil
        closeDetails(immediate:true)
        swipe=IslandSwipe()
        expand(true)
        let opening=picker == nil || picker?.closing == true
        if picker == nil {
            picker=IslandSearchPanel(model:m,dismiss:{ [weak self] in self?.hideSearch() })
        }
        picker?.position(in:screen.visibleFrame)
        if opening && reduceMotion {picker?.reveal(1)}
        picker?.focusSearch()
        if opening {animateSearch(m)}
    }

    private func hideSearch() {
        guard let panel=picker,!panel.closing,let m=model else {return}
        panel.beginClosing()
        animateSearch(m)
    }

    // Reuse the island clock and reverse from the last displayed frame.
    // Repeating the keyboard shortcut just refocuses the existing editor.
    private func animateSearch(_ m:Home) {
        guard let panel=picker else {return}
        let end:CGFloat=panel.closing ? 0:1
        if reduceMotion || panel.progress==end {finishSearch();return}
        searchMotion=(panel.progress,CACurrentMediaTime())
        startClock(m)
    }

    private func finishSearch() {
        searchMotion=nil
        guard let panel=picker else {return}
        if panel.closing {
            picker=nil
            panel.retire()
            if hovering {scheduleDetails()}
            scheduleCollapse()
        } else {panel.reveal(1)}
    }

    private var reduceMotion:Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func settle() {
        motion?.invalidate()
        motion=nil
        resize = nil
        if searchMotion != nil {finishSearch()}
        if let slide = slide {
            layout.pages = [slide.destination]
            self.slide = nil
        }
        layout.progress=expanded ? 1:0
        if let screen=model?.scene?.window?.screen ?? island?.screen ?? NSScreen.main {
            positionIsland(in:screen.visibleFrame)
        }
    }

    private func expand(_ target:Bool) {
        guard let m=model,let panel=island,target != expanded,
              let screen=m.scene?.window?.screen ?? panel.screen ?? NSScreen.main else {return}
        expanded = target
        if !target {closeDetails()}
        let start = layout.progress
        let end: CGFloat = target ? 1 : 0
        guard !reduceMotion, start != end else { settle(); return }

        resize = IslandResize(start: start, end: end, opening: target)
        positionIsland(in: screen.visibleFrame)
        startClock(m)
    }

    // One short-lived clock for search, cover travel and the capsule spring. A change
    // of song during expansion does not restart the spring or move the buttons.
    private func startClock(_ m: Home) {
        guard motion == nil else { return }
        let interval = 1.0 / (m.quietGraphics ? 30.0 : 60.0)
        let animation = Timer(timeInterval: interval, repeats: true) { [weak self] clock in
            guard let self = self, self.motion === clock else { clock.invalidate(); return }
            let now = CACurrentMediaTime()
            if let resize = self.resize {
                let t = CGFloat((now - resize.began) / resize.duration)
                if t < 1 {
                    let weight = IslandShape.easing(t, opening: resize.opening)
                    self.layout.progress = resize.start + (resize.end - resize.start) * weight
                } else {
                    self.resize = nil
                    self.layout.progress = resize.end
                    if let screen = self.model?.scene?.window?.screen ?? self.island?.screen ?? NSScreen.main {
                        self.positionIsland(in: screen.visibleFrame)
                    }
                }
            }
            if let slide = self.slide {
                let t = CGFloat((now - slide.began) / slide.duration)
                if t < 1 {
                    self.layout.pages = slide.frame(t)
                } else {
                    self.layout.pages = [slide.destination]
                    self.slide = nil
                }
            }
            if let move=self.searchMotion,let panel=self.picker {
                let elapsed=CGFloat(now-move.began)
                let p=move.from+(panel.closing ? -elapsed/0.22:elapsed/0.40)
                if p<=0 || p>=1 {self.finishSearch()} else {panel.reveal(p)}
            }
            if self.resize == nil && self.slide == nil && self.searchMotion == nil {
                clock.invalidate()
                self.motion = nil
            }
        }
        motion = animation
        RunLoop.main.add(animation, forMode: .common)
    }

    private func scroll(_ event:NSEvent) {
        // Normalize physical finger direction even with Natural Scrolling off.
        let sign:CGFloat=event.isDirectionInvertedFromDevice ? 1:-1
        gesture(dx:event.scrollingDeltaX*sign,dy:-event.scrollingDeltaY*sign,
                phase:event.phase,momentum:event.momentumPhase)
    }

    private func gesture(dx:CGFloat,dy:CGFloat,phase:NSEvent.Phase,momentum:NSEvent.Phase) {
        guard let m=model,island != nil,picker==nil,
              let action=swipe.update(dx:dx,dy:dy,phase:phase,momentum:momentum) else {return}
        switch action {
        case .skip(let step):
            m.skip(step)
        case .volume(let percent):
            let target=min(1,max(0,(m.data.volume*100+Double(percent)).rounded()/100))
            if target != m.data.volume {m.data.volume=target}
            if !layout.volumeVisible {layout.volumeVisible=true}
            endVolume?.cancel()
            let work=DispatchWorkItem { [weak self] in
                self?.layout.volumeVisible=false
                self?.endVolume=nil
            }
            endVolume=work
            DispatchQueue.main.asyncAfter(deadline:.now()+0.86,execute:work)
        }
    }

    private func flashEdge(_ m:Home,track:Tune) {
        edgeTask?.cancel()
        layout.light=nil
        let notes=m.notesFor(track.id)
        edgeTask=Task { @MainActor [weak self] in
            let cover=await notes.cover(side:42)
            guard !Task.isCancelled,self?.model?.currentTrack.id==track.id else {return}
            let image=cover?.cgImage(forProposedRect:nil,context:nil,hints:nil)
                ?? RecordArt.sleeves[RecordArt.number(track.id)]
            self?.layout.light=AlbumLight.sample(image)
            do {try await Task.sleep(nanoseconds:800_000_000)} catch {return}
            guard !Task.isCancelled else {return}
            self?.layout.light=nil
            self?.edgeTask=nil
        }
    }

    // A separate non-key panel keeps the transport hit targets still during
    // expansion and track changes. The search panel owns the same space.
    private func scheduleDetails() {
        guard picker==nil,expanded,hovering || insideDetails,let m=model else {return}
        retiringDetails?.cancel()
        retiringDetails=nil
        if let host=details?.contentView as? IslandHost<IslandDetails> {
            if !host.rootView.visible {host.rootView=IslandDetails(m:m,visible:true)}
            return
        }
        guard pendingDetails==nil else {return}
        let work=DispatchWorkItem { [weak self] in
            guard let self=self else {return}
            self.pendingDetails=nil
            guard self.hovering,self.expanded,self.picker==nil,let island=self.island,
                  let m=self.model,let screen=m.scene?.window?.screen ?? island.screen ?? NSScreen.main else {return}
            let panel=PlayerPanel(title:"灵动岛歌词与进度")
            panel.canHide=false
            let host=IslandHost(rootView:IslandDetails(m:m,visible:true))
            host.sizingOptions=[]
            host.hover={ [weak self] inside in self?.hover(inside,detail:true) }
            panel.scroll={ [weak self] event in self?.scroll(event) }
            panel.acceptsMouseMovedEvents=true
            panel.contentView=host
            self.details=panel
            self.positionIsland(in:screen.visibleFrame)
        }
        pendingDetails=work
        DispatchQueue.main.asyncAfter(deadline:.now()+1.0,execute:work)
    }

    private func closeDetails(immediate:Bool=false) {
        pendingDetails?.cancel()
        pendingDetails=nil
        retiringDetails?.cancel()
        retiringDetails=nil
        insideDetails=false
        guard let panel=details else {return}
        if !immediate,!reduceMotion,let m=model,
           let host=panel.contentView as? IslandHost<IslandDetails> {
            host.rootView=IslandDetails(m:m,visible:false)
            let work=DispatchWorkItem { [weak self] in self?.closeDetails(immediate:true) }
            retiringDetails=work
            DispatchQueue.main.asyncAfter(deadline:.now()+0.16,execute:work)
            return
        }
        details=nil
        panel.retire()
    }

    private func hover(_ inside:Bool,detail:Bool=false) {
        guard island != nil else {return}
        if detail {insideDetails=inside} else {hovering=inside}
        collapse?.cancel()
        collapse=nil
        if hovering || insideDetails {
            expand(true)
            scheduleDetails()
        } else {
            pendingDetails?.cancel()
            pendingDetails=nil
            scheduleCollapse()
        }
    }

    private func preview() {
        previewUntil=ProcessInfo.processInfo.systemUptime+2.6
        expand(true)
        scheduleCollapse()
    }

    private func scheduleCollapse() {
        collapse?.cancel()
        let work=DispatchWorkItem { [weak self] in
            guard let self=self,let panel=self.island else {return}
            self.collapse=nil
            if self.picker != nil || self.hovering || self.insideDetails {return}
            if !runQA && (panel.frame.contains(NSEvent.mouseLocation) ||
                         self.details?.frame.contains(NSEvent.mouseLocation)==true) {return}
            self.expand(false)
        }
        collapse=work
        let wait=max(0.14,previewUntil-ProcessInfo.processInfo.systemUptime)
        DispatchQueue.main.asyncAfter(deadline:.now()+wait,execute:work)
    }

    private func dismissIsland() {
        pendingIsland?.cancel()
        pendingIsland=nil
        guard let panel=island else {return}
        island=nil
        closeDetails(immediate:true)
        swipe=IslandSwipe()
        endVolume?.cancel()
        endVolume=nil
        edgeTask?.cancel()
        edgeTask=nil
        layout.volumeVisible=false
        layout.light=nil
        shortcut=nil
        searchMotion=nil
        picker?.retire()
        picker=nil
        collapse?.cancel()
        collapse=nil
        previewUntil=0
        motion?.invalidate()
        motion=nil
        resize = nil
        slide = nil
        layout.pages = []
        hovering=false
        expanded=false
        panel.retire()
        layout.progress=0
    }

    private func dismissCaptions() {
        captions?.retire()
        captions=nil
    }

    func close() {
        dismissIsland()
        dismissCaptions()
        model=nil
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        close()
    }

    #if TEST_ROOM
    private var testFocus:(active:Bool,hidden:Bool)?
    func focusForCheck(active:Bool,hidden:Bool=false) {
        guard runQA else {return}
        testFocus=(active,hidden)
        resync()
    }
    var islandPending:Bool {pendingIsland != nil}
    var islandPanel:NSPanel? {island}
    var detailsForCheck:NSPanel? {details}
    var edgeForCheck:AlbumLight? {layout.light}
    func detailHoverForCheck(_ inside:Bool) {if runQA {hover(inside,detail:true)}}
    func swipeForCheck(_ dx:CGFloat,_ dy:CGFloat,_ phase:NSEvent.Phase,_ momentum:NSEvent.Phase=[]) {
        if runQA {gesture(dx:dx,dy:dy,phase:phase,momentum:momentum)}
    }
    var searchPanel:IslandSearchPanel? {picker}
    func toggleSearchForCheck() {if runQA {toggleSearch()}}
    var searchTextForCheck:String {picker?.testText ?? ""}
    var searchCursorForCheck:Int {picker?.testCursor ?? -1}
    func searchForCheck() {if runQA {showSearch()}}
    var captionPanel:NSPanel? {captions}
    var captionsShownForCheck:Bool {layout.showingLyrics}
    var islandExpanded:Bool {expanded}
    var islandMoving:Bool {motion != nil}
    var islandProgress:CGFloat {layout.progress}
    var islandPages: [(track: String, offset: CGFloat)] {
        layout.pages.map { ($0.track.id, $0.offset) }
    }
    func hoverForCheck(_ inside:Bool) {
        guard runQA else {return}
        hover(inside)
    }
    func revealForCheck(_ m:Home) {
        guard runQA else {return}
        sync(m)
        preview()
    }
    #endif
}

private struct IslandResize {
    let start: CGFloat
    let end: CGFloat
    let opening: Bool
    let began = CACurrentMediaTime()
    var duration: Double {
        (opening ? 0.41 : 0.37) * sqrt(min(1, Double(abs(end - start))))
    }
}

private struct IslandPage: Identifiable {
    let id: Int
    let track: Tune
    var offset: CGFloat = 0
}

// Offsets are measured in page widths, so neighbouring records stay together
// even when the pointer opens or closes the capsule during a skip.
private struct IslandSlide {
    let began = CACurrentMediaTime()
    let pages: [IslandPage]
    let distance: CGFloat
    let destination: IslandPage
    var duration: Double { 0.36 * sqrt(min(1, Double(abs(distance)))) }

    init(pages visible: [IslandPage], track: Tune, backwards: Bool) {
        let sign: CGFloat = backwards ? -1 : 1
        var pages = visible.filter { abs($0.offset) < 1 }
        // Reversing an unfinished skip brings the same cover back from its
        // displayed position. Repeated skips keep only intersecting pages.
        let incoming: IslandPage
        if let returning = pages.first(where: { $0.track.id == track.id && $0.offset * sign >= 0 }) {
            incoming = returning
            pages.removeAll { $0.id == returning.id }
        } else {
            let edge = max(0, pages.map { $0.offset * sign }.max() ?? 0)
            let serial = (visible.map { $0.id }.max() ?? 0) &+ 1
            incoming = IslandPage(id: serial, track: track, offset: sign * (1 + edge))
        }
        self.pages = pages + [incoming]
        distance = incoming.offset
        destination = IslandPage(id: incoming.id, track: track)
    }

    func frame(_ t: CGFloat) -> [IslandPage] {
        let travel = distance * t * t * (3 - 2 * t)
        return pages.map { IslandPage(id: $0.id, track: $0.track, offset: $0.offset - travel) }
    }
}

private final class IslandLayout:ObservableObject {
    let meterHold=IslandBarHold()
    @Published var light:AlbumLight?
    @Published var volumeVisible=false
    @Published var showingLyrics=false
    @Published var progress:CGFloat=0
    @Published var pages: [IslandPage] = []
}

private final class IslandHost<Content:View>:NSHostingView<Content> {
    var hover:((Bool)->Void)?
    private var area:NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area==nil else {return}
        let region=NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeAlways,.mouseEnteredAndExited],owner:self,userInfo:nil)
        addTrackingArea(region)
        area=region
    }
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func mouseEntered(with event:NSEvent) {if !runQA {hover?(true)}}
    override func mouseExited(with event:NSEvent) {if !runQA {hover?(false)}}
}

// Every element uses a single, reversible coordinate. Width leads height
// slightly during expansion. Text has a clear lane before new controls appear.
struct IslandShape {
    static let closedSize=CGSize(width:174,height:36)
    static let openSize=CGSize(width:399,height:64)
    static let motionSize = CGSize(width: openSize.width + 8, height: openSize.height + 2)
    let progress:CGFloat

    // One soft peak, with zero velocity at both ends. A full gesture
    // stays inside the extra 8 pt reserved for spring travel.
    static func easing(_ t: CGFloat, opening: Bool) -> CGFloat {
        let time = min(1, max(0, t))
        // Give the closing spring a soft start and a longer settling tail at 30 Hz.
        let leadIn = 1 - time
        let phase = opening ? time : time * (1 - 0.6 * leadIn * leadIn)
        let remaining = 1 - phase
        let rebound: CGFloat = opening ? 8 : 7.6
        return 1 - remaining * remaining * remaining * (1 + 3 * phase - rebound * phase * phase)
    }

    private func reveal(_ from: CGFloat, _ to: CGFloat) -> CGFloat {
        // Labels and controls fade once, even as the capsule settles.
        let t = min(1, max(0, (progress - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }
    var width:CGFloat {Self.closedSize.width+(Self.openSize.width-Self.closedSize.width)*progress}
    var height:CGFloat {Self.closedSize.height+28*progress*(0.76+0.24*progress)}
    var radius:CGFloat {height*0.5}
    var cover:CGFloat {24+18*progress}
    var coverX:CGFloat {radius+progress*2}
    var titleX:CGFloat {coverX+cover/2+8+progress*3}
    var playX:CGFloat {width-radius-34*progress}
    var playSide:CGFloat {24+12*progress}
    var transportGap:CGFloat {35*progress}
    var titleWidth:CGFloat {playX-3*transportGap-playSide/2-4-5*progress-titleX}
    var artist:CGFloat {reveal(0.28,0.91)}
    var controls:CGFloat {reveal(0.52,0.94)}
    var meter:CGFloat {1-reveal(0.02,0.34)}
}

private struct IslandEdge:View {
    let light:AlbumLight?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        ZStack {
            if let light=light {
                Capsule().strokeBorder(
                    LinearGradient(colors:[Color(light.first),Color(light.second),Color(light.first)],
                                   startPoint:.leading,endPoint:.trailing),lineWidth:1.7)
                    .transition(.opacity)
            }
        }
        .animation(reduced ? nil:.easeInOut(duration:0.22),value:light)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct IslandView:View {
    @ObservedObject var m:Home
    @ObservedObject var layout:IslandLayout
    let hasShortcut:Bool
    let search:()->Void
    let lyrics:()->Void
    private func openTrack() {
        m.bringBack()
        guard m.listening.dialog==nil else {return}
        m.open(.music)
        m.showPlayer(true)
        if m.listening.panorama || m.listening.choosingScene {m.showPanorama(false)}
    }
    var body:some View {
        let track=m.currentTrack
        let shape=IslandShape(progress:layout.progress)
        let level=shape.meter
        ZStack(alignment:.topLeading) {
            Capsule().fill(LinearGradient(colors:[Color(0x192426),Color(0x0d1014)],
                                          startPoint:.topLeading,endPoint:.bottomTrailing))
            Capsule().strokeBorder(Color.white.opacity(0.16),lineWidth:1)
            IslandEdge(light:layout.light)
            ListAction(action:openTrack) {
                trackLane(track, shape, reserve:24*level)
            }.accessibilityLabel("打开唱片，"+track.title).help(track.title+" · "+track.artist)
            if level>0 {
                IslandBars(mix:m.mix,quiet:m.quietGraphics,playing:m.playing && !m.opening,
                           track:track.id,hold:layout.meterHold)
                    .frame(width:18,height:24)
                    .opacity(Double(level))
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .position(x:shape.playX-shape.playSide/2-15,y:shape.radius)
            }
            if shape.controls>0 {
                ListTool("magnifyingglass",hasShortcut ? "灵动岛搜歌  ⌃⌥⌘F":"灵动岛搜歌",14,search)
                    .foregroundColor(Color(0xbcece2))
                    .scaleEffect(0.74+0.26*shape.controls)
                    .opacity(Double(shape.controls))
                    .allowsHitTesting(shape.controls>0.85)
                    .accessibilityHidden(shape.controls<0.85)
                    .musicTarget("island.search")
                    .position(x:shape.playX-3*shape.transportGap,y:shape.radius)
                lyricsButton(shape)
                stepButton(shape,next:false)
                stepButton(shape,next:true)
            }
            ListAction(action:m.togglePlay) {
                Glyph(m.playSymbol,17)
                    .foregroundColor(Color(0x132d30))
                    .scaleEffect(shape.playSide/36)
                    .frame(width:shape.playSide,height:shape.playSide)
                    .background(Circle().fill(Color(0xbcece2)))
                    .contentShape(Rectangle())
            }.help(m.playAction).accessibilityLabel(m.playAction)
             .musicTarget("island.play")
             .position(x:shape.playX,y:shape.radius)
        }
        .frame(width:shape.width,height:shape.height)
        .musicTarget("island.capsule")
        .buttonStyle(.plain)
        .contentShape(Capsule())
        .contextMenu {
            Button("灵动岛搜歌",action:search)
            Button("回到唱片",action:openTrack)
            Button("关闭灵动岛"){m.configure{$0.island=false}}
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
    }

    private func trackLane(_ current: Tune, _ shape: IslandShape, reserve: CGFloat) -> some View {
        let inset = shape.coverX - shape.cover / 2
        let titleWidth = shape.titleWidth - reserve
        let width = shape.titleX + titleWidth - inset
        // Feather only moving edges. At rest the thumbnail stays sharp to its rim.
        let nearest = layout.pages.map { abs($0.offset) }.min() ?? 0
        let edge = Color.white.opacity(max(0, 1 - Double(nearest) * 8))
        return ZStack(alignment: .topLeading) {
            ForEach(layout.pages) { page in
                let track = page.track.id == current.id ? current : page.track
                ZStack(alignment: .topLeading) {
                    Sleeve(notes: m.notesFor(track.id), side: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 17.5 - 4.5 * shape.progress, style: .continuous))
                        .scaleEffect(shape.cover / 42)
                        .position(x: shape.cover / 2, y: shape.radius)
                    title(track, shape, width:titleWidth)
                        .position(x: shape.titleX - inset + titleWidth / 2, y: shape.radius)
                }
                .frame(width: width, height: shape.height)
                .offset(x: page.offset * (width + 10))
            }
        }
        .frame(width: width, height: shape.height)
        .clipped()
        .mask(LinearGradient(stops: [
            .init(color: edge, location: 0), .init(color: .white, location: 0.065),
            .init(color: .white, location: 0.935), .init(color: edge, location: 1)
        ], startPoint: .leading, endPoint: .trailing))
        .padding(.leading, inset)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
    }

    private func lyricsButton(_ shape:IslandShape)->some View {
        let on=layout.showingLyrics
        let tip=on ? "关闭桌面歌词":"打开桌面歌词"
        let mint=Color(0xbcece2)
        let tile=RoundedRectangle(cornerRadius:5,style:.continuous)
        return ListAction(action:lyrics) {
            Text("词").font(.system(size:12,weight:.semibold))
                .foregroundColor(on ? Color(0x132d30):mint)
                .frame(width:20,height:19)
                .background(tile.fill(on ? mint:Color.clear))
                .overlay(tile.strokeBorder(mint,lineWidth:1.3))
                .frame(width:31,height:31).contentShape(Rectangle())
        }
        .help(tip).accessibilityLabel(tip)
        .accessibilityAddTraits(on ? .isSelected:[])
        .scaleEffect(0.74+0.26*shape.controls)
        .opacity(Double(shape.controls))
        .allowsHitTesting(shape.controls>0.85)
        .accessibilityHidden(shape.controls<0.85)
        .musicTarget("island.captions")
        .position(x:shape.playX-2*shape.transportGap,y:shape.radius)
    }

    private func stepButton(_ shape:IslandShape,next:Bool)->some View {
        let x=shape.playX+(next ? shape.transportGap:-shape.transportGap)
        return ListTool(next ? "forward.end.fill":"backward.end.fill",next ? "下一首":"上一首",14) {
            m.skip(next ? 1:-1)
        }
        .foregroundColor(.white)
        .scaleEffect(0.74+0.26*shape.controls)
        .opacity(Double(shape.controls))
        .allowsHitTesting(shape.controls>0.85)
        .accessibilityHidden(shape.controls<0.85)
        .position(x:x,y:shape.radius)
    }

    private func title(_ track:Tune,_ shape:IslandShape,width:CGFloat)->some View {
        ZStack(alignment:.leading) {
            IslandTitle(track:track.id,text:track.title,progress:shape.progress,
                        settled:layout.pages.count==1 && (shape.progress==0 || shape.progress==1),
                        quiet:m.quietGraphics)
                .frame(width:width,height:20)
                .allowsHitTesting(false).accessibilityHidden(true)
                .offset(y:-9*shape.artist)
            if shape.artist>0 && !track.artist.isEmpty {
                IslandTitle(track:track.id,text:track.artist,progress:shape.progress,
                            settled:layout.pages.count==1 && shape.progress==1,
                            quiet:m.quietGraphics,line:.artist)
                    .frame(width:width,height:18)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .offset(y:16-6*shape.artist)
                    .opacity(Double(shape.artist))
            }
        }
        .frame(width:width,height:shape.height,alignment:.leading)
        .opacity(layout.volumeVisible ? 0:1)
        .overlay {
            if layout.volumeVisible {
                IslandVolume(value:m.data.volume,muted:m.data.isMuted,quiet:m.quietGraphics)
                    .allowsHitTesting(false)
            }
        }
        .clipped()
    }
}

// The panel receives events only when the user explicitly enables dragging.
// Persist the final normalized position once, after releasing the mouse.
private final class CaptionHost:NSHostingView<DesktopLyrics> {
    weak var model:Home?
    private var initial:CGPoint?
    private var origin:CGPoint?
    private(set) var dragging=false
    override func hitTest(_ point:NSPoint)->NSView? {self}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}

    override func mouseDown(with event:NSEvent) {
        initial=NSEvent.mouseLocation
        origin=window?.frame.origin
        dragging=false
    }
    override func mouseDragged(with event:NSEvent) {
        guard let window=window,let initial=initial,let origin=origin,
              let area=window.screen?.visibleFrame else {return}
        let point=NSEvent.mouseLocation
        guard dragging || hypot(point.x-initial.x,point.y-initial.y)>2 else {return}
        dragging=true
        let x=min(area.maxX-window.frame.width,max(area.minX,origin.x+point.x-initial.x))
        let y=min(area.maxY-window.frame.height,max(area.minY,origin.y+point.y-initial.y))
        window.setFrameOrigin(NSPoint(x:x,y:y))
    }
    override func mouseUp(with event:NSEvent) {
        defer {initial=nil;origin=nil;dragging=false}
        guard let m=model,let window=window,let area=window.screen?.visibleFrame else {return}
        if dragging {
            let frame=window.frame
            dragging=false
            m.configure {
                $0.captionX=Double((frame.minX-area.minX)/max(1,area.width-frame.width))
                $0.captionHeight=Double((frame.minY-area.minY)/max(1,area.height-frame.height))
            }
        } else if event.clickCount==2 {m.configure{$0.passClicks=true}}
    }
    override func rightMouseUp(with event:NSEvent) {model?.configure{$0.captions=false}}
}
