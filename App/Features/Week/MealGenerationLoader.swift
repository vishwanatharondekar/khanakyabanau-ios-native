import KhanaKit
import SwiftUI

/// The scrim and card shown while AI suggestions are generated — the shopping
/// list loader's sibling (see `PulsingIcon` and `CyclingCaption`), and a port
/// of the webapp's `MealGenerationLoader`.
///
/// The call can take most of a minute with nothing partial to report, so two
/// things move, each saying something true: the icon's heartbeat (work is
/// happening), and the caption walking through what the week is cooked from and
/// which days are being planned. It blocks the week because the week is rewritten when it lands.
/// A nil `load` still shows the card, just without the details.
struct MealGenerationLoader: View {
    var load: GenerationLoad?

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
}
