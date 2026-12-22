import SwiftUI
import QuickShotGuideKit

/// One guide: saying the steps, or the finished pages. Edit Steps and Done switch between them.
struct GuideDetail: View {
    let guideID: UUID
    @Binding var walking: Bool
    let close: () -> Void
    @Environment(MobileLibrary.self) private var library

    var body: some View {
        if walking {
            WalkView(guideID: guideID, done: { withAnimation(.smooth) { walking = false } }, close: close)
        } else {
            GuideScreen(guideID: guideID, edit: { withAnimation(.smooth) { walking = true } })
        }
    }
}
