import SwiftUI

extension View {
    // The isolated AppKit interaction checks post real events at the
    // rendered controls. No test views are linked in the release build.
    func musicTarget(_ name:String)->some View {
        #if TEST_ROOM
        return background(MusicProbe(name:name).allowsHitTesting(false).accessibilityHidden(true))
        #else
        return self
        #endif
    }
}
