import SwiftUI
import QuickShotGuideKit

/// First run, and Help › Show Welcome…: a short tour of what Quick Shot Guide does, drawn with the real pieces
/// (the recording bar, a step, a mark, a finished page), then the two permissions. Skippable at any point.
struct WelcomeView: View {
    let app: AppModel
    @State private var page: Int

    init(app: AppModel, page: Int = 0) {
        self.app = app
        _page = State(initialValue: page)
    }
    @Environment(\.accessibilityReduceMotion) private var still
    private let pages = 6

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch page {
                case 0: TourPage(title: "Record a Guide", text: "Press Record, then just do the task. Every click becomes a step.") { RecordScene() }
                case 1: TourPage(title: "Say what you're doing", text: "Talk as you click. Quick Shot Guide writes one clear instruction for each step.") { TalkScene() }
                case 2: TourPage(title: "Say it to mark it", text: "Say \u{201C}circle this\u{201D} as you click. Emails and passwords blur by themselves.") { SayScene() }
                case 3: TourPage(title: "Point things out", text: "Hold Control and Shift and draw. A rough circle becomes a clean one.") { DrawScene() }
                case 4: TourPage(title: "Share it", text: "Pick a look, then save a PDF or PowerPoint, or let your assistant follow it.") { GuideScene() }
                default: VStack(alignment: .leading, spacing: 16) {
                    Text("Two permissions").font(.largeTitle.weight(.semibold))
                    WelcomePermissionsPage(app: app)
                }
                .padding(.horizontal, 40)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 34)
                }
            }
            .id(page)
            .transition(still ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                       removal: .move(edge: .leading).combined(with: .opacity)))
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                Button(String(localized: "Skip")) { finish() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .opacity(page < pages - 1 ? 1 : 0)
                Spacer()
                HStack(spacing: 7) {
                    ForEach(0..<pages, id: \.self) { i in
                        Capsule().fill(i == page ? Color.primary : Color.secondary.opacity(0.35))
                            .frame(width: i == page ? 18 : 7, height: 7)
                    }
                }
                .accessibilityHidden(true)
                Spacer()
                HStack(spacing: 10) {
                    if page > 0 {
                        Button(String(localized: "Back")) { go(page - 1) }.buttonStyle(.glass)
                    }
                    if page < pages - 1 {
                        Button(String(localized: "Next")) { go(page + 1) }
                            .buttonStyle(.glassProminent)
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
            .controlSize(.large)
            .padding(.horizontal, 28)
            .padding(.bottom, 22)
        }
        .frame(width: 680, height: 560)
        .background(.regularMaterial)
        .onDisappear { app.settings.hasSeenWelcome = true }
    }

    private func go(_ p: Int) { withAnimation(.smooth(duration: 0.45)) { page = p } }
    private func finish() { app.settings.hasSeenWelcome = true; app.windows.closeWelcome() }
}

/// A picture on top, a title and one sentence under it.
private struct TourPage<Scene: View>: View {
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    @ViewBuilder let scene: () -> Scene
    var body: some View {
        VStack(spacing: 22) {
            scene()
                .frame(width: 560, height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.35)))
                .shadow(color: .black.opacity(0.15), radius: 20, y: 10)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(title).font(.largeTitle.weight(.semibold))
                Text(text).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 40)
        }
        .padding(.top, 30)
    }
}

// MARK: Scenes: the real pieces, moving

/// A soft desktop with an app window: the backdrop of every scene.
private struct Desk<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.80, green: 0.87, blue: 0.97), Color(red: 0.93, green: 0.90, blue: 0.98)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            content()
        }
        // The scenes are drawn as a light, bright desktop in either appearance.
        .environment(\.colorScheme, .light)
        .foregroundStyle(.black)
    }
}

private struct AppWindow: View {
    var highlight: Int? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.8)).frame(width: 9, height: 9) }
                Spacer()
            }
            .padding(10)
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<5) { i in
                        RoundedRectangle(cornerRadius: 5)
                            .fill(i == highlight ? Color.accentColor : Color.secondary.opacity(0.18))
                            .frame(width: 100, height: 18)
                    }
                }
                .padding(12)
                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.3)).frame(width: 150, height: 14)
                    ForEach(0..<4) { _ in RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.14)).frame(height: 12) }
                    RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.9)).frame(width: 90, height: 26)
                }
                .padding(12)
            }
        }
        .frame(width: 400, height: 210)
        .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
    }
}

/// The recording bar as it looks while recording.
private struct Bar: View {
    let step: Int
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(.red).frame(width: 9, height: 9)
            Text("Step \(step)").font(.system(size: 13, weight: .semibold)).monospacedDigit()
            Image(systemName: "mic.fill").font(.system(size: 12))
            Text("Done").font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .glassEffect(.regular.interactive(), in: Capsule())
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .glassEffect(.regular, in: Capsule())
    }
}

private struct RecordScene: View {
    @State private var t = 0
    private let points: [CGPoint] = [CGPoint(x: 150, y: 130), CGPoint(x: 150, y: 156), CGPoint(x: 340, y: 210)]
    var body: some View {
        Desk {
            AppWindow(highlight: t % 3 == 1 ? 1 : (t % 3 == 0 ? 0 : nil)).offset(y: 10)
            VStack { Bar(step: t % 3 + 1).padding(.top, 14); Spacer() }
            let p = points[t % 3]
            ZStack {
                Circle().stroke(Color.accentColor, lineWidth: 2).frame(width: 34, height: 34)
                Image(systemName: "cursorarrow").font(.system(size: 22)).offset(x: 8, y: 10)
            }
            .position(p)
            .animation(.smooth(duration: 0.7), value: t)
        }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(1.3)); t += 1 } }
    }
}

private struct TalkScene: View {
    @State private var shown = 0
    private let lines = ["Open Settings.", "Click General.", "Click About to see the version."]
    var body: some View {
        Desk {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                    if i < shown {
                        HStack(spacing: 12) {
                            Text("\(i + 1)").font(.headline).frame(width: 26, height: 26).glassEffect(.regular, in: Circle())
                            RoundedRectangle(cornerRadius: 6).fill(.white).frame(width: 70, height: 44)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.08)))
                            Text(line).font(.title3.weight(.medium))
                            Spacer()
                        }
                        .padding(10)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .frame(width: 440)
            .animation(.smooth(duration: 0.5), value: shown)
        }
        .task { while !Task.isCancelled { shown = shown >= lines.count ? 0 : shown + 1; try? await Task.sleep(for: .seconds(1.1)) } }
    }
}

private struct DrawScene: View {
    @State private var drawn: CGFloat = 0
    @State private var clean = false
    var body: some View {
        Desk {
            AppWindow().offset(y: 10)
            ZStack {
                if clean {
                    Ellipse().stroke(.red, lineWidth: 4).frame(width: 120, height: 50).transition(.opacity)
                } else {
                    Wobble().trim(from: 0, to: drawn).stroke(.red, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        .frame(width: 120, height: 54)
                }
            }
            .position(x: 342, y: 216)
            HStack(spacing: 6) {
                Key("⌃ control"); Key("⇧ shift")
            }
            .position(x: 280, y: 36)
        }
        .task {
            while !Task.isCancelled {
                clean = false; drawn = 0
                withAnimation(.easeInOut(duration: 1.2)) { drawn = 1 }
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.smooth(duration: 0.4)) { clean = true }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }
}

/// "Circle this" said at a click: the circle appears; the email on the page blurs by itself.
private struct SayScene: View {
    @State private var phase = 0
    var body: some View {
        Desk {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("Signed in as").font(.system(size: 13)).foregroundStyle(.secondary)
                    Text("dana@example.com").font(.system(size: 13, weight: .medium))
                        .blur(radius: phase >= 2 ? 5 : 0)
                        .animation(.smooth(duration: 0.5), value: phase)
                }
                RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.14)).frame(width: 300, height: 12)
                RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.14)).frame(width: 240, height: 12)
                HStack {
                    Spacer()
                    Text("Save").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 22).padding(.vertical, 7)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            Ellipse().trim(from: 0, to: phase >= 1 ? 1 : 0).stroke(.red, lineWidth: 3.5)
                                .frame(width: 118, height: 52)
                                .animation(.easeInOut(duration: 0.6), value: phase)
                        }
                }
            }
            .padding(22)
            .frame(width: 400, height: 190, alignment: .topLeading)
            .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
            .offset(y: 18)
            HStack(spacing: 8) {
                Image(systemName: "waveform").font(.system(size: 13, weight: .semibold))
                Text("\u{201C}Circle this\u{201D}").font(.system(size: 14, weight: .medium))
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .glassEffect(.regular, in: Capsule())
            .opacity(phase == 0 ? 0.4 : 1)
            .position(x: 280, y: 38)
        }
        .task {
            while !Task.isCancelled {
                phase = 0
                try? await Task.sleep(for: .seconds(0.9)); phase = 1
                try? await Task.sleep(for: .seconds(1.1)); phase = 2
                try? await Task.sleep(for: .seconds(1.8))
            }
        }
    }
}

private struct Key: View {
    let label: String
    init(_ label: String) { self.label = label }
    var body: some View {
        Text(label).font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// A hand-drawn loop.
private nonisolated struct Wobble: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let steps = 60
        for i in 0...steps {
            let a = Double(i) / Double(steps) * 2.1 * .pi
            let wob = 1 + 0.06 * sin(a * 5)
            let pt = CGPoint(x: r.midX + cos(a) * r.width / 2 * wob, y: r.midY + sin(a) * r.height / 2 * wob)
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        return p
    }
}

private struct GuideScene: View {
    var body: some View {
        Desk {
            HStack(spacing: 26) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Check your Mac's version").font(.system(size: 13, weight: .bold))
                    ForEach(1...3, id: \.self) { i in
                        HStack(alignment: .top, spacing: 6) {
                            Text("\(i)").font(.system(size: 9, weight: .bold)).frame(width: 14, height: 14)
                                .background(Circle().fill(Color.accentColor.opacity(0.2)))
                            VStack(alignment: .leading, spacing: 3) {
                                RoundedRectangle(cornerRadius: 2).fill(.black.opacity(0.55)).frame(width: 110, height: 6)
                                RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.15)).frame(width: 150, height: 44)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(width: 210, height: 250, alignment: .topLeading)
                .background(.white, in: RoundedRectangle(cornerRadius: 6))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 5)
                VStack(alignment: .leading, spacing: 10) {
                    TourChip("PDF", "doc.richtext")
                    TourChip("PowerPoint", "rectangle.on.rectangle")
                    TourChip("Your assistant", "sparkles")
                }
            }
        }
    }
}

private struct TourChip: View {
    let title: String, symbol: String
    init(_ title: String, _ symbol: String) { self.title = title; self.symbol = symbol }
    var body: some View {
        Label(title, systemImage: symbol).font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 14).padding(.vertical, 9)
            .glassEffect(.regular, in: Capsule())
    }
}
