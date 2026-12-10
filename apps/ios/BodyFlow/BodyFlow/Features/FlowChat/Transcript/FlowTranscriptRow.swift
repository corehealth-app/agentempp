import Foundation

/// One row of the conversation, in the order it is read (oldest at the top,
/// the newest next to the composer). The rows only NAME what is shown; every
/// action keeps going through the models that already own it, so a row can
/// never send, re-send or acknowledge anything by itself.
///
/// The identifiers are the anchors `FlowTranscriptPositioning` already
/// scrolls to: a history row uses its event ID, a message just sent uses
/// `intake/<id>` (the same ID its history event will have), and the local
/// results use `local-command/…` and `local-reply/…`.
enum FlowTranscriptRow: Equatable, Hashable, Sendable {
  /// "Carregar mensagens anteriores", at the very top.
  case loadEarlier
  /// The restored messages still to review, folded in one disclosure.
  case earlierMessages
  /// Open meal questions found in the server's list of earlier messages.
  case mealQuestionOrigins
  /// C5: the good morning, before the first message of its day.
  case dailyOpening
  /// One event of the unified history (v3). `extras` are the other workouts
  /// of the same message (W10), shown under it without repeating the words.
  case history(eventID: String, extras: [String])
  /// One event of the older v1 journal.
  case journal(eventID: String)
  /// One event of the older v2 thread journal.
  case thread(eventID: String)
  /// "Tentar de novo" when the history could not be read.
  case historyRecovery
  /// A legacy meal report saved in this session.
  case saved(commandID: UUID)
  /// The message flow of the neutral composer.
  case neutral(FlowTranscriptNeutralRow)
  /// A legacy meal report still kept on this device.
  case pending(commandID: UUID)
  /// A legacy meal report held for attention.
  case held(commandID: UUID)
  /// A legacy report stored offline without its body on screen.
  case queuedOffline(index: Int)
  /// The server says today's protein target was reached (C-conquista).
  case proteinAchievement(localDate: String)
  /// Answers kept on this device and their review buttons.
  case replyStatus
  /// The meal registered by an answer, before the history shows it.
  case linkedMeal(parent: UUID, reply: UUID)
  /// The next question of the meal just answered.
  case nextQuestion(parent: UUID, reply: UUID)
  /// Meal changes kept on this device and their notices.
  case editorStatus
  /// The question that blocks the current report.
  case terminalQuestion
  /// The legacy report waiting for its answer.
  case working
  /// A conversation-level failure ("Não consegui acessar o Flow agora.").
  case failure
  /// Nothing yet: the invitation and the suggestions.
  case empty

  /// "Carregar anteriores", the folded messages and the earlier questions
  /// stay above the list and are not scroll anchors: loading older messages
  /// keeps the reading position on the oldest history row, as before.
  var isTopControl: Bool {
    switch self {
    case .loadEarlier, .earlierMessages, .mealQuestionOrigins: true
    default: false
    }
  }

  var id: String {
    switch self {
    case .loadEarlier: "transcript.load-earlier"
    case .earlierMessages: "transcript.earlier-messages"
    case .mealQuestionOrigins: "transcript.meal-question-origins"
    case .dailyOpening: "conversation.daily-opening"
    case .history(let eventID, _), .journal(let eventID), .thread(let eventID): eventID
    case .historyRecovery: "transcript.history-recovery"
    case .saved(let id): FlowTranscriptPositioning.localAnchor(.command(id))
    case .neutral(let row): row.id
    case .pending(let id): "transcript.pending/" + id.uuidString.lowercased()
    case .held(let id): "transcript.held/" + id.uuidString.lowercased()
    case .queuedOffline(let index): "transcript.queued-offline/\(index)"
    case .proteinAchievement(let date): "transcript.protein-achievement/" + date
    case .replyStatus: "transcript.reply-status"
    case .linkedMeal(let parent, let reply), .nextQuestion(let parent, let reply):
      FlowTranscriptPositioning.localAnchor(.reply(parent: parent, reply: reply))
    case .editorStatus: "transcript.editor-status"
    case .terminalQuestion: "transcript.terminal-question"
    case .working: "transcript.working"
    case .failure: "transcript.failure"
    case .empty: "transcript.empty"
    }
  }
}

/// The rows of the neutral composer's messages (the conversation of today).
enum FlowTranscriptNeutralRow: Equatable, Hashable, Sendable {
  /// A message the Flow registered, with its card.
  case saved(intakeID: UUID)
  /// A message answered without a registration (a reply, a closed question).
  /// `historical` when the history already shows the words of the message.
  case terminal(intakeID: UUID, historical: Bool)
  /// Standalone hosts only: the restored messages, folded.
  case earlierMessages
  /// A message kept on this device: unsent, waiting, or not sure it arrived.
  case pending(intakeID: UUID)
  /// The photo or audio going out right now.
  case sendingAttachment(intakeID: UUID)
  /// The words going out right now (they appear on the tap).
  case sendingText(intakeID: UUID)
  /// "Algumas mensagens ficaram guardadas…"
  case heldNotice
  /// "Sem conexão. A mensagem ficou guardada…"
  case offlineNotice
  /// The send failed: "Não enviou." with the reason.
  case failure
  /// The step the current send is in ("Lendo a foto…").
  case stage

  var id: String {
    switch self {
    case .saved(let id), .sendingAttachment(let id), .sendingText(let id):
      FlowTranscriptPositioning.intakeAnchor(id)
    case .terminal(let id, let historical):
      historical
        ? "local-terminal/" + id.uuidString.lowercased() : FlowTranscriptPositioning.intakeAnchor(id)
    case .pending(let id): "neutral-pending/" + id.uuidString.lowercased()
    case .earlierMessages: "neutral.earlier-messages"
    case .heldNotice: "neutral.held-notice"
    case .offlineNotice: "neutral.offline-notice"
    case .failure: "neutral.failure"
    case .stage: "neutral.stage"
    }
  }
}

/// A row with an identifier that is unique in its transcript. Two rows that
/// would share an anchor (never expected) keep both, the second with a suffix,
/// so the lazy list never confuses one row with another.
struct FlowTranscriptItem: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let row: FlowTranscriptRow
}
