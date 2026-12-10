import SwiftUI

@MainActor
struct FlowConversationMealEditorView: View {
  let model: FlowConversationMealEditModel
  @Environment(\.dismiss) private var dismiss
  @Environment(\.locale) private var locale
  private var english: Bool { BodyFlowPresentationLanguage.resolve(locale) == .englishUnitedStates }
  var body: some View {
    NavigationStack {
      ScrollView { FlowConversationMealEditorContent(model: model).padding(BodyFlowSpacing.md) }
        .background(BodyFlowColor.color(.backgroundPrimary))
        .navigationTitle(english ? "Meal edit" : "Editar refeição")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button(english ? "Close" : "Fechar") {
              model.dismiss()
              dismiss()
            }
          }
        }
    }
  }
}

/// Same content is hosted directly by the native accessibility probes. The
/// wrapper owns only scrolling/navigation; every action uses the real model.
@MainActor
struct FlowConversationMealEditorContent: View {
  let model: FlowConversationMealEditModel
  @Environment(\.locale) private var locale
  @State private var discardID: ConversationMealEditOutboxID?
  private var language: SupportedAppLanguage { BodyFlowPresentationLanguage.resolve(locale) }
  private var english: Bool { language == .englishUnitedStates }
  private var quantityUnitLabel: String {
    NutritionQuantityPresentation.unit(model.quantityUnit, english: english)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
      if model.presentation != nil {
        if model.isLocked || !model.isItemForm {
          Text(
            model.hasPreparedIntent
              ? (FlowCopy.changeKept.text(english: english))
              : (english ? "Selected change" : "Alteração selecionada")
          )
          .font(BodyFlowTypography.cardTitle)
          if !model.foodName.isEmpty {
            Text(verbatim: FoodDisplayLocalization.name(model.foodName, english: english))
              .accessibilityIdentifier("conversation.edit.locked-name")
            Text(verbatim: "\(model.quantityText(language: language)) \(quantityUnitLabel)")
              .accessibilityIdentifier("conversation.edit.locked-quantity")
          }
          if model.pendingItems.count > 1 {
            ForEach(model.pendingItems.dropFirst()) { item in
              Text(
                verbatim: "\(FoodDisplayLocalization.name(item.foodName, english: english)) · \(NSDecimalNumber(decimal: item.grams).stringValue) g"
              )
            }
          }
          if let action = model.formAction {
            switch action {
            case .save: EmptyView()
            case .undoSave: Text(FlowCopy.undoChange.text(english: english))
            case .undoRegistration:
              Text(FlowCopy.undoRecord.text(english: english))
            case .correctRegistration:
              Text(FlowCopy.addOrCorrectDelete.text(english: english))
            case let .placement(localDate, _):
              Text(verbatim: FlowCopy.moveMeal(to: localDate, english: english))
            case .undoPlacement:
              Text(english ? "Undo the change to date or meal" : "Desfazer a mudança de data ou refeição")
            case .remove:
              Text(english ? "Remove this food from the meal" : "Tirar este alimento da refeição")
            case .undoRemove:
              Text(english ? "Bring the food back" : "Devolver o alimento")
            }
          }
        } else {
          if model.isPhotoAnswerForm {
            Text(english ? "Complete the meal" : "Completar refeição")
              .font(BodyFlowTypography.headline)
          }
          if model.needsSteakPreparation {
            Text(english ? "Was the steak fried or grilled?" : "O bife foi frito ou grelhado?")
              .font(BodyFlowTypography.headline)
            HStack {
              ForEach(ConversationMealGroupSnapshot.PhotoQuestion.SteakPreparation.allCases, id: \.self) { preparation in
                Button {
                  model.foodName = preparation.foodName
                } label: {
                  Label(
                    preparation.label(english: english),
                    systemImage: model.foodName == preparation.foodName ? "checkmark.circle.fill" : "circle"
                  )
                  .frame(minHeight: 28)
                }
                .buttonStyle(.bordered)
                .tint(BodyFlowColor.accent)
                .accessibilityAddTraits(model.foodName == preparation.foodName ? .isSelected : [])
                .accessibilityIdentifier("conversation.edit.steak-preparation.\(preparation.rawValue)")
              }
            }
          } else {
            Text(english ? "Food" : "Alimento").font(BodyFlowTypography.headline)
            TextField(
              english ? "Food name" : "Nome do alimento",
              text: Binding(
                get: { FoodDisplayLocalization.name(model.foodName, english: english) },
                set: { value in
                  // A formatted display echo is not a user-authored rename.
                  if value != FoodDisplayLocalization.name(model.foodName, english: english) {
                    model.foodName = value
                  }
                })
            )
            .textFieldStyle(.roundedBorder).accessibilityIdentifier("conversation.edit.name")
          }
          Text(english ? "Quantity" : "Quantidade").font(BodyFlowTypography.headline)
          HStack {
            TextField(
              english ? "Quantity" : "Quantidade",
              text: Binding(
                get: { model.quantityText(language: language) },
                set: { model.setQuantityText($0, language: language) })
            )
            .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("conversation.edit.quantity")
            Text(verbatim: quantityUnitLabel).accessibilityIdentifier("conversation.edit.unit")
          }
          if model.canToggleQuantityUnit(language: language) {
            Button(
              model.quantityUnit == "g"
                ? (FlowCopy.usePreviousUnit.text(english: english))
                : (english ? "Enter grams" : "Informar gramas")
            ) { model.toggleQuantityUnit(language: language) }
            .accessibilityIdentifier("conversation.edit.toggle-unit")
          }
          if model.referenceChanged {
            Text(
              FlowCopy.quantityKeptInGrams.text(english: english)
            )
            .foregroundStyle(BodyFlowColor.secondaryText)
          } else if model.usesPhotoEstimate {
            Text(english ? "Estimated from the photo. Adjust if needed."
              : "Estimativa da foto. Ajuste se precisar.")
              .foregroundStyle(BodyFlowColor.secondaryText)
          } else if model.usesEstimatedReference {
            Text(
              english
                ? "Conversion uses this food's saved portion reference."
                : "A conversão usa a referência de porção salva deste alimento."
            )
            .foregroundStyle(BodyFlowColor.secondaryText)
          }
        }
        if model.isWorking {
          FlowWaitingBubble(label: english ? "Saving…" : "Salvando…")
        }
        if let failure = model.failure {
          Text(failureText(failure)).foregroundStyle(BodyFlowColor.secondaryText)
            .accessibilityIdentifier("conversation.edit.failure")
        }
        if model.canSave(language: language) || (!model.isLocked && model.isItemForm) {
          Button(
            model.hasPreparedIntent
              ? (FlowCopy.continueChange.text(english: english))
              : model.isPhotoAnswerForm
                ? (english ? "Confirm food" : "Confirmar alimento")
                : (english ? "Save edit" : "Salvar edição")
          ) { Task { await model.save(language: language) } }
          .buttonStyle(.borderedProminent).disabled(!model.canSave(language: language))
          .accessibilityIdentifier("conversation.edit.save")
        }
        if model.canCheckStatus {
          Button(english ? "Check if it was saved" : "Verificar se salvou") { Task { await model.reconcile() } }
            .accessibilityIdentifier("conversation.edit.reconcile")
        }
        if model.canResubmit {
          Button(english ? "Resend the same edit" : "Reenviar a mesma edição") {
            Task { await model.resubmit() }
          }
          .accessibilityIdentifier("conversation.edit.resubmit")
        }
        if model.canDiscardUnsent, let operation = model.pendingOperation {
          Button(
            english ? "Discard unsent edit" : "Descartar edição não enviada", role: .destructive
          ) {
            discardID = .init(operation: operation)
          }.accessibilityIdentifier("conversation.edit.discard")
        }
      } else {
        Text(english ? "This editor is unavailable." : "Este editor está indisponível.")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("conversation.edit.content")
    .alert(
      english ? "Discard unsent edit?" : "Descartar edição não enviada?",
      isPresented: Binding(
        get: { discardID != nil }, set: { if !$0 { discardID = nil } }), presenting: discardID
    ) { id in
      Button(english ? "Discard" : "Descartar", role: .destructive) {
        Task { await model.discardUnsent(id: id) }
      }
      Button(english ? "Cancel" : "Cancelar", role: .cancel) {}
    } message: { _ in
      Text(
        english
          ? "Only an edit that was never dispatched can be discarded."
          : "Somente uma edição que nunca foi enviada pode ser descartada.")
    }
  }
  private func failureText(_ value: FlowConversationFailure) -> String {
    switch value {
    case .offline:
      FlowCopy.editOffline.text(english: english)
    case .storage:
      FlowCopy.editStorage.text(english: english)
    case .changed:
      FlowCopy.editChanged.text(english: english)
    case .rateLimited:
      english
        ? "Please wait before checking again. The edit is preserved."
        : "Aguarde antes de consultar novamente. A edição está preservada."
    case .reconciliationRequired:
      FlowCopy.editCheckBeforeContinuing.text(english: english)
    case .unavailable, .invalidInput:
      english
        ? "The edit is unavailable right now. No success was assumed."
        : "A edição está indisponível no momento. A confirmação continua pendente."
    }
  }
}
