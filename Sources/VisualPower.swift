import AppKit
import Combine

// No polling or hardware-specific temperature threshold. macOS is the one
// source of truth and the user's own switch always takes priority.
struct VisualPower:Equatable {
    let saving:Bool
    let thermal:ProcessInfo.ThermalState
    var constrained:Bool {saving || thermal == .serious || thermal == .critical}
    static var current:VisualPower {
        let process=ProcessInfo.processInfo
        return VisualPower(saving:process.isLowPowerModeEnabled,thermal:process.thermalState)
    }
    static let changes=NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange)
        .merge(with:NotificationCenter.default.publisher(for:ProcessInfo.thermalStateDidChangeNotification))
        .receive(on:RunLoop.main)
        .map { _ in VisualPower.current }
        .removeDuplicates()
}

// Listen for changes even when there is no music view. A hidden window must
// be able to return on a different track without keeping graphics clocks alive.
final class WindowActivity {
    private weak var window:NSWindow?
    private weak var home:Home?
    private var asleep=false
    func connect(_ w:NSWindow,_ m:Home) {
        window=w;home=m
        let nc=NotificationCenter.default
        for name in [NSWindow.didChangeOcclusionStateNotification,NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification] {
            nc.addObserver(self,selector:#selector(refresh),name:name,object:w)
        }
        for name in [NSApplication.didHideNotification,NSApplication.didUnhideNotification] {
            nc.addObserver(self,selector:#selector(refresh),name:name,object:nil)
        }
        let workspace=NSWorkspace.shared.notificationCenter
        workspace.addObserver(self,selector:#selector(sleepScreen),name:NSWorkspace.screensDidSleepNotification,object:nil)
        workspace.addObserver(self,selector:#selector(wakeScreen),name:NSWorkspace.screensDidWakeNotification,object:nil)
        refresh()
    }
    @objc private func sleepScreen() {asleep=true;refresh()}
    @objc private func wakeScreen() {asleep=false;refresh()}
    @objc private func refresh() {
        guard let w=window,let m=home else {return}
        var visible = !asleep && !NSApp.isHidden && !w.isMiniaturized && w.isVisible && w.occlusionState.contains(.visible)
        #if TEST_ROOM
        if runQA {visible=true}
        #endif
        guard m.surfaceVisible != visible else {return}
        m.surfaceVisible=visible
        m.activeWall?.activityChanged()
        m.activeRow?.activityChanged()
    }
    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}
