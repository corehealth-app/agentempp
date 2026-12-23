import SwiftUI

/// The card under the Flow's fixed reply to "bebi 500 ml de água" or
/// "pesei 82,4 hoje". Nothing is saved until the person taps Salvar; the save
/// goes through the native hydration or weight route.
@MainActor
struct FlowMeasurementProposalCard: View {
  let model: FlowNeutralIntakeModel
  let intakeID: UUID
  let proposal: FlowMeasurementProposal
  let english: Bool
  @Environment(\.bodyFlowReduceMotion) private var reduceMotion
  @State private var adjusted: FlowMeasurementProposal.Value?
  @State private var editing = false
  @State private var draft = ""
  @State private var draftInvalid = false
  @FocusState private var fieldFocused: Bool

  private var state: FlowMeasurementSaveState { model.measurementState(intakeID: intakeID) }
  private var shownValue: FlowMeasurementProposal.Value {
    switch state {
    case .saving(let value), .saved(let value), .failed(let value): value
    case .ready: adjusted ?? proposal.value
    }
  }
  private var isHydration: Bool {
    if case .hydration = proposal.value { return true }
    return false
  }
  private var domain: BodyFlowDomain { isHydration ? .hydration : .progress }
  private var title: String {
    isHydration ? (english ? "Water" : "Água") : (english ? "Weight" : "Peso")
  }
  private var unit: String { isHydration ? "ml" : "kg" }
  private var savedTitle: String {
    isHydration
      ? (english ? "Hydration logged" : "Hidratação registrada")
      : (english ? "Weight logged" : "Peso registrado")
  }
  private var borderColor: Color {
    if case .saved = state { return BodyFlowColor.color(.feedbackPositive).opacity(0.45) }
    return domain.fill.opacity(0.30)
  }
  private var rangeHint: String {
    isHydration
      ? (english ? "Use 1 to 5,000 ml." : "Use de 1 a 5.000 ml.")
      : (english ? "Use 30 to 300 kg." : "Use de 30 a 300 kg.")
  }
  private var stateKey: String {
    switch state {
    case .ready: "ready-\(editing)"
    case .saving: "saving"
    case .saved: "saved"
    case .failed: "failed-\(editing)"
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      HStack(alignment: .center, spacing: BodyFlowSpacing.sm) {
        BodyFlowDomainGlyph(domain: domain, diameter: 40)
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
          Text(verbatim: title)
            .font(BodyFlowTypography.callout)
            .foregroundStyle(BodyFlowColor.secondaryText)
          Text(verbatim: shownValue.display(english: english))
            .font(BodyFlowTypography.metricSmall)
            .foregroundStyle(domain.color)
            .contentTransition(.numericText())
        }
        Spacer(minLength: 0)
      }
      .accessibilityElement(children: .combine)

      switch state {
      case .saved:
        // Design 22/12: a confirmation line under a divider, in green.
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
          Divider()
          Label(savedTitle, systemImage: BodyFlowSymbol.selected.systemName)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(BodyFlowColor.color(.feedbackPositive))
            .accessibilityIdentifier("conversation.measurement.saved")
        }
        .transition(BodyFlowMotion.stateTransition(reduceMotion: reduceMotion))
      case .ready, .saving, .failed:
        if editing {
          editor
        } else {
          actions
        }
      }
    }
    .padding(BodyFlowSpacing.md)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      BodyFlowColor.color(.surfaceElevated),
      in: RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous)
    )
    .overlay {
      // The domain's color while it waits for Salvar; green once saved.
      RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous)
        .strokeBorder(borderColor, lineWidth: 1.5)
    }
    .animation(BodyFlowMotion.animation(.content, reduceMotion: reduceMotion), value: stateKey)
    .animation(BodyFlowMotion.animation(.content, reduceMotion: reduceMotion), value: shownValue)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("conversation.measurement.card")
  }

  @ViewBuilder private var actions: some View {
    let saving: Bool = { if case .saving = state { true } else { false } }()
    let failed: Bool = { if case .failed = state { true } else { false } }()
    let savable = model.canSaveMeasurement(shownValue)
    if failed {
      Text(english ? "Not saved. Try again." : "Não salvou. Tentar de novo.")
        .font(BodyFlowTypography.callout)
        .foregroundStyle(BodyFlowColor.color(.feedbackDestructive))
        .accessibilityIdentifier("conversation.measurement.failed")
    } else if !savable {
      Text(english ? "Adjust the value to save. " + rangeHint : "Ajuste o valor para salvar. " + rangeHint)
        .font(BodyFlowTypography.callout)
        .foregroundStyle(BodyFlowColor.secondaryText)
    }
    HStack(spacing: BodyFlowSpacing.sm) {
      Button {
        let value = shownValue
        Task { await model.saveMeasurement(intakeID: intakeID, value: value) }
      } label: {
        Text(failed ? (english ? "Try again" : "Tentar de novo") : (english ? "Save" : "Salvar"))
      }
      .buttonStyle(BodyFlowButtonStyle(role: .primary, isLoading: saving))
      .disabled(saving || !savable)
      .accessibilityIdentifier("conversation.measurement.save")
      Button {
        draft = shownValue.fieldText(english: english)
        draftInvalid = false
        editing = true
        fieldFocused = true
      } label: {
        Text(english ? "Adjust" : "Ajustar")
      }
      .buttonStyle(BodyFlowButtonStyle(role: .secondary))
      // After a failure the server may still have saved it: only the same
      // value is retried, so a new value can never add a second record.
      .disabled(saving || failed)
      .accessibilityIdentifier("conversation.measurement.adjust")
    }
  }

  @ViewBuilder private var editor: some View {
    HStack(spacing: BodyFlowSpacing.xs) {
      TextField(
        isHydration ? (english ? "Amount" : "Quantidade") : (english ? "Weight" : "Peso"),
        text: $draft
      )
      .keyboardType(isHydration ? .numberPad : .decimalPad)
      .font(BodyFlowTypography.body.monospacedDigit())
      .focused($fieldFocused)
      .bodyFlowField()
      .accessibilityLabel(title)
      .accessibilityIdentifier("conversation.measurement.field")
      .onChange(of: draft) { draftInvalid = false }
      Text(verbatim: unit)
        .font(BodyFlowTypography.headline)
        .foregroundStyle(BodyFlowColor.secondaryText)
        .accessibilityHidden(true)
    }
    Text(verbatim: rangeHint)
      .font(BodyFlowTypography.caption)
      .foregroundStyle(
        draftInvalid ? BodyFlowColor.color(.feedbackDestructive) : BodyFlowColor.secondaryText)
      .accessibilityIdentifier("conversation.measurement.range")
    HStack(spacing: BodyFlowSpacing.sm) {
      Button {
        guard let value = proposal.value.parsing(draft), model.canSaveMeasurement(value) else {
          draftInvalid = true
          return
        }
        adjusted = value
        editing = false
        fieldFocused = false
      } label: {
        Text(english ? "Use value" : "Usar valor")
      }
      .buttonStyle(BodyFlowButtonStyle(role: .primary))
      .accessibilityIdentifier("conversation.measurement.apply")
      Button {
        editing = false
        fieldFocused = false
      } label: {
        Text(english ? "Cancel" : "Cancelar")
      }
      .buttonStyle(BodyFlowButtonStyle(role: .secondary))
      .accessibilityIdentifier("conversation.measurement.cancel")
    }
  }
}
