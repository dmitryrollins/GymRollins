import SwiftUI

/// The forms the 3D body can show: the right one, then each common mistake. Scrolls sideways to the screen's edges.
struct Exercise3DFormRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let mistakes: [Exercise3DEntry.Mistake]
    /// Nil is the right form.
    let selected: String?
    let onChoose: (String?) -> Void

    private static let rightId = "right"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    chip("Right form", spoken: "Right form", id: nil, text: Theme.success, fill: Theme.successFill)
                    ForEach(mistakes) { mistake in
                        chip(mistake.label, spoken: mistake.spokenLabel, id: mistake.id, text: Theme.onAccent,
                             fill: Theme.primaryFill)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, Theme.gutter, for: .scrollContent)
            // The page's own margin, taken back: the row runs to the screen's edges.
            .padding(.horizontal, -Theme.gutter)
            .onChange(of: selected) { _, id in
                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(id ?? Self.rightId, anchor: .center) }
            }
        }
    }

    /// `text` and `fill` are the colours when selected.
    private func chip(_ label: String, spoken: String, id: String?, text: Color, fill: Color) -> some View {
        let isSelected = id == selected
        return Button { onChoose(id) } label: {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? text : Theme.textPrimary)
                .padding(.horizontal, 16)
                .frame(minHeight: Theme.minTapSize)
                .background(isSelected ? fill : Theme.card, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("exercise.3d.form.\(id ?? Self.rightId)")
        .id(id ?? Self.rightId)
    }
}
