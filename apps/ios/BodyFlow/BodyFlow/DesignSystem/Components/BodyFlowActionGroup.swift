import SwiftUI

struct BodyFlowActionGroup<Content: View>: View {
    var surface: BodyFlowColor.Role = .backgroundPrimary
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BodyFlowRadius.card)

        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BodyFlowSpacing.sm)
        .background(BodyFlowColor.color(surface), in: shape)
        .overlay { shape.strokeBorder(BodyFlowColor.color(.borderSubtle)) }
        .accessibilityElement(children: .contain)
    }
}
