import SwiftUI
import UIKit
import QuickShotGuideKit

/// Quick Shot Guide for iPhone and iPad. iOS does not let an app capture other apps, so the loop here is:
/// start a stack, take ordinary screenshots in any app, come back and say each step, send the guide.
@main
struct QuickShotGuideMobileApp: App {
    @State private var library = MobileLibrary()
    @State private var stack = ScreenshotStack()
    @State private var agent = MobileAgentLink()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(stack)
                .environment(agent)
                .preferredColorScheme(.dark)
                .tint(.white)
        }
    }
}

/// The guides on this device. Same files as the Mac app writes (`GuideStore`).
@Observable
final class MobileLibrary {
    let store: GuideStore
    private(set) var guides: [Guide] = []

    init() {
        store = (try? GuideStore.appDefault()) ?? GuideStore(root: URL.temporaryDirectory)
        reload()
    }

    func reload() { guides = store.loadAll() }

    func guide(_ id: UUID) -> Guide? { guides.first { $0.id == id } }

    /// Blur secrets in new screenshots. On unless switched off (as on the Mac).
    var autoBlur: Bool { UserDefaults.standard.object(forKey: "autoBlur") as? Bool ?? true }

    func save(_ guide: Guide) {
        var g = guide
        g.updatedAt = .now
        try? store.save(g)
        guides.removeAll { $0.id == g.id }
        guides.insert(g, at: 0)
    }

    func delete(_ id: UUID) {
        try? store.delete(id)
        guides.removeAll { $0.id == id }
    }

    func image(_ guide: Guide, _ step: Step) -> CGImage? {
        ImageProcessing.load(url: store.imageURL(guide, step))
    }

    /// Adds screenshots as steps that have no words yet, in the order given, and saves at once so nothing
    /// is lost if the app is closed before they are captioned. Returns the guide they went into.
    func add(_ shots: [Data], to id: UUID?, scale: CGFloat) async -> UUID? {
        var guide = id.flatMap { self.guide($0) } ?? Guide(layout: GuideLayout.auto.rawValue)
        let store = store, guideID = guide.id
        var added: [Step] = []
        for data in shots {
            let made: (Step, CGImage)? = await Task.detached {
                guard let image = ImageProcessing.load(data), let png = ImageProcessing.pngData(image),
                      let name = try? store.writeImage(png, guideID: guideID) else { return nil }
                return (Step(imageFile: name, pixelSize: CGSize(width: image.width, height: image.height), scale: scale), image)
            }.value
            guard let made else { continue }
            var step = made.0
            let image = made.1
            // Secrets on the screenshot (email, card numbers, password dots, keys, codes) are blurred from the start.
            if autoBlur { step.blurs = await SecretFinder.find(in: image) }
            added.append(step)
        }
        guard !added.isEmpty else { return nil }
        guide.steps += added
        save(guide)
        return guide.id
    }
}

extension Guide {
    /// True while any step still has no words.
    var needsWords: Bool { steps.contains { $0.caption(captionMode).isEmpty } }
}

/// Launch arguments for drawing the app's screens in the simulator:
/// `-demo first|home|stack|walk|guide|takestack|film|marks` (`marks` takes `-demostep <n>`).
enum Demo {
    static var mode: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demo"), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
    }

    private static var sample: [FixtureFactory.Shot] {
        UIDevice.current.userInterfaceIdiom == .pad ? FixtureFactory.tabletShots : FixtureFactory.phoneShots
    }

    /// Installs the sample guide and says which guide to open, if any.
    static func open(_ library: MobileLibrary) -> UUID? {
        guard let mode, mode == "walk" || mode == "guide" || mode == "home" || mode == "marks" else { return nil }
        if library.guides.isEmpty, var g = try? FixtureFactory.install(sample, title: "Approve a Time-Off Request", into: library.store) {
            if mode == "marks" {
                for i in g.steps.indices { g.steps[i].spoken = ""; g.steps[i].short = nil; g.steps[i].full = nil; g.steps[i].marks = [] }
                try? library.store.save(g)
            }
            if mode == "walk" {
                for i in g.steps.indices where i >= 2 { g.steps[i].spoken = ""; g.steps[i].short = nil; g.steps[i].full = nil }
                try? library.store.save(g)
            }
            library.reload()
        }
        return mode == "home" ? nil : library.guides.first?.id
    }
}

extension Demo {
    /// `-demo stack`: the home screen with four sample screenshots waiting.
    static func fillStack(_ stack: ScreenshotStack) {
        guard mode == "stack" || mode == "film" else { return }
        let sample = UIDevice.current.userInterfaceIdiom == .pad ? FixtureFactory.tabletShots : FixtureFactory.phoneShots
        let images = sample.enumerated().compactMap { i, shot -> (String, Data)? in
            guard let img = FixtureFactory.image(shot), let png = ImageProcessing.pngData(img) else { return nil }
            return ("sample-\(i)", png)
        }
        stack.useSamples(images)
    }
}

extension Demo {
    /// `-demo film`: the app runs its whole loop by itself so the screen can be recorded. The stack is
    /// waiting, the words come in as if they were being said, two looks are tried and Send opens.
    static var film: Bool { mode == "film" }

    /// What is said on a step of the film.
    static func filmWords(_ index: Int) -> String {
        sample.indices.contains(index) ? sample[index].spoken : ""
    }

    static let filmTitle = "Approve a Time-Off Request"

    /// `-demo marks -demostep <n>`: the walk opens on that step and the words below are kept as if they had
    /// just been said, so the marks on screen are the ones spoken markup really makes.
    static var step: Int {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demostep"), args.indices.contains(i + 1) else { return 0 }
        return Int(args[i + 1]) ?? 0
    }

    static func markWords(_ index: Int) -> String {
        let said = [
            "Open Crewboard and tap Requests, circle Requests in yellow and number it one.",
            "Tap the time off request you want to look at. Put an arrow on Time Off Dana and blur Priya.",
            "Check the dates, then tap Approve.",
            "Go to Schedule to make sure the shift is covered, highlight Schedule in green.",
        ]
        return said.indices.contains(index) ? said[index] : ""
    }
}
