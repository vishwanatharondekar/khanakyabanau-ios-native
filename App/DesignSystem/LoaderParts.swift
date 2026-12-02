import SwiftUI

// The moving parts shared by the two long AI waits — the shopping list being
// built and the week's suggestions being generated — so they read as one
// family and cannot drift apart.

/// The subject of the wait, bobbing, with a ring that swells and fades behind
/// it — a heartbeat, not a spinner.
struct PulsingIcon: View {
    var systemImage: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(Kkb.terracotta200)
                .frame(width: 72, height: 72)
                .scaleEffect(pulsing ? 1.45 : 1)
                .opacity(pulsing ? 0 : 1)
                .animation(
                    pulsing ? .easeOut(duration: 1.6).repeatForever(autoreverses: false) : nil,
                    value: pulsing
                )
            Circle()
                .fill(Kkb.terracottaSurface)
                .frame(width: 72, height: 72)
            Image(systemName: systemImage)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Kkb.accentText)
                .offset(y: pulsing ? -4 : 0)
                .animation(
                    pulsing ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true) : nil,
                    value: pulsing
                )
        }
        .frame(width: 104, height: 104)
        .accessibilityHidden(true)
        .onAppear { pulsing = !reduceMotion }
    }
}

/// One line at a time from `captions`, each sliding up into place, looping;
/// restarts when they change.
struct CyclingCaption: View {
    /// How long each caption stays before the next slides up.
    static let interval: Duration = .milliseconds(1_800)

    var captions: [String]

    @State private var index = 0

    var body: some View {
        // The timer lives on the container: the text's identity changes with
        // every caption, which would cancel a task attached to it.
        ZStack {
            if !captions.isEmpty {
                Text(captions[index % captions.count])
                    .kkbFont(.bodyMedium)
                    .fontWeight(.medium)
                    .foregroundStyle(Kkb.accentText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .id(index)
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)
                    ))
            }
        }
        .clipped()
        .task(id: captions) {
            index = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.interval)
                if Task.isCancelled { break }
                withAnimation(.easeInOut(duration: 0.35)) { index += 1 }
            }
        }
    }
}
