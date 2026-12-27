import AppKit
import SwiftUI
import QuartzCore
import Carbon.HIToolbox

// Register exactly one combination for the lifetime of the visible island.
// No key monitor runs in other apps. Leave an existing binding alone.
final class IslandSearchShortcut {
    private var token:EventHotKeyRef?
    private var handler:EventHandlerRef?
    private let show:()->Void

    init?(_ action:@escaping ()->Void) {
        show=action
        guard !runQA else {return nil}
        let target=GetApplicationEventTarget()
        let id=EventHotKeyID(signature:0x54595347,id:1) // TYSG
        let modifiers=UInt32(cmdKey) | UInt32(controlKey) | UInt32(optionKey)
        guard RegisterEventHotKey(UInt32(kVK_ANSI_F),modifiers,id,target,
                                  UInt32(kEventHotKeyExclusive),&token)==noErr else {return nil}
        var spec=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let result=InstallEventHandler(target,{ _, event, info in
            guard let event=event,let info=info else {return OSStatus(eventNotHandledErr)}
            var key=EventHotKeyID(signature:0,id:0)
            guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                    nil,MemoryLayout<EventHotKeyID>.size,nil,&key)==noErr,
                  key.signature==0x54595347,key.id==1 else {return OSStatus(eventNotHandledErr)}
            let owner=Unmanaged<IslandSearchShortcut>.fromOpaque(info).takeUnretainedValue()
            DispatchQueue.main.async { [weak owner] in owner?.show() }
            return OSStatus(noErr)
        },1,&spec,Unmanaged.passUnretained(self).toOpaque(),&handler)
        guard result==noErr else {return nil}
    }

    deinit {
        if let token=token {UnregisterEventHotKey(token)}
        if let handler=handler {RemoveEventHandler(handler)}
    }
}

private final class IslandQuery:ObservableObject {
    @Published var text=""
    @Published var cursor=0

    func matches(_ m:Home)->[SongLine] {
        if !text.isEmpty {return m.library.homeMatches(text)}
        let index=m.library
        let recent=index.idList(.recent).filter{index.rows[$0]?.canPlay==true}
        let tracks=recent.isEmpty ? index.local:recent
        return tracks.prefix(3).compactMap{index.rows[$0]}
    }
}

// Only this short-lived panel can receive keyboard focus. The transport and
// lyrics windows stay non-key and the user's working app stays frontmost.
final class IslandSearchPanel:NSPanel,NSTextFieldDelegate {
    override var canBecomeKey:Bool {!runQA && !closing}
    override var canBecomeMain:Bool {false}
    private let field=NSTextField()
    private let query=IslandQuery()
    private weak var model:Home?
    private var dismiss:(()->Void)?
    private let shell=CAGradientLayer()
    private let aperture=CALayer()
    private let controls=NSView()
    private static let height:CGFloat=198
    // The small margin catches the spring without resizing a live text editor.
    private static let travel:CGFloat=4
    private(set) var progress:CGFloat=0
    private(set) var closing=false
    private var focusRevision=0

    init(model m:Home,dismiss:@escaping ()->Void) {
        model=m
        self.dismiss=dismiss
        let bounds=NSRect(x:0,y:0,width:IslandShape.openSize.width,height:Self.height+Self.travel)
        super.init(contentRect:bounds,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        title="灵动岛搜歌"
        isReleasedWhenClosed=false
        isRestorable=false
        isExcludedFromWindowsMenu=true
        isFloatingPanel=true
        canHide=false
        becomesKeyOnlyIfNeeded=false
        hidesOnDeactivate=false
        hasShadow=false
        backgroundColor = .clear
        isOpaque=false
        level = .floating
        appearance=NSAppearance(named:.darkAqua)
        collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        if runQA {alphaValue=0;ignoresMouseEvents=true}
        let content=NSView(frame:bounds)
        content.wantsLayer=true
        shell.colors=[rgb(0x192426),rgb(0x0d1014)]
        shell.startPoint=CGPoint(x:0,y:1)
        shell.endPoint=CGPoint(x:1,y:0)
        shell.borderColor=rgb(0xffffff,0.18)
        shell.borderWidth=1
        shell.cornerCurve = .continuous
        shell.zPosition = -1
        content.layer?.addSublayer(shell)
        aperture.backgroundColor=NSColor.black.cgColor
        aperture.cornerCurve = .continuous
        controls.frame=NSRect(x:0,y:Self.travel,width:bounds.width,height:Self.height)
        controls.autoresizingMask=[.width]
        controls.wantsLayer=true
        content.addSubview(controls)
        let picker=IslandMatches(m:m,query:query,choose:{ [weak self] song in self?.play(song) },
                                 close:{ [weak self] in self?.dismiss?() })
        let host=NSHostingView(rootView:picker)
        host.sizingOptions=[]
        host.frame=controls.bounds
        host.autoresizingMask=[.width,.height]
        controls.addSubview(host)

        field.frame=NSRect(x:42,y:Self.height-33,width:bounds.width-90,height:20)
        field.autoresizingMask=[.width,.minYMargin]
        field.isBordered=false
        field.drawsBackground=false
        field.focusRingType = .none
        field.font=NSFont.systemFont(ofSize:14,weight:.medium)
        field.textColor = .white
        field.cell?.usesSingleLineMode=true
        field.cell?.isScrollable=true
        field.placeholderAttributedString=NSAttributedString(string:"搜歌名、歌手或拼音",
            attributes:[.foregroundColor:NSColor(white:0.92,alpha:0.72)])
        field.setAccessibilityLabel("搜索本地歌曲")
        field.delegate=self
        controls.addSubview(field)
        contentView=content
        initialFirstResponder=field
        reveal(0)
    }

    // Reveal the search bar first, then draw the lower edge past the rows.
    // Keep AppKit's insertion point, hit targets and SwiftUI layout stationary.
    func reveal(_ phase:CGFloat) {
        guard let view=contentView else {return}
        progress=min(1,max(0,phase))
        func ease(_ from:CGFloat,_ to:CGFloat)->CGFloat {
            let t=min(1,max(0,(progress-from)/(to-from)))
            return t*t*(3-2*t)
        }
        let width=view.bounds.width
        let seed=min(IslandShape.closedSize.width,width)
        let span=seed+(width-seed)*ease(0,0.32)
        let drop=IslandShape.easing((progress-0.22)/0.78,opening:true)
        let depth=26+20*ease(0,0.28)+(Self.height-46)*drop
        let box=NSRect(x:(width-span)/2,y:view.bounds.height-depth,width:span,height:depth)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shell.frame=box
        shell.cornerRadius=min(24,depth/2)
        shell.opacity=Float(ease(0,0.22))
        aperture.frame=box.offsetBy(dx:0,dy:-Self.travel)
        aperture.cornerRadius=shell.cornerRadius
        if progress<1 {
            if controls.layer?.mask == nil {controls.layer?.mask=aperture}
        } else {controls.layer?.mask=nil}
        controls.layer?.opacity=Float(ease(0.22,0.35))
        CATransaction.commit()
    }

    func position(in area:NSRect) {
        let width=min(IslandShape.openSize.width,area.width)
        let origin=NSPoint(x:(area.midX-width/2).rounded(),
                           y:area.maxY-IslandShape.openSize.height-frame.height-12)
        let next=NSRect(origin:origin,size:NSSize(width:width,height:frame.height))
        if frame != next {
            setFrame(next,display:true)
            reveal(progress)
        }
    }

    func focusSearch() {
        focusRevision &+= 1
        if closing {
            closing=false
            query.cursor=0
            query.text=""
            field.stringValue=""
        }
        if !runQA {
            ignoresMouseEvents=false
            if !isVisible {orderFrontRegardless()}
            makeKey()
        }
        makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    func beginClosing() {
        closing=true
        ignoresMouseEvents=true
        makeFirstResponder(nil)
        if isKeyWindow {resignKey()}
    }

    func retire() {
        dismiss=nil
        closing=true
        field.delegate=nil
        makeFirstResponder(nil)
        orderOut(nil)
        contentView=nil
    }

    override func resignKey() {
        super.resignKey()
        guard !closing else {return}
        let revision=focusRevision
        DispatchQueue.main.async { [weak self] in
            guard let panel=self,!panel.isKeyWindow,!panel.closing,panel.focusRevision==revision else {return}
            panel.dismiss?()
        }
    }

    func controlTextDidChange(_ notification:Notification) {
        query.cursor=0
        query.text=String(field.stringValue.prefix(160))
    }

    private func play(_ song:SongLine) {
        guard !closing,let m=model,m.library.rows[song.id]?.canPlay==true else {return}
        dismiss?()
        m.playID(song.id)
    }

    override func sendEvent(_ event:NSEvent) {
        if closing && event.type == .keyDown {return}
        if event.type == .leftMouseDown && (closing || progress<0.32 || !shell.frame.contains(event.locationInWindow)) {return}
        if event.type == .keyDown,let m=model,
           event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            switch event.keyCode {
            case 53:dismiss?();return
            case 125,126:
                let count=query.matches(m).count
                query.cursor=max(0,min(count-1,query.cursor+(event.keyCode==125 ? 1:-1)))
                return
            case 36,76:
                let rows=query.matches(m)
                if !event.isARepeat,rows.indices.contains(query.cursor) {play(rows[query.cursor])}
                return
            default:break
            }
        }
        super.sendEvent(event)
    }

    #if TEST_ROOM
    var testFrame:NSRect {shell.frame}
    var testClipping:Bool {controls.layer?.mask != nil}
    var testCursor:Int {query.cursor}
    var testText:String {query.text}
    #endif
}

private struct IslandMatches:View {
    @ObservedObject var m:Home
    @ObservedObject var query:IslandQuery
    let choose:(SongLine)->Void
    let close:()->Void
    private let mint=Color(0xbcece2)
    private let secondary=Color(0xc6d4db)

    var body:some View {
        let rows=query.matches(m)
        return VStack(spacing:0) {
            HStack {
                Glyph("magnifyingglass",15).foregroundColor(mint)
                Spacer()
                ListTool("xmark","收起搜歌  Esc",12,close)
            }.padding(.leading,17).padding(.trailing,11).frame(height:46)
            Color.white.opacity(0.13).frame(height:1).padding(.horizontal,16)
            if rows.isEmpty {
                Text(query.text.isEmpty ? "还没有本地歌曲":"没有找到可播放的歌曲")
                    .foregroundColor(secondary).font(.system(size:13))
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(rows.indices,id:\.self) { i in
                                item(rows[i],selected:query.cursor==i).id(i)
                            }
                        }
                    }
                    .onChange(of:query.cursor) {index in proxy.scrollTo(index)}
                    .onChange(of:query.text) {_ in proxy.scrollTo(0,anchor:.top)}
                }.padding(.horizontal,7)
            }
        }.padding(.bottom,7)
         .foregroundColor(.white).buttonStyle(.plain).environment(\.colorScheme,.dark)
         .onChange(of:rows.count) {count in if query.cursor>=count {query.cursor=0}}
         .task(id:query.text.isEmpty || m.importing ? nil:ObjectIdentifier(m.library)) {
             guard !query.text.isEmpty,!m.importing,!m.library.spellingReady else {return}
             let index=m.library
             let spelling=await SongSpelling.build(index.rows,bins:index.bins)
             guard !Task.isCancelled,index===m.libraryIndex else {return}
             index.acceptSpelling(spelling)
             query.objectWillChange.send()
         }
    }

    private func item(_ song:SongLine,selected:Bool)->some View {
        ListAction(action:{choose(song)}) {
            HStack(spacing:10) {
                Sleeve(notes:m.notesFor(song.id),side:33).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:3) {
                    Text(song.title).font(.system(size:13,weight:.semibold))
                    Text(song.artist).font(.system(size:11.5)).foregroundColor(secondary)
                }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                Text(DayKey.timer(Int(song.seconds))).monospacedDigit().font(.system(size:12))
                    .foregroundColor(secondary)
                Glyph("play.fill",11).foregroundColor(mint)
            }
            .padding(.horizontal,11).frame(height:48)
            .background(RoundedRectangle(cornerRadius:13).fill(mint.opacity(selected ? 0.17:0)))
            .contentShape(Rectangle())
        }.buttonStyle(PressStyle(radius:13))
         .help(song.title+" · "+song.artist)
         .accessibilityLabel("播放 \(song.title)，\(song.artist)")
         .accessibilityAddTraits(selected ? .isSelected:[])
         .musicTarget("island.result."+song.id)
    }
}
