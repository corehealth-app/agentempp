import SwiftUI

/// Current consumed facts from a fresh owned read. Historical feedback remains
/// a separate immutable disclosure in the parent; nothing here recalculates
/// macros, targets, remaining budget or educational guidance.
struct FlowConversationMealGroupView: View {
  let group: ConversationMealGroupSnapshot
  var editing: FlowConversationMealEditActions? = nil
  var showsFacts = true
  var showsCurrentQuantity = false
  @State private var undoRequest: UndoRequest?
  @State private var removeRequest: RemoveRequest?
  @State private var lastItemNotice = false
  private struct RemoveRequest {
    let group: ConversationMealGroupSnapshot
    let item: ConversationMealGroupSnapshot.Item
  }
  private struct UndoRequest {
    let group: ConversationMealGroupSnapshot
    let save: Bool
  }
  @Environment(\.locale) private var locale
  private var language: SupportedAppLanguage { BodyFlowPresentationLanguage.resolve(locale) }
  private var english: Bool { language == .englishUnitedStates }

  var body: some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      Text(
        showsFacts || showsCurrentQuantity
          ? (english ? "Current meal" : "Refeição atual")
          : (english ? "Recorded foods" : "Alimentos registrados")
      )
      .font(BodyFlowTypography.cardTitle).accessibilityAddTraits(.isHeader)
      .accessibilityIdentifier("conversation.meal.current-title")
      FlowConversationMealPlacementView(group: group, editing: editing, english: english)
      if (showsFacts || showsCurrentQuantity) && group.revision > 0 {
        Label(
          english
            ? "Updated after the original registration" : "Atualizada após o registro original",
          systemImage: "pencil"
        )
        .font(BodyFlowTypography.caption).foregroundStyle(BodyFlowColor.secondaryText)
      }
      if let current = group.current {
        ForEach(current.items, id: \.id) { item in
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
              Text(verbatim: FoodDisplayLocalization.name(item.foodName, english: english))
                .font(BodyFlowTypography.headline)
              if showsFacts || showsCurrentQuantity {
                Text(quantity(item)).accessibilityIdentifier("conversation.meal.current-quantity")
              }
              if showsFacts {
                Text(
                  verbatim:
                    "\(amount(item.kcal)) kcal · P \(amount(item.proteinG)) g · C \(amount(item.carbsG)) g · \(english ? "F" : "G") \(amount(item.fatG)) g"
                )
                .foregroundStyle(BodyFlowColor.secondaryText)
              }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(
              "conversation.meal.current-item.\(item.id.uuidString.lowercased())")
            Spacer(minLength: BodyFlowSpacing.sm)
            if let editing, group.actions.save.allowed {
              Button {
                editing.editItem(item)
              } label: {
                Image(systemName: "pencil")
              }
              .buttonStyle(.bordered).disabled(editing.isWorking)
              .accessibilityLabel(english ? "Edit \(item.foodName)"
                : "Editar \(FoodDisplayLocalization.name(item.foodName, english: false))")
              .accessibilityIdentifier("conversation.meal.edit.\(item.id.uuidString.lowercased())")
            }
            if let editing, editing.removeItem != nil, let removal = group.actions.removeItem {
              Button {
                if removal.allowed {
                  removeRequest = .init(group: group, item: item)
                } else if removal.reason == .lastItem {
                  lastItemNotice = true
                }
              } label: {
                Image(systemName: "trash")
              }
              .buttonStyle(.bordered).disabled(editing.isWorking || (!removal.allowed && removal.reason != .lastItem))
              .accessibilityLabel(english ? "Remove \(item.foodName)"
                : "Tirar \(FoodDisplayLocalization.name(item.foodName, english: false))")
              .accessibilityIdentifier("conversation.meal.remove.\(item.id.uuidString.lowercased())")
            }
          }
        }
      } else if group.lastOperation?.kind == .registrationUndone {
        Text(english ? "Registration undone" : "Registro desfeito")
          .accessibilityIdentifier("conversation.meal.registration-undone")
      } else {
        Text(
          english
            ? "Current meal details are unavailable. This does not mean zero consumption."
            : "Os dados atuais da refeição estão indisponíveis. Isso não significa consumo zero.")
      }
      if let editing {
        if let undo = editing.undoRemove, group.actions.undoRemove?.allowed == true,
          group.lastOperation?.kind == .itemRemoved
        {
          Button(english ? "Bring the food back" : "Desfazer: devolver o alimento") {
            undo(group)
          }.disabled(editing.isWorking).accessibilityIdentifier("conversation.meal.undo-remove")
        }
        if group.actions.undoSave.allowed {
          Button(english ? "Undo last edit" : "Desfazer última edição") {
            undoRequest = .init(group: group, save: true)
          }.disabled(editing.isWorking).accessibilityIdentifier("conversation.meal.undo-save")
        }
        if group.actions.undoRegistration.allowed {
          Button(english ? "Undo registration" : "Desfazer registro", role: .destructive) {
            undoRequest = .init(group: group, save: false)
          }.disabled(editing.isWorking).accessibilityIdentifier(
            "conversation.meal.undo-registration")
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("conversation.meal.current")
    .alert(
      english ? "Remove this food?" : "Tirar este alimento?",
      isPresented: Binding(
        get: { removeRequest != nil }, set: { if !$0 { removeRequest = nil } }),
      presenting: removeRequest
    ) { request in
      Button(english ? "Remove" : "Tirar", role: .destructive) {
        editing?.removeItem?(request.group, request.item)
      }
      Button(english ? "Cancel" : "Cancelar", role: .cancel) { removeRequest = nil }
    } message: { request in
      Text(
        english
          ? "\(request.item.foodName) leaves this meal and the day is recalculated. You can undo it for 5 minutes."
          : "\(FoodDisplayLocalization.name(request.item.foodName, english: false)) sai desta refeição e o dia é recalculado. Dá para desfazer por 5 minutos.")
    }
    .alert(
      english ? "This is the only food" : "Este é o único alimento",
      isPresented: $lastItemNotice
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(
        english
          ? "To remove the whole meal, use Undo registration, or remove it on the Record screen."
          : "Para tirar a refeição inteira, use Desfazer registro, ou apague na tela Registro.")
    }
    .alert(
      english ? "Undo this change?" : "Desfazer esta alteração?",
      isPresented: Binding(
        get: { undoRequest != nil }, set: { if !$0 { undoRequest = nil } }), presenting: undoRequest
    ) { request in
      Button(english ? "Undo" : "Desfazer", role: .destructive) {
        if request.save {
          editing?.undoSave(request.group)
        } else {
          editing?.undoRegistration(request.group)
        }
      }
      Button(english ? "Cancel" : "Cancelar", role: .cancel) {}
    } message: { request in
      Text(
        request.save
          ? (english ? "Undo the selected saved edit." : "Desfazer a edição salva selecionada.")
          : (english ? "Undo this meal registration." : "Desfazer o registro desta refeição."))
    }
  }
  private func quantity(_ item: ConversationMealGroupSnapshot.Item) -> String {
    let grams = item.quantityG.flatMap {
      Decimal(string: String($0), locale: Locale(identifier: "en_US_POSIX"))
    }
    let value = MealQuantityValue(grams: grams, metadata: item.quantityDisplay, name: item.foodName)
    guard let label = value.label(language: language) else {
      return english ? "Quantity unavailable" : "Quantidade indisponível"
    }
    return value.usesReference ? "\(label) (\(amount(item.quantityG)) g)" : label
  }
  private func amount(_ value: Double?) -> String {
    guard let value else { return "—" }
    return value.formatted(
      .number.locale(language.formattingLocale).precision(.fractionLength(0...2)))
  }
}
