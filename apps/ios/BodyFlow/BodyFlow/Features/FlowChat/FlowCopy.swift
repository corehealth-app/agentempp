import Foundation

/// Every line the Flow conversation says on screen, in plain words: the
/// person reads "mensagem", "guardada", "Tentar de novo" — never the protocol
/// words of the code ("original", "relato", "factual", "protegido"). The
/// guarantees behind each line (nothing is re-sent on its own, an account
/// change drops the old screen) are unchanged; only the wording is simple.
///
/// `FlowCopyTests` reads every case and every formatted line and fails on a
/// technical word, an ISO date or a server code.
enum FlowCopy: CaseIterable, Sendable {
  // Navigation and common actions
  case backToConversation, answerFlow, writeAnotherMessage, checkIfRecorded
  case discard, cancel, tryAgain, remove, apply, reviewSuggestion, newMessage
  case assistantCaption, openingConversation
  case discardUnsentTitle, discardUnsentMessage, discardUnsentExplanation
  // Questions
  case howMuchDidYouHave, questionChanged, retryOpenQuestion, openingQuestion
  case listeningToAnswer, questionQuantity, questionMealType, questionLabel, questionGeneric
  // Pending answers and changes kept on this device
  case reviewPendingAnswer, reviewAnotherPendingAnswer, answerHeld
  case reviewPendingChange, reviewAnotherPendingChange, changeHeld, earlierChangeFound
  case mealRecorded, activityRecorded, mealNotRecorded, messageNotRecorded
  case cannotAnswerHereYet, savedCannotAnswerYet
  // History
  case loadEarlierMessages, loadingEarlierMessages, historyUnavailable
  case restoreConversation, retryHistory, checkRecord
  case awaitingConfirmation, messageWithAttachment, messageAttachment, mealAttachment
  // Legacy meal reports still waiting on this device
  case sendMessage, resendSameMessage, messageNeedsAttention, storedOfflineNeedsConnection
  case pendingNotRecorded, pendingKept, storedNotSentYet, notConfirmedYet
  // Edit notices
  case editSaved, editUndone, registrationUndone, placementSaved, placementUndone
  case itemRemoved, itemRemoveUndone
  // Failures (legacy report and conversation)
  case failureOffline, failureStorageDraft, failureStorageUpdate, failureInvalidMessage
  case failureCheckBeforeRetry, failureWaitBeforeSending, failureSessionChanged, failureUnavailable
  // Composer
  case messageToFlow, sendMessageAccessibility, attachPhotoOrAudio, attachmentsUnavailable
  case takePhoto, photoLibrary, chooseAudio, recordAudio, swipeToCancel
  case audioAttached, photoAttached, attachmentNotSent, discardKeptAttachment
  case checkMessage, discardUnsentShort, meal, noMealHint, mealOptional, mealNotSelected
  case messageSaved, messageLockedExplanation, attachmentWithoutCaption, tellFlowWhatYouAte
  case tellFlowWhatYouDid
  case continueWithMessage, sendMeal, attachToFlow, attachToMeal, captureExplanation
  // Neutral transcript
  case earlierMessagesToReview, someMessagesKept, offlineMessageKept
  case resumeAnalysis, send, removeFromQueue, retrySameMessage
  case dayClosed, attachmentAnalysisFailed, attachmentReceivedPending
  case storedAndNotSent, notSureItArrived, checkingIfItArrived, tellMeMore, resumeMessage
  case preparingReply, writingComment, didNotRecordAnything, needsAnswer, messageKeptNotConfirmed
  case noRecordFound, waitingRecordConfirmation, expenditureUnavailable
  case neutralOffline, neutralStorage, neutralChanged, neutralWait, neutralInvalid
  case neutralCheckBeforeContinuing, neutralUnavailable
  // Sending stages (the bubble never stays still while waiting)
  case stageSending, stageSendingPhoto, stageReadingPhoto, stageSendingAudio, stageReadingAudio, stageAnalyzing
  case patienceShort, patienceLong
  // Meal details and edits
  case asItWasRecorded, changedAfterRecording, changeKept, undoChange, undoRecord
  case usePreviousUnit, quantityKeptInGrams, continueChange
  case editOffline, editStorage, editChanged, editCheckBeforeContinuing
  // Linked answers
  case answerKept, flowUsesPortionReference, continueAnswer, resumeAnswer
  case answerGoesWithQuestion, answerStorage, answerOffline, answerChanged, answerUnavailable
  case unsentAnswerWillBeErased
  // Earlier messages with a question
  case couldNotLoadEarlierMessages, seeOlderMessages, loadingEarlierMessagesShort
  // One conversation (Entrega 3)
  case notSent, emptyInvitation, emptyTry
  case suggestionMeal, suggestionWorkout, suggestionPhoto, suggestionQuestion
  case todayTitle, todayFoodLeft, todayFoodOver, todayProteinLeft, todayProteinDone
  case todayOpenSummary, todayUnavailable, proteinTargetReached
  case quickWhichMeal, quickHowMuch, quickOtherAmount, quickMoreOptions, quickSend
  case cardItems, cardOneItem, macroProtein, macroCarbs, macroFat
  case takePhotoOfPlate
  // Add or correct the same meal (C4)
  case addOrCorrectAdd, addOrCorrectCorrect, addOrCorrectConfirmTitle
  case addOrCorrectConfirmUndo, addOrCorrectConfirmUndoMany, addOrCorrectConfirmLog, addOrCorrectDelete, addOrCorrectOpenLog

  func text(english: Bool) -> String { english ? pair.en : pair.pt }

  // swiftlint:disable:next function_body_length cyclomatic_complexity
  private var pair: (pt: String, en: String) {
    switch self {
    case .notSent: ("Não enviou.", "Not sent.")
    case .emptyInvitation:
      ("Conte ao Flow o que você comeu ou como treinou. Ele registra e mostra como está o seu dia.",
       "Tell Flow what you ate or how you trained. It records it and shows how your day is going.")
    case .emptyTry: ("Experimente", "Try")
    case .suggestionMeal: ("No almoço comi arroz, feijão e frango", "For lunch I had rice, beans and chicken")
    case .suggestionWorkout: ("Fiz 40 min de musculação", "I did 40 min of weight training")
    case .suggestionPhoto: ("Mandar foto do prato", "Send a photo of my plate")
    case .suggestionQuestion: ("Quanto ainda posso comer hoje?", "How much can I still eat today?")
    case .todayTitle: ("Hoje", "Today")
    case .todayFoodLeft: ("restam para comida", "left for food")
    case .todayFoodOver: ("acima da meta de comida", "over the food target")
    case .todayProteinLeft: ("de proteína faltam", "of protein to go")
    case .todayProteinDone: ("meta de proteína batida", "protein target reached")
    case .todayOpenSummary: ("Abrir o resumo do dia", "Open the day summary")
    case .todayUnavailable: ("Resumo do dia indisponível agora", "Day summary unavailable now")
    case .proteinTargetReached: ("Você bateu a meta de proteína de hoje.", "You reached today's protein target.")
    case .quickWhichMeal: ("Qual refeição?", "Which meal?")
    case .quickHowMuch: ("Quanto?", "How much?")
    case .quickOtherAmount: ("Outra quantidade", "Another amount")
    case .quickMoreOptions: ("Mais opções", "More options")
    case .quickSend: ("Responder", "Reply")
    case .cardItems: ("alimentos", "items")
    case .cardOneItem: ("alimento", "item")
    case .macroProtein: ("Proteína", "Protein")
    case .macroCarbs: ("Carboidrato", "Carbs")
    case .macroFat: ("Gordura", "Fat")
    case .takePhotoOfPlate: ("Tirar foto do prato", "Take a photo of the plate")
    case .addOrCorrectAdd: ("Somar", "Add")
    case .addOrCorrectCorrect: ("Era correção", "It was a correction")
    case .addOrCorrectConfirmTitle: ("Apagar o que foi registrado antes?", "Delete what was logged before?")
    case .addOrCorrectConfirmUndo:
      ("O registro anterior desta refeição sai do dia e fica só este.",
       "The earlier entry of this meal leaves the day and only this one stays.")
    case .addOrCorrectConfirmUndoMany:
      ("Os registros anteriores desta refeição saem do dia e fica só este.",
       "The earlier entries of this meal leave the day and only this one stays.")
    case .addOrCorrectConfirmLog:
      ("O registro anterior já não pode ser desfeito por aqui. Abra o registro para apagar os itens.",
       "The earlier entry can no longer be undone here. Open the entry to delete its items.")
    case .addOrCorrectDelete: ("Apagar o anterior", "Delete the earlier one")
    case .addOrCorrectOpenLog: ("Abrir o registro", "Open the entry")
    case .backToConversation: ("Voltar à conversa", "Back to conversation")
    case .answerFlow: ("Responder ao Flow", "Answer Flow")
    case .writeAnotherMessage: ("Escrever outra mensagem", "Write another message")
    case .checkIfRecorded: ("Ver se já foi registrada", "Check if it was recorded")
    case .discard: ("Descartar", "Discard")
    case .cancel: ("Cancelar", "Cancel")
    case .tryAgain: ("Tentar novamente", "Try again")
    case .remove: ("Remover", "Remove")
    case .apply: ("Aplicar", "Apply")
    case .reviewSuggestion: ("Revisar sugestão", "Review suggestion")
    case .newMessage: ("Nova mensagem", "New message")
    case .assistantCaption: ("Assistente de IA do Performe", "Performe AI assistant")
    case .openingConversation: ("Abrindo conversa…", "Opening conversation…")
    case .discardUnsentTitle: ("Descartar mensagem não enviada?", "Discard unsent message?")
    case .discardUnsentMessage: ("Descartar mensagem não enviada", "Discard unsent message")
    case .discardUnsentExplanation:
      (
        "Só dá para descartar uma mensagem que ainda não foi enviada.",
        "Only a message that was never sent can be discarded."
      )
    case .howMuchDidYouHave: ("Qual foi a quantidade?", "How much did you have?")
    case .questionChanged: ("Essa pergunta mudou.", "This question has changed.")
    case .retryOpenQuestion: ("Tentar abrir a pergunta novamente", "Retry loading the question")
    case .openingQuestion: ("Abrindo pergunta…", "Opening question…")
    case .listeningToAnswer: ("Ouvindo a resposta", "Listening to the answer")
    case .questionQuantity: ("Qual quantidade você consumiu?", "What quantity did you consume?")
    case .questionMealType: ("Qual foi a refeição?", "Which meal was this?")
    case .questionLabel:
      ("O rótulo nutricional precisa da sua revisão.", "The nutrition label needs your review.")
    case .questionGeneric: ("Esta mensagem precisa da sua revisão.", "This message needs your review.")
    case .reviewPendingAnswer: ("Ver a resposta que ficou pendente", "See the answer still pending")
    case .reviewAnotherPendingAnswer: ("Ver outra resposta pendente", "See another pending answer")
    case .answerHeld:
      (
        "Uma resposta sua ficou guardada para a conta e a refeição em que foi escrita.",
        "One of your answers is kept for the account and meal it was written for."
      )
    case .reviewPendingChange: ("Ver a alteração que ficou pendente", "See the change still pending")
    case .reviewAnotherPendingChange: ("Ver outra alteração pendente", "See another pending change")
    case .changeHeld:
      (
        "Uma alteração sua ficou guardada para a conta e a refeição em que foi feita.",
        "One of your changes is kept for the account and meal it was made for."
      )
    case .earlierChangeFound:
      ("Uma edição anterior foi encontrada no histórico.", "An earlier edit was found in history.")
    case .mealRecorded: ("Refeição registrada", "Meal recorded")
    case .activityRecorded: ("Atividade registrada", "Activity recorded")
    case .mealNotRecorded: ("Refeição não registrada", "Meal not recorded")
    case .messageNotRecorded: ("Mensagem não registrada", "Message not recorded")
    case .cannotAnswerHereYet:
      (
        "Ainda não dá para responder aqui. Sua mensagem está guardada e não registrou uma refeição.",
        "You can't answer here yet. Your message is saved and did not record a meal."
      )
    case .savedCannotAnswerYet:
      (
        "Sua mensagem está guardada. Ainda não dá para responder aqui.",
        "Your message is saved. You can't answer here yet."
      )
    case .loadEarlierMessages: ("Carregar mensagens anteriores", "Load earlier messages")
    case .loadingEarlierMessages: ("Carregando mensagens anteriores…", "Loading earlier messages…")
    case .historyUnavailable:
      (
        "Não consegui carregar o histórico agora. Suas mensagens pendentes continuam guardadas.",
        "Couldn't load the history right now. Your pending messages are still saved."
      )
    case .restoreConversation: ("Retomar conversa", "Restore conversation")
    case .retryHistory: ("Tentar carregar histórico novamente", "Retry history")
    case .checkRecord: ("Conferir registro", "Check the record")
    case .awaitingConfirmation: ("Aguardando confirmação", "Awaiting confirmation")
    case .messageWithAttachment: ("Mensagem com anexo", "Message with attachment")
    case .messageAttachment: ("Anexo da mensagem", "Message attachment")
    case .mealAttachment: ("Anexo da refeição", "Meal attachment")
    case .sendMessage: ("Enviar mensagem", "Send message")
    case .resendSameMessage: ("Reenviar a mesma mensagem", "Resend the same message")
    case .messageNeedsAttention:
      ("Uma mensagem sua precisa da sua atenção.", "One of your messages needs your attention.")
    case .storedOfflineNeedsConnection:
      (
        "Mensagem guardada neste aparelho. Conecte-se à internet para continuar.",
        "Message saved on this device. Connect to the internet to continue."
      )
    case .pendingNotRecorded:
      (
        "Esta mensagem não foi registrada. Falta alguma informação.",
        "This message was not recorded. Some information is missing."
      )
    case .pendingKept:
      (
        "Esta mensagem ficou guardada e não será enviada de novo.",
        "This message is kept and won't be sent again."
      )
    case .storedNotSentYet:
      ("Guardada neste aparelho; ainda não enviada.", "Saved on this device; not sent yet.")
    case .notConfirmedYet:
      (
        "Ainda não foi confirmada. Confira se foi registrada.",
        "Not confirmed yet. Check if it was recorded."
      )
    case .editSaved:
      (
        "Uma edição da refeição foi salva. Consulte os dados atuais.",
        "A meal edit was saved. See current meal details."
      )
    case .editUndone: ("Uma edição da refeição foi desfeita.", "A meal edit was undone.")
    case .registrationUndone: ("O registro da refeição foi desfeito.", "The meal registration was undone.")
    case .placementSaved: ("Refeição atualizada.", "Meal updated.")
    case .placementUndone: ("A alteração da refeição foi desfeita.", "The meal change was undone.")
    case .itemRemoved: ("Um alimento saiu da refeição.", "A food was removed from the meal.")
    case .itemRemoveUndone: ("O alimento voltou para a refeição.", "The food is back in the meal.")
    case .failureOffline: ("Não consegui acessar o Flow agora.", "I couldn’t reach Flow right now.")
    case .failureStorageDraft:
      (
        "Não consegui guardar a mensagem. Seu texto continua no campo de mensagem.",
        "Couldn't save the message. Your text is still in the message field."
      )
    case .failureStorageUpdate:
      (
        "Não consegui atualizar a mensagem. Confira se foi registrada.",
        "Couldn't update the message. Check if it was recorded."
      )
    case .failureInvalidMessage: ("Revise a mensagem antes de enviar.", "Review the message before sending.")
    case .failureCheckBeforeRetry:
      (
        "Confira se a mensagem foi registrada antes de tentar de novo.",
        "Check if the message was recorded before trying again."
      )
    case .failureWaitBeforeSending:
      (
        "Aguarde um pouco antes de enviar outra mensagem.",
        "Please wait a moment before sending another message."
      )
    case .failureSessionChanged:
      ("A sessão foi alterada. Atualize antes de continuar.", "The session changed. Update before continuing.")
    case .failureUnavailable:
      (
        "O Flow está indisponível no momento. Tente atualizar novamente.",
        "Flow is unavailable right now. Try updating again."
      )
    case .messageToFlow: ("Mensagem ao Flow", "Message to Flow")
    case .sendMessageAccessibility: ("Enviar mensagem", "Send message")
    case .attachPhotoOrAudio: ("Anexar foto ou áudio", "Attach photo or audio")
    case .attachmentsUnavailable: ("Anexos indisponíveis", "Attachments unavailable")
    case .takePhoto: ("Tirar foto", "Take photo")
    case .photoLibrary: ("Galeria", "Photo library")
    case .chooseAudio: ("Selecionar áudio", "Choose audio")
    case .recordAudio: ("Gravar áudio", "Record audio")
    case .swipeToCancel: ("Deslize para cancelar", "Swipe left to cancel")
    case .audioAttached: ("Áudio anexado", "Audio attached")
    case .photoAttached: ("Foto anexada", "Photo attached")
    case .attachmentNotSent: ("Este anexo não será enviado.", "This attachment will not be sent.")
    case .discardKeptAttachment: ("Descartar anexo guardado", "Discard saved attachment")
    case .checkMessage: ("Ver mensagem", "Check message")
    case .discardUnsentShort: ("Descartar não enviado", "Discard unsent")
    case .meal: ("Refeição", "Meal")
    case .noMealHint: ("Sem indicação de refeição", "No meal hint")
    case .mealOptional: ("Refeição (opcional)", "Meal (optional)")
    case .mealNotSelected: ("Refeição não selecionada", "Meal not selected")
    case .messageSaved: ("Mensagem guardada", "Message saved")
    case .messageLockedExplanation:
      (
        "Esta mensagem fica como está. Para mudar, descarte-a se ela ainda não foi enviada.",
        "This message stays as it is. To change it, discard it if it was never sent."
      )
    case .attachmentWithoutCaption: ("Anexo sem legenda", "Attachment without a caption")
    case .tellFlowWhatYouAte: ("Conte ao Flow o que você comeu…", "Tell Flow what you ate…")
    case .tellFlowWhatYouDid: ("Conte ao Flow o que você fez…", "Tell Flow what you did…")
    case .continueWithMessage: ("Continuar com a mensagem", "Continue with the message")
    case .sendMeal: ("Enviar refeição", "Send meal")
    case .attachToFlow: ("Anexar ao Flow", "Attach to Flow")
    case .attachToMeal: ("Anexar à refeição", "Attach to a meal")
    case .captureExplanation:
      (
        "Revise sua mensagem e envie quando estiver pronta. Só dá para registrar uma mensagem clara, com as informações necessárias.",
        "Review your message and send when ready. Only a clear message with enough information can be recorded."
      )
    case .earlierMessagesToReview: ("Mensagens anteriores para revisar", "Earlier messages to review")
    case .someMessagesKept:
      (
        "Algumas mensagens ficaram guardadas para a conta e o dia em que foram escritas.",
        "Some messages are kept for the account and day they were written."
      )
    case .offlineMessageKept:
      (
        "Mensagem guardada neste aparelho. Conecte-se à internet para ver se foi registrada.",
        "Message saved on this device. Connect to the internet to see if it was recorded."
      )
    case .resumeAnalysis: ("Retomar análise", "Resume analysis")
    case .send: ("Enviar", "Send")
    case .removeFromQueue: ("Remover pendência", "Remove from queue")
    case .retrySameMessage: ("Tentar de novo", "Try again")
    case .dayClosed:
      (
        "O diário desse dia está fechado. Este envio não foi registrado.",
        "The diary for this day is closed. This message was not recorded."
      )
    case .attachmentAnalysisFailed:
      (
        "Não consegui analisar este anexo. Você pode mandar outro ou me contar por texto.",
        "I couldn't analyze this attachment. You can send another one or tell me in a message."
      )
    case .attachmentReceivedPending:
      ("Anexo recebido. O registro ainda está pendente.", "Attachment received. No entry has been recorded yet.")
    case .storedAndNotSent: ("Guardada e ainda não enviada.", "Saved and not sent yet.")
    case .notSureItArrived:
      (
        "Não sei se a mensagem chegou. Confira se foi registrada.",
        "Not sure the message arrived. Check if it was recorded."
      )
    case .checkingIfItArrived:
      ("Conferindo se a mensagem chegou…", "Checking whether the message arrived…")
    case .tellMeMore:
      ("Pode me contar um pouco mais sobre essa mensagem?", "Tell me a little more about this message.")
    case .resumeMessage: ("Retomar mensagem", "Resume message")
    case .preparingReply: ("O Flow está preparando uma resposta.", "Flow is preparing a reply.")
    case .writingComment: ("Escrevendo um comentário…", "Writing a comment…")
    case .didNotRecordAnything:
      ("Esta mensagem não registrou refeição nem atividade.", "This message did not record a meal or activity.")
    case .needsAnswer:
      (
        "O Flow precisa de uma resposta. Nenhum registro foi confirmado.",
        "Flow needs an answer. No registration was confirmed."
      )
    case .messageKeptNotConfirmed:
      (
        "Sua mensagem está guardada. O registro ainda não foi confirmado.",
        "Your message is saved. The record is not confirmed yet."
      )
    case .noRecordFound: ("Não encontrei registro para esta mensagem.", "No record was found for this message.")
    case .waitingRecordConfirmation:
      ("Aguardando a confirmação do registro.", "Waiting for the record to be confirmed.")
    case .expenditureUnavailable: ("Gasto estimado indisponível", "Estimated expenditure unavailable")
    case .neutralOffline: ("Sem conexão. Sua mensagem está guardada.", "No connection. Your message is saved.")
    case .neutralStorage:
      (
        "O espaço do aparelho está cheio ou indisponível. Seu texto continua aqui.",
        "The device storage is full or unavailable. Your text is still here."
      )
    case .neutralChanged:
      (
        "A conta ou o dia mudou. Esta mensagem não será enviada de novo.",
        "The account or day changed. This message won't be sent again."
      )
    case .neutralWait: ("Aguarde um pouco antes de conferir de novo.", "Please wait a moment before checking again.")
    case .neutralInvalid:
      ("Escreva uma mensagem de até 2.000 caracteres.", "Write a message of up to 2,000 characters.")
    case .neutralCheckBeforeContinuing:
      (
        "Confira se a mensagem foi registrada antes de continuar.",
        "Check if the message was recorded before continuing."
      )
    case .neutralUnavailable:
      ("Não consegui confirmar agora. Sua mensagem está guardada.", "I couldn't confirm it now. Your message is saved.")
    case .stageSending: ("Enviando…", "Sending…")
    case .stageSendingPhoto: ("Enviando foto…", "Sending photo…")
    case .stageReadingPhoto: ("Lendo a foto…", "Reading the photo…")
    case .stageSendingAudio: ("Enviando áudio…", "Sending audio…")
    case .stageReadingAudio: ("Ouvindo o áudio…", "Listening to the audio…")
    case .stageAnalyzing: ("Flow está analisando…", "Flow is analyzing…")
    case .patienceShort: ("Ainda analisando, só mais um pouco…", "Still analyzing, just a little longer…")
    case .patienceLong:
      (
        "Está demorando mais que o normal. Sua mensagem está guardada e não se perde.",
        "This is taking longer than usual. Your message is saved and won't be lost."
      )
    case .asItWasRecorded: ("Como foi registrada", "As it was recorded")
    case .changedAfterRecording: ("Alterada depois do registro", "Changed after it was recorded")
    case .changeKept: ("Alteração guardada", "Change saved on this device")
    case .undoChange: ("Desfazer a alteração", "Undo the change")
    case .undoRecord: ("Desfazer o registro", "Undo the record")
    case .usePreviousUnit: ("Usar a unidade de antes", "Use the previous unit")
    case .quantityKeptInGrams:
      (
        "Quantidade mantida em gramas, pela referência do alimento.",
        "Quantity kept in grams using the food reference."
      )
    case .continueChange: ("Continuar a alteração", "Continue the change")
    case .editOffline: ("Sem conexão. Sua alteração está guardada.", "No connection. Your change is saved.")
    case .editStorage:
      (
        "Não consegui guardar a alteração neste aparelho. Ela continua aqui na tela.",
        "Couldn't save the change on this device. It's still here on screen."
      )
    case .editChanged:
      (
        "A refeição ou a conta mudou. Sua alteração está guardada para revisar.",
        "The meal or account changed. Your change is kept for review."
      )
    case .editCheckBeforeContinuing:
      (
        "Confira se a alteração foi salva antes de continuar.",
        "Check if the change was saved before continuing."
      )
    case .answerKept: ("Resposta guardada", "Answer saved")
    case .flowUsesPortionReference:
      ("O Flow vai usar a porção de referência do alimento.", "Flow will use the food's reference portion.")
    case .continueAnswer: ("Continuar a resposta", "Continue the answer")
    case .resumeAnswer: ("Retomar a resposta", "Resume the answer")
    case .answerGoesWithQuestion:
      (
        "Sua mensagem continua guardada. Esta resposta vai junto com a pergunta.",
        "Your message stays saved. This answer goes with its question."
      )
    case .answerStorage:
      ("Não consegui guardar a resposta. O que você escreveu continua aqui.", "Couldn't save the answer. What you wrote is still here.")
    case .answerOffline:
      (
        "Sem conexão. Quando a internet voltar, confira se a resposta foi registrada.",
        "No connection. When you're back online, check if the answer was recorded."
      )
    case .answerChanged: ("A refeição mudou. Sua resposta continua guardada.", "The meal changed. Your answer is still saved.")
    case .answerUnavailable:
      (
        "Não consegui confirmar agora. Sua resposta está guardada; confira se foi registrada.",
        "I couldn't confirm it now. Your answer is saved; check if it was recorded."
      )
    case .unsentAnswerWillBeErased:
      (
        "Esta resposta nunca foi enviada. Ela será apagada deste aparelho.",
        "This answer was never sent. It will be erased from this device."
      )
    case .couldNotLoadEarlierMessages:
      ("Não consegui carregar as mensagens anteriores agora.", "Couldn't load earlier messages right now.")
    case .seeOlderMessages: ("Ver mensagens mais antigas", "See older messages")
    case .loadingEarlierMessagesShort: ("Carregando mensagens anteriores", "Loading earlier messages")
    }
  }
}

extension FlowCopy {
  /// "Trocar pepperoni por calabresa?"
  static func swap(_ before: String, for after: String, english: Bool) -> String {
    english ? "Swap \(before) for \(after)?" : "Trocar \(before) por \(after)?"
  }

  static func estimatedExpenditure(_ kcal: Int, english: Bool) -> String {
    english ? "Estimated expenditure: \(kcal) kcal" : "Gasto estimado: \(kcal) kcal"
  }

  /// The meal kind as people read it ("Almoço"), never the server code.
  static func meal(_ type: ConversationMealCommand.MealType, english: Bool) -> String {
    BodyFlowDisplayFormat.meal(type.rawValue, english: english)
  }

  /// The stored workout type as a label ("musculacao" reads "Musculação").
  static func workout(_ stored: String, english: Bool) -> String {
    RegistrationCopy.workoutTypeTitle(
      stored: stored, language: english ? .englishUnitedStates : .portugueseBrazil)
  }

  /// "Musculação · 45 min"
  static func workout(_ stored: String, minutes: Int, english: Bool) -> String {
    "\(workout(stored, english: english)) · \(minutes) min"
  }

  /// A server day as "Hoje", "Ontem" or "seg., 7 dez"; nil when the value is
  /// not a valid day, so an ISO date or a code is never shown.
  static func day(_ iso: String, english: Bool, now: Date = Date()) -> String? {
    BodyFlowDisplayFormat.day(iso: iso, now: now, english: english)
  }

  /// "Registrada hoje" / "Registrada em seg., 7 dez" for a past record.
  static func recordedOn(_ iso: String, english: Bool, now: Date = Date()) -> String {
    guard let day = day(iso, english: english, now: now) else {
      return english ? "Recorded" : "Registrada"
    }
    let relative = ["Hoje", "Ontem", "Amanhã", "Today", "Yesterday", "Tomorrow"].contains(day)
    if english { return relative ? "Recorded \(day.lowercased())" : "Recorded on \(day)" }
    return relative ? "Registrada \(day.lowercased())" : "Registrada em \(day)"
  }

  /// "Mover esta refeição para ontem"
  static func moveMeal(to iso: String, english: Bool, now: Date = Date()) -> String {
    let day = day(iso, english: english, now: now) ?? (english ? "another day" : "outro dia")
    let relative = ["Hoje", "Ontem", "Amanhã", "Today", "Yesterday", "Tomorrow"].contains(day)
    let shown = relative ? day.lowercased() : day
    return english ? "Move this meal to \(shown)" : "Mover esta refeição para \(shown)"
  }

  /// The waiting line under the bubble: the current step, then patience at
  /// 8 s and 30 s. Never a frozen "waiting" line.
  static func sendStage(_ stage: FlowSendStage, elapsed: Duration, english: Bool) -> String {
    if elapsed >= FlowSendStage.longPatience { return patienceLong.text(english: english) }
    if elapsed >= FlowSendStage.shortPatience, stage == .analyzing || stage == .readingPhoto || stage == .readingAudio {
      return patienceShort.text(english: english)
    }
    switch stage {
    case .sending: return stageSending.text(english: english)
    case .sendingPhoto: return stageSendingPhoto.text(english: english)
    case .readingPhoto: return stageReadingPhoto.text(english: english)
    case .sendingAudio: return stageSendingAudio.text(english: english)
    case .readingAudio: return stageReadingAudio.text(english: english)
    case .analyzing: return stageAnalyzing.text(english: english)
    }
  }
}

/// The step a send is in, as the person sees it. Only presentation: it never
/// decides a retry, a write or what is recorded.
enum FlowSendStage: Equatable, Sendable {
  case sending, sendingPhoto, readingPhoto, sendingAudio, readingAudio, analyzing

  static let shortPatience: Duration = .seconds(8)
  static let longPatience: Duration = .seconds(30)

  /// 0 → 1 position of the step in the bar under the bubble.
  var progress: Double {
    switch self {
    case .sending: 0.15
    case .sendingPhoto, .sendingAudio: 0.25
    case .readingPhoto, .readingAudio: 0.55
    case .analyzing: 0.8
    }
  }

  /// The same upload and reading steps, named for what was attached: an audio
  /// file is sent and listened to, never "photo".
  func naming(audio: Bool) -> FlowSendStage {
    guard audio else { return self }
    switch self {
    case .sendingPhoto: return .sendingAudio
    case .readingPhoto: return .readingAudio
    default: return self
    }
  }
}
