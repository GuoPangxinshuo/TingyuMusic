import SwiftUI
import AppKit

extension Home {
    // Only the active room's music bus changes. Preserve the master mute
    // and leave text editing, selection and focussed timeline sliders alone.
    func handleVolumeKey(_ event:NSEvent,in window:NSWindow)->Bool {
        guard event.keyCode==125 || event.keyCode==126,
              event.window===window,window.attachedSheet==nil,
              event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty,
              panel==nil || panel == .music,listening.dialog==nil,
              !(window.firstResponder is NSTextView),!(window.firstResponder is NSTableView)
        else {return false}
        if let slider=window.firstResponder as? NSSlider,
           (slider as? RoomSlider)?.volume != true {return false}
        let now=ProcessInfo.processInfo.systemUptime
        if event.isARepeat && now-lastVolumeRepeat<0.085 {return true}
        lastVolumeRepeat=now
        let delta=event.keyCode==126 ? 0.05 : -0.05
        let target=min(1,max(0,(data.volume+delta)*10000).rounded()/10000)
        if data.volume != target {data.volume=target}
        if !volumeVisible {volumeVisible=true}
        volumeDismiss?.cancel()
        let job=DispatchWorkItem { [weak self] in
            guard let self=self else {return}
            self.volumeDismiss=nil
            if self.quietGraphics || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                self.volumeVisible=false
            } else {
                withAnimation(.easeOut(duration:0.15)) {self.volumeVisible=false}
            }
        }
        volumeDismiss=job
        DispatchQueue.main.asyncAfter(deadline:.now()+0.92,execute:job)
        return true
    }
}

struct MusicVolumeHUD:View {
    let volume:Double
    let muted:Bool
    let quiet:Bool
    var body:some View {
        let label=String(Int((volume*100).rounded()))+"%"
        return HStack(spacing:10) {
            Glyph(muted || volume==0 ? "as.mute":"as.volume",16).frame(width:19)
            VolumeString(value:volume,quiet:quiet).frame(width:96)
            Text(label).monospacedDigit().frame(width:39,alignment:.trailing)
            if muted {Text("静音 · M 恢复").foregroundColor(Color(0xc4ebe8))}
        }
        .foregroundColor(.white).font(.system(size:13,weight:.semibold))
        .padding(.horizontal,15).frame(height:38)
        .background(Capsule().fill(Color(0x09202b).opacity(0.84)))
        .overlay(GlassRim(radius:19,amount:0.78))
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("唱片音量 "+label+(muted ? "，已静音":""))
        .musicTarget("volume.hud")
    }
}
