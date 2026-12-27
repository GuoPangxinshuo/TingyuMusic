import SwiftUI
import AppKit

extension View {
    // Native fields on Ventura can dim placeholder text too far against a
    // dark background. Keep the native editor, focus ring and accessibility.
    func roomPrompt(_ title:String,visible:Bool)->some View {
        self.accessibilityLabel(title)
            .overlay(alignment:.leading) {
                if visible {
                    RoomPlaceholder(title:title)
                }
            }
    }
}

