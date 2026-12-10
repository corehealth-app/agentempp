import SwiftUI

/// C4 — "Adiciono ou corrijo?" under a meal registered in this session.
///
/// The conversation records on send, so this asks after the save: when the
/// same meal (café, almoço, lanche, jantar, ceia) already had items up to
/// 2 hours before, the Flow asks with the server's words. "Somar" only
/// closes the question. "Era correção" asks for a confirmation and then
/// removes the EARLIER items through a path the app already has (see
/// `ConversationMealAddOrCorrect.Correction`). Nothing is removed without
/// the person's tap and confirmation, and nothing is re-sent.
@MainActor
struct FlowConversationAddOrCorrectContent: View {
  let model: FlowConversationModel
  let commandID: UUID
  @State private var confirming = false
  @Environment(\.locale) private var locale
  private var english: Bool {
    BodyFlowPresentationLanguage.resolve(locale) == .englishUnitedStates
  }

  private var receipt: SavedConversationMealCommandResultSnapshot.Receipt? {
    Self.receipt(model: model, commandID: commandID)
  }

  private var earlierIDs: [UUID] { Self.earlierIDs(model: model, commandID: commandID) }

  static func receipt(model: FlowConversationModel, commandID: UUID)
    -> SavedConversationMealCommandResultSnapshot.Receipt?
  {
    model.neutralIntake?.savedRows.lazy.compactMap { row in
      if case .meal(let saved) = row.acknowledgement, row.childID == commandID {
        return saved.receipt
      }
      return nil
    }.first
  }

  static func earlierIDs(model: FlowConversationModel, commandID: UUID) -> [UUID] {
    guard let receipt = receipt(model: model, commandID: commandID) else { return [] }
    return model.addOrCorrectEarlierCommandIDs(
      excluding: commandID, localDate: receipt.localDate, mealType: receipt.mealType.rawValue)
  }

  private var ask: ConversationMealAddOrCorrect.Ask? {
    guard let receipt, !model.addOrCorrectSettled.contains(commandID),
      receipt.localDate == FlowDailyOpening.deviceToday()
    else { return nil }
    return ConversationMealAddOrCorrect.ask(
      mealType: receipt.mealType.rawValue, localDate: receipt.localDate,
      committedAt: receipt.committedAt, earlier: model.addOrCorrectEarlier(earlierIDs),
      english: english)
  }

  // The earlier meals are read by `FlowConversationAddOrCorrectLoader`, hung
  // on a view that is always on screen. A `.task` here would never run while
  // there is no question yet: a modifier on an empty `Group` goes to its
  // (zero) children, so the question waited for a read that never started.
  var body: some View {
    if let ask {
      question(ask)
    }
  }

  private var correcting: Bool { model.addOrCorrectCorrecting.contains(commandID) }

  private func question(_ ask: ConversationMealAddOrCorrect.Ask) -> some View {
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      FlowConversationBubble {
        Text(verbatim: ask.question.text)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("conversation.add-or-correct.question")
      }
      BodyFlowActionGroup {
        Button(FlowCopy.addOrCorrectAdd.text(english: english)) {
          model.settleAddOrCorrect(commandID: commandID)
        }
        .buttonStyle(BodyFlowButtonStyle(role: .secondary, isCompact: true))
        .disabled(correcting)
        .accessibilityIdentifier("conversation.add-or-correct.add")
        switch correcting ? .undo(commandIDs: []) : ask.correction {
        case .undo:
          Button(FlowCopy.addOrCorrectCorrect.text(english: english)) { confirming = true }
            .buttonStyle(BodyFlowButtonStyle(role: .primary, isCompact: true))
            .disabled(correcting || model.mealEditor?.canBeginEditing != true)
            .accessibilityIdentifier("conversation.add-or-correct.correct")
        case .openLog(let rowID):
          NavigationLink(value: AppRoute.historyMealLog(rowID: rowID)) {
            Text(FlowCopy.addOrCorrectCorrect.text(english: english))
          }
          .buttonStyle(BodyFlowButtonStyle(role: .primary, isCompact: true))
          .accessibilityHint(FlowCopy.addOrCorrectConfirmLog.text(english: english))
          .accessibilityIdentifier("conversation.add-or-correct.open-log")
        }
      }
      .padding(.leading, FlowConversationBubble<EmptyView>.avatarDiameter + BodyFlowSpacing.xs)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("conversation.add-or-correct")
    .alert(
      FlowCopy.addOrCorrectConfirmTitle.text(english: english), isPresented: $confirming
    ) {
      Button(FlowCopy.addOrCorrectDelete.text(english: english), role: .destructive) {
        // Re-read the plan at the tap: only what can still leave now.
        guard let current = self.ask, case .undo(let ids) = current.correction, !ids.isEmpty
        else { return }
        Task { await model.correctEarlierRegistrations(ids, for: commandID) }
      }
      Button(FlowCopy.cancel.text(english: english), role: .cancel) {}
    } message: {
      if case .undo(let ids)? = self.ask?.correction, ids.count > 1 {
        Text(FlowCopy.addOrCorrectConfirmUndoMany.text(english: english))
      } else {
        Text(FlowCopy.addOrCorrectConfirmUndo.text(english: english))
      }
    }
  }
}

/// Reads (never writes) the current meal of the earlier registrations of the
/// same meal, so the C4 rule sees their items and times. Put it in the
/// `.background` of a view that is always on screen under the new meal: it
/// takes no room, draws nothing and is not read by VoiceOver.
@MainActor
struct FlowConversationAddOrCorrectLoader: View {
  let model: FlowConversationModel
  let commandID: UUID

  private var earlierIDs: [UUID] {
    FlowConversationAddOrCorrectContent.earlierIDs(model: model, commandID: commandID)
  }

  var body: some View {
    Color.clear
      .accessibilityHidden(true)
      .task(id: earlierIDs) {
        guard !model.addOrCorrectSettled.contains(commandID) else { return }
        for id in earlierIDs where model.currentGroup(commandID: id) == nil
          && !model.groupUnavailable(commandID: id)
        {
          await model.loadCurrentGroup(commandID: id)
        }
      }
  }
}
