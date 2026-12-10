import Foundation

/// C4 (paridade com o WhatsApp, W5). Twin of `chatRecordCorrectionEdit` in
/// packages/agent/src/chat-record-correction.ts: among TODAY's meals (only the
/// one of `mealType`, when the phrase named it), the item whose name starts
/// with a word of `from` and contains all of them, plural or not ("salame"
/// finds "salame fatiado"; "queijo" does not find "pão de queijo"). It must
/// be exactly ONE item with grams; otherwise nothing (no button, only the
/// pencil). Applying swaps only that record and keeps its quantity.
enum ConversationChatCorrection {
  struct Candidate: Sendable, Equatable {
    let commandID: UUID
    let itemID: UUID
    let foodName: String
    let quantityG: Double?
    let mealType: ConversationMealCommand.MealType?
  }
  struct Edit: Sendable, Equatable {
    let commandID: UUID
    let itemID: UUID
    let before: String
    let to: String
    let quantityG: Double
  }

  static func fold(_ text: String) -> String {
    text.folding(options: [.diacriticInsensitive], locale: nil).lowercased()
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  static func words(_ text: String) -> [String] {
    let stop: Set<String> = ["de", "do", "da", "dos", "das", "com", "e"]
    return fold(text)
      .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
      .map(String.init)
      .filter { !$0.isEmpty && !stop.contains($0) }
      .map { $0.count > 3 && $0.hasSuffix("s") ? String($0.dropLast()) : $0 }
  }

  static func edit(
    _ candidates: [Candidate], correction: ConversationCorrectionProposal
  ) -> Edit? {
    let wanted = words(correction.from)
    guard !wanted.isEmpty else { return nil }
    let found = candidates.filter { item in
      guard correction.mealType == nil || item.mealType == correction.mealType else {
        return false
      }
      let name = words(item.foodName)
      guard let head = name.first else { return false }
      let have = Set(name)
      return wanted.contains(head) && wanted.allSatisfy { have.contains($0) }
    }
    guard found.count == 1, let item = found.first, let grams = item.quantityG, grams > 0 else {
      return nil
    }
    return .init(
      commandID: item.commandID, itemID: item.itemID, before: item.foodName,
      to: correction.to, quantityG: grams)
  }
}
