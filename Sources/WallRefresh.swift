import AppKit
import CoreVideo

// Ventura's display-synchronised clock. The high priority CoreVideo block
// only signals a coalescing dispatch source. All UI work stays on main.
final class WallRefresh {
    private var link:CVDisplayLink?
    private var feed:DispatchSourceUserDataReplace?
    private var timer:Timer?
    private var slow=false
    private(set) var running=false
    var advance:((TimeInterval)->Void)?
    private var display:CGDirectDisplayID=0
    private func connect(_ screen:NSScreen?)->Bool {
        let id=(screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        if id==display && link != nil {return true}
        disconnect()
        var target:CVDisplayLink?
        guard CVDisplayLinkCreateWithCGDisplay(id,&target)==kCVReturnSuccess,let target=target else {return false}
        let frequency=CVGetHostClockFrequency()
        guard frequency>0 else {return false}
        let timing=CVDisplayLinkGetNominalOutputVideoRefreshPeriod(target)
        let period=timing.timeScale>0 && timing.timeValue>0
            ? Double(timing.timeValue)/Double(timing.timeScale) : 1.0/60
        // Forward only the newest deadline. A late main-thread delivery
        // must never cause several old frames to be painted in sequence.
        let signal=DispatchSource.makeUserDataReplaceSource(queue:.main)
        signal.setEventHandler { [weak self] in
            guard let self=self,self.running,!self.slow,let feed=self.feed else {return}
            let now=CACurrentMediaTime()
            let next=Double(feed.data)/frequency
            let frame=next-period
            self.advance?(abs(frame-now)<period*0.65 ? frame:now)
        }
        signal.resume()
        let status=CVDisplayLinkSetOutputHandler(target){ _,_,output,_,_ in
            signal.replace(data:UInt(output.pointee.hostTime))
            return kCVReturnSuccess
        }
        guard status==kCVReturnSuccess else {signal.cancel();return false}
        display=id;feed=signal;link=target
        return true
    }
    func start(_ screen:NSScreen?,low:Bool) {
        if running {return}
        slow=low
        if !low,connect(screen),let link=link,CVDisplayLinkStart(link)==kCVReturnSuccess {
            running=true;return
        }
        // A headless screen or low-power mode can use a shorter-lived timer.
        slow=true;running=true
        let t=Timer(timeInterval:1/(low ? 30.0:60.0),repeats:true) { [weak self] _ in self?.advance?(CACurrentMediaTime()) }
        t.tolerance=0.0008
        timer=t;RunLoop.main.add(t,forMode:.common)
    }
    func pause(){
        running=false
        timer?.invalidate();timer=nil
        if let l=link,CVDisplayLinkIsRunning(l) {CVDisplayLinkStop(l)}
    }
    func disconnect(){
        pause();feed?.cancel();feed=nil;link=nil
    }
    deinit {disconnect()}
}
