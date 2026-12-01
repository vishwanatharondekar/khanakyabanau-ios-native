import KhanaKit
import SwiftUI

/// The scrim and card shown while AI suggestions are generated — the shopping
/// list loader's sibling (see `PulsingIcon` and `CyclingCaption`), and a port
/// of the webapp's `MealGenerationLoader`.
///
/// The call can take most of a minute with nothing partial to report, so three
/// things move, each saying something true: the icon's heartbeat (work is
/// happening), the caption walking through what the week is cooked from and
/// which days are being planned, and the week outline shimmering where dishes
/// are coming. It blocks the week because the week is rewritten when it lands.
/// A nil `load` still shows the card, just without the details.
struct MealGenerationLoader: View {
    var load: GenerationLoad?

    private static let shortDays = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]

    /// VoiceOver gets one steady line rather than a caption every 1.8 seconds.
    private var status: String {
        let mealCount = load?.mealCount ?? 0
        let count: String? = switch mealCount {
        case 0: nil
        case 1: "Planning 1 meal."
        default: "Planning \(mealCount) meals."
        }
        return ["Cooking up your week.", count, load?.footnote].compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            PaperCard(cornerRadius: 28) {
                VStack(spacing: 0) {
                    PulsingIcon(systemImage: "frying.pan")
                        .padding(.bottom, 12)
                    Text("Cooking up your week")
                        .kkbFont(.displaySmall)
                        .foregroundStyle(Kkb.textPrimary)
                        .padding(.bottom, 6)
                    CyclingCaption(captions: load?.captions ?? [])
                    if let outline = load?.outline, !outline.isEmpty {
                        weekOutline(outline)
                            .padding(.top, 20)
                    }
                    if let footnote = load?.footnote {
                        Text(footnote)
                            .kkbFont(.bodySmall)
                            .foregroundStyle(Kkb.textSecondary)
                            .padding(.top, 16)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 380)
            .padding(.horizontal, 24)
        }
        .transition(.opacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status)
    }

    /// The week in the shape the result takes: a row per day, a bar per meal.
    /// Dishes that stay are solid; the slots being planned shimmer.
    private func weekOutline(_ outline: [[Bool]]) -> some View {
        VStack(spacing: 6) {
            ForEach(Array(outline.enumerated()), id: \.offset) { day, slots in
                HStack(spacing: 12) {
                    Text(Self.shortDays[day])
                        .kkbFont(.labelSmall)
                        .foregroundStyle(Kkb.textSecondary)
                        .frame(width: 34, alignment: .leading)
                    HStack(spacing: 6) {
                        ForEach(Array(slots.enumerated()), id: \.offset) { _, staying in
                            Group {
                                if staying {
                                    Capsule().fill(Kkb.terracotta200)
                                } else {
                                    Shimmer().clipShape(Capsule())
                                }
                            }
                            .frame(height: 12)
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Kkb.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
