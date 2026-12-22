import Foundation
import QuickShotGuideKit

/// A whole setup under one name: look, layout, page direction and caption style.
struct LookPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var styleID: String
    var layout: String
    var landscape: Bool
    var captionMode: CaptionMode

    /// The three that ship with Quick Shot Guide. Saving your own is part of Pro.
    static let builtIn: [LookPreset] = [
        LookPreset(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, name: String(localized: "Client Handoff"),
                   styleID: StyleID.brand, layout: GuideLayout.auto.rawValue, landscape: true, captionMode: .full),
        LookPreset(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, name: String(localized: "Team SOP"),
                   styleID: StyleID.clean, layout: GuideLayout.checklist.rawValue, landscape: false, captionMode: .short),
        LookPreset(id: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!, name: String(localized: "Big Print"),
                   styleID: StyleID.paper, layout: GuideLayout.bigType.rawValue, landscape: false, captionMode: .short),
    ]

    /// True when the guide and page direction already match this preset.
    func matches(_ guide: Guide, landscape: Bool) -> Bool {
        Styles.lookID(for: guide) == styleID && Styles.layout(for: guide).rawValue == layout
            && guide.captionMode == captionMode && landscape == self.landscape
    }
}
