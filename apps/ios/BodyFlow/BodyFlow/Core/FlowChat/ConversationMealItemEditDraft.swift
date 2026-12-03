import Foundation

/// Local name/quantity working copy for one current item. It creates no
/// operation UUID, version, lease, calories, registration or acknowledgement.
/// Conversion stays tied to the reference the person actually typed against.
struct ConversationMealItemEditDraft: Sendable {
  let recordID: UUID
  var foodName: String
  private let originalName: String
  private let originalReference: MealQuantityValue
  private let addsPhotoItem: Bool
  private var quantityEntry = MealQuantityEntry()

  init(_ item: ConversationMealGroupSnapshot.Item) {
    recordID = item.id
    foodName = item.foodName
    originalName = item.foodName
    addsPhotoItem = false
    let grams = item.quantityG.flatMap { try? editDecimal($0) }
    originalReference = MealQuantityValue(
      grams: grams, metadata: item.quantityDisplay, name: item.foodName)
  }

  init(photoQuestion: ConversationMealGroupSnapshot.PhotoQuestion, anchorID: UUID) {
    recordID = anchorID
    foodName = photoQuestion.needsCheeseType || photoQuestion.needsSteakPreparation
      ? "" : photoQuestion.name
    originalName = photoQuestion.name
    addsPhotoItem = true
    originalReference = photoQuestion.estimate
  }

  /// A rename cannot carry a milk density or whey scoop to a different food.
  /// Existing authored input is converted with its ORIGINAL reference, then
  /// shown in grams; it is never re-read as a different unit or erased.
  var referenceChanged: Bool {
    guard let reference = originalReference.metadata else { return false }
    if addsPhotoItem { return MealQuantityDisplay.photoVolumeReference(for: foodName) != reference }
    return reference.validated(for: foodName) == nil
  }
  private var displaysReference: Bool {
    originalReference.usesReference && !quantityEntry.displaysGrams && !referenceChanged
  }
  var quantityUnit: String { displaysReference ? originalReference.unit : "g" }
  var usesEstimatedReference: Bool { displaysReference }
  var usesPhotoEstimate: Bool {
    addsPhotoItem && originalReference.canonicalGrams != nil && quantityEntry.text == nil
  }

  func quantityText(language: SupportedAppLanguage) -> String {
    let grams = quantityEntry.grams(originalReference, language: language)
    if let text = quantityEntry.text {
      if grams == nil || quantityEntry.typedUsingReference == displaysReference { return text }
    }
    return originalReference.presenting(grams: grams, inGrams: !displaysReference)
      .displayText(language: language)
  }
  mutating func setQuantityText(
    _ text: String, language: SupportedAppLanguage, explicitlyAuthored: Bool = false
  ) {
    // SwiftUI may echo a formatted conversion. Preserve the unrounded source
    // and unit of authorship until the person actually changes that text.
    guard explicitlyAuthored || text != quantityText(language: language) else { return }
    quantityEntry.setText(text, usesReference: displaysReference)
  }
  mutating func setPhotoVoiceQuantity(
    _ quantity: FlowVoiceMealAnswer.Quantity, language: SupportedAppLanguage
  ) throws {
    let amount: Decimal
    let usesVolume: Bool
    switch quantity.unit {
    case "g", "kg":
      amount = quantity.amount * (quantity.unit == "kg" ? 1_000 : 1)
      usesVolume = false
    case "mL", "L":
      guard originalReference.isVolume, !referenceChanged else { throw MealCaptureFailure.invalidInput }
      amount = quantity.amount * (quantity.unit == "L" ? 1_000 : 1)
      usesVolume = true
    default: throw MealCaptureFailure.invalidInput
    }
    let reference = originalReference.presenting(grams: nil, inGrams: !usesVolume)
    let text = MealProposalNumberParser.format(amount, language: language)
    guard reference.grams(from: text, language: language) != nil else {
      throw MealCaptureFailure.invalidInput
    }
    quantityEntry.setText(text, usesReference: usesVolume)
  }
  func canToggleQuantityUnit(language: SupportedAppLanguage) -> Bool {
    !referenceChanged && quantityEntry.canToggle(originalReference, language: language)
  }
  mutating func toggleQuantityUnit(language: SupportedAppLanguage) {
    guard canToggleQuantityUnit(language: language) else { return }
    quantityEntry.toggle(originalReference, language: language)
  }
  func hasChanges(language: SupportedAppLanguage) -> Bool {
    usesPhotoEstimate || editECMATrim(foodName) != originalName
      || quantityEntry.grams(originalReference, language: language)
        != originalReference.canonicalGrams
  }
  var needsSteakPreparation: Bool { addsPhotoItem && originalName == "bife bovino" }

  func request(language: SupportedAppLanguage) -> ConversationMealEditOperation.Item? {
    if needsSteakPreparation,
      !ConversationMealGroupSnapshot.PhotoQuestion.SteakPreparation.allCases.contains(where: {
        $0.foodName == foodName
      }) { return nil }
    guard let grams = quantityEntry.grams(originalReference, language: language) else { return nil }
    let basis: ConversationMealEditOperation.Item.QuantityBasis? =
      usesPhotoEstimate ? .visualEstimate : quantityEntry.text == nil
      ? nil : (quantityEntry.typedUsingReference ? .portionReference : .stated)
    // Only the captured photo question can supply a visual quantity basis.
    return try? ConversationMealEditOperation.Item(
      foodName: editECMATrim(foodName), quantityG: grams, quantityBasis: basis)
  }
}
