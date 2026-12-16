import SwiftUI
import TranscribeDesign

// Used by the voice sheets (`VoiceSheets.swift`) and the language picker. Moved out of the old Voices screen
// (`VoicesView`) when the swap removed it (2026-12-16, tranche 3.1).

/// Plain card whose rows are separated by 1 pt dividers inset from the leading edge.
struct DividedCard<Content: View>: View {
    let dividerInset: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(subviews) { subview in
                    if subview.id != subviews.first?.id {
                        Rectangle().fill(DS.Colour.divider).frame(height: 1).padding(.leading, dividerInset)
                            .accessibilityHidden(true)
                    }
                    subview
                }
            }
        }
        .frame(maxWidth: .infinity)
        .cardSurface(padding: EdgeInsets())
    }
}
