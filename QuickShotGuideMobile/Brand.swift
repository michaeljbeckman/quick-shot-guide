import SwiftUI
import QuickShotGuideKit

/// The app's mark (`AppMarkShape`), fitted to any square.
struct AppMark: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 512
        return Path(AppMarkShape.path()).applying(CGAffineTransform(translationX: rect.midX - 256 * s, y: rect.midY - 256 * s).scaledBy(x: s, y: s))
    }
}

/// The mark and the name, as in the Mac app.
struct Wordmark: View {
    var size: CGFloat = 34

    var body: some View {
        HStack(spacing: size * 0.22) {
            AppMark().frame(width: size * 1.05, height: size * 1.05)
            Text("Quick Shot Guide").font(.system(size: size, weight: .bold))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Quick Shot Guide")
    }
}

/// A guide's steps as a row of dots: said steps solid, the current one lit and larger, the rest faint.
/// Tapping a dot jumps to that step.
struct StepTrail: View {
    let said: [Bool]
    let current: Int
    var jump: ((Int) -> Void)?

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(said.indices, id: \.self) { i in
                        Button { jump?(i) } label: {
                            Circle()
                                .fill(.white.opacity(i == current ? 1 : (said[i] ? 0.55 : 0.18)))
                                .frame(width: 11, height: 11)
                                .scaleEffect(i == current ? 1.35 : 1)
                                .frame(width: 26, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(i)
                        .accessibilityLabel("Step \(i + 1)\(said[i] ? "" : ", not said yet")")
                    }
                }
                .padding(.horizontal, 4)
                .frame(minWidth: 0)
            }
            .onChange(of: current) { _, i in withAnimation { reader.scrollTo(i, anchor: .center) } }
        }
        .frame(height: 34)
    }
}
