import SwiftUI
import AppKit
import AVFoundation

struct SceneryMotionButton:View {
    @ObservedObject var m:Home
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.roomLight) private var light
    var body:some View {
        let saving=m.quietGraphics || light?.low==true
        let on=m.scenery.motion != false && !still && !saving
        let label=still ? "减少动态效果":(saving ? "省电静图":(on ? "动态背景":"静态背景"))
        let tip=still || saving ? "已按省电或辅助功能设置暂停动态背景":(on ? "改用静态照片":"播放时让风景动起来")
        return ListAction {m.toggleSceneMotion()} label:{
            HStack(spacing:6) {
                Glyph(on ? "livephoto":"livephoto.slash",16).foregroundColor(.waterSoft)
                Text(label)
            }.font(.system(size:13,weight:.medium)).foregroundColor(.milk)
             .padding(.horizontal,12).frame(height:34).contentShape(Capsule())
        }.fixedSize().help(tip).accessibilityLabel(label).accessibilityHint(tip)
            .disabled(still || saving).musicTarget("scene.motion")
    }
}

// One local, silent video track. AVFoundation handles presentation timing and
// decoding. The still photo stays behind it until the very first frame is ready.
struct SceneryFilm:NSViewRepresentable {
    let clip:String
    let playing:Bool
    func makeNSView(context:Context)->ShoreView {ShoreView(clip:clip)}
    func updateNSView(_ view:ShoreView,context:Context) {view.request(playing)}
    static func dismantleNSView(_ view:ShoreView,coordinator:()) {view.close()}
}

final class ShoreView:NSView {
    private let movie=AVPlayerLayer()
    private var player:AVQueuePlayer?
    private var looper:AVPlayerLooper?
    private var loading:Task<Void,Never>?
    private var firstFrame:NSKeyValueObservation?
    private var requested=false
    private var running=false
    private var closed=false
    private var failed=false
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    let clip:String
    init(clip:String) {
        self.clip=clip
        super.init(frame:.zero)
        wantsLayer=true
        layer?.masksToBounds=true
        movie.opacity=0
        movie.videoGravity = .resizeAspectFill
        layer?.addSublayer(movie)
    }
    required init?(coder:NSCoder) {fatalError()}
    override func layout() {
        super.layout()
        CATransaction.begin();CATransaction.setDisableActions(true)
        movie.frame=bounds
        CATransaction.commit()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let nc=NotificationCenter.default
        nc.removeObserver(self)
        if let w=window {
            for name in [NSWindow.didMiniaturizeNotification,NSWindow.didDeminiaturizeNotification,
                         NSWindow.didChangeOcclusionStateNotification] {
                nc.addObserver(self,selector:#selector(sync),name:name,object:w)
            }
        }
        sync()
    }
    override func viewDidHide() {super.viewDidHide();sync()}
    override func viewDidUnhide() {super.viewDidUnhide();sync()}
    func request(_ play:Bool) {requested=play;sync()}
    private var visible:Bool {
        guard let w=window,!w.isMiniaturized,!isHiddenOrHasHiddenAncestor else {return false}
        #if TEST_ROOM
        if runQA {return true}
        #endif
        return w.isVisible && w.occlusionState.contains(.visible)
    }
    @objc private func sync() {
        guard !closed,!failed else {return}
        let shouldPlay=requested && visible
        guard let queue=player else {
            if shouldPlay && loading==nil {prepare()}
            return
        }
        guard shouldPlay != running else {return}
        running=shouldPlay
        if shouldPlay {queue.play()} else {queue.pause()}
    }
    private func prepare() {
        let film=AVURLAsset(url:asset(clip))
        loading=Task { @MainActor [weak self] in
            let length=try? await film.load(.duration)
            guard let self=self,!self.closed,!Task.isCancelled else {return}
            self.loading=nil
            guard let duration=length,duration.isNumeric,duration.seconds>0 else {
                self.failed=true;return
            }
            let queue=AVQueuePlayer()
            queue.isMuted=true
            queue.volume=0
            queue.preventsDisplaySleepDuringVideoPlayback=false
            let template=AVPlayerItem(asset:film)
            self.player=queue
            self.looper=AVPlayerLooper(player:queue,templateItem:template,
                                      timeRange:CMTimeRange(start:.zero,duration:duration))
            self.firstFrame=self.movie.observe(\.isReadyForDisplay,options:[.new]) { [weak self] screen,_ in
                let ready=screen.isReadyForDisplay
                DispatchQueue.main.async { [weak self] in
                    guard let self=self,!self.closed else {return}
                    CATransaction.begin();CATransaction.setAnimationDuration(0.35)
                    self.movie.opacity=ready ? 1:0
                    CATransaction.commit()
                }
            }
            self.movie.player=queue
            self.sync()
        }
    }
    func close() {
        guard !closed else {return}
        closed=true
        NotificationCenter.default.removeObserver(self)
        running=false;requested=false
        loading?.cancel();loading=nil
        firstFrame?.invalidate();firstFrame=nil
        player?.pause()
        looper?.disableLooping();looper=nil
        movie.player=nil;player?.removeAllItems();player=nil
    }
    #if TEST_ROOM
    var filmState:(Bool,Double,Bool) {(movie.isReadyForDisplay,player?.currentTime().seconds ?? -1,running)}
    #endif
}
