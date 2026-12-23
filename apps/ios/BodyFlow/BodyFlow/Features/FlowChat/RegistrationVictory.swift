import Foundation

/// O momento de vitória logo depois de um registro confirmado na conversa do
/// Flow (design de 22/12, `registro-vitoria.html`). Só mostra o que a própria
/// confirmação traz: o tipo da refeição, o treino com a duração e o gasto
/// estimado do recibo, os mililitros ou os quilos salvos. Nada é calculado
/// aqui, e nada fala de XP ou de sequência (só o fechamento do dia credita).
struct RegistrationVictory: Equatable, Sendable, Identifiable {
  enum Kind: String, Equatable, Sendable, CaseIterable {
    case meal, workout, water, weight

    var domain: BodyFlowDomain {
      switch self {
      case .meal: .energy
      case .workout: .exercise
      case .water: .hydration
      case .weight: .progress
      }
    }

    var symbol: BodyFlowSymbol {
      switch self {
      case .meal: .meals
      case .workout: .workouts
      case .water: .hydration
      case .weight: .weight
      }
    }

    func headline(english: Bool) -> String {
      switch self {
      case .meal: english ? "Meal logged!" : "Refeição registrada!"
      case .workout: english ? "Workout logged!" : "Treino registrado!"
      case .water: english ? "Water logged!" : "Água registrada!"
      case .weight: english ? "Weight logged!" : "Peso registrado!"
      }
    }
  }

  /// A chave da confirmação; a mesma confirmação nunca comemora duas vezes.
  let id: String
  let kind: Kind
  /// A linha pequena acima do título ("Almoço", "+250 ml").
  let kicker: String
  /// O título do registro no cartão ("Almoço", "Musculação · 47 min").
  let itemTitle: String
  /// O valor à direita do registro ("+250 ml", "82,4 kg", "≈ 280 kcal").
  let value: String?
  /// Uma frase fixa de regra (o treino não libera comida).
  let note: String?

  func headline(english: Bool) -> String { kind.headline(english: english) }

  // MARK: Conteúdo a partir da confirmação

  /// Refeição confirmada pelo servidor. O recibo não traz calorias nem
  /// proteína; o tipo da refeição é o que ele tem.
  static func meal(
    commandID: UUID, mealType: ConversationMealCommand.MealType?, english: Bool
  ) -> Self {
    let name = mealType.map { mealName($0, english: english) }
      ?? (english ? "Meal" : "Refeição")
    return .init(
      id: key(.meal, commandID), kind: .meal, kicker: name, itemTitle: name, value: nil, note: nil)
  }

  /// Treino confirmado: o tipo (traduzido, nunca o código), a duração e o
  /// gasto estimado do recibo, quando ele existe.
  static func workout(
    commandID: UUID, workoutType: String, durationMin: Int, estimatedKcal: Int?,
    language: SupportedAppLanguage
  ) -> Self {
    let english = language == .englishUnitedStates
    let type = RegistrationCopy.workoutTypeTitle(stored: workoutType, language: language)
    let duration = "\(durationMin) min"
    return .init(
      id: key(.workout, commandID), kind: .workout, kicker: type,
      itemTitle: type.isEmpty ? duration : "\(type) · \(duration)",
      value: estimatedKcal.map { "≈ \($0) kcal" },
      note: english
        ? "Your workout speeds up your block, but it does not increase how much you can eat."
        : "O treino acelera o seu bloco, mas não aumenta o quanto você pode comer.")
  }

  /// Água ou peso salvos pelo cartão da conversa (estado `saved`).
  static func measurement(
    intakeID: UUID, value: FlowMeasurementProposal.Value, english: Bool
  ) -> Self {
    let shown = value.display(english: english)
    switch value {
    case .hydration:
      return .init(
        id: key(.water, intakeID), kind: .water, kicker: "+" + shown,
        itemTitle: english ? "Water" : "Água", value: "+" + shown, note: nil)
    case .weight:
      return .init(
        id: key(.weight, intakeID), kind: .weight,
        kicker: english ? "Weigh-in saved" : "Pesagem registrada",
        itemTitle: english ? "Today's weight" : "Peso de hoje", value: shown, note: nil)
    }
  }

  /// Refeição e treino usam o comando confirmado; água e peso, o relato que
  /// gerou o cartão. A mesma refeição vinda por caminhos diferentes da
  /// conversa tem a mesma chave.
  static func key(_ kind: Kind, _ id: UUID) -> String {
    switch kind {
    case .meal: "meal:" + id.uuidString.lowercased()
    case .workout: "workout:" + id.uuidString.lowercased()
    case .water, .weight: "measurement:" + id.uuidString.lowercased()
    }
  }

  private static func mealName(_ value: ConversationMealCommand.MealType, english: Bool) -> String {
    switch value {
    case .cafe: english ? "Breakfast" : "Café da manhã"
    case .almoco: english ? "Lunch" : "Almoço"
    case .lanche: english ? "Snack" : "Lanche"
    case .jantar: english ? "Dinner" : "Jantar"
    case .ceia: english ? "Supper" : "Ceia"
    case .outro: english ? "Meal" : "Refeição"
    }
  }
}

/// Quem já comemorou. Uma vitória aparece uma vez por confirmação: o que já
/// estava na conversa quando ela abriu (histórico, retomada, voltar à tela)
/// é absorvido em silêncio, e o que já comemorou nunca volta.
struct RegistrationVictoryLedger: Equatable, Sendable {
  private(set) var seen: Set<String>
  /// Só depois de a conversa abrir e retomar o que tinha.
  private(set) var isArmed = false

  init(seen: Set<String> = []) { self.seen = seen }

  /// A conversa terminou de abrir: o que está na tela agora não comemora.
  mutating func arm(current: [RegistrationVictory]) {
    absorb(current)
    isArmed = true
  }

  /// A vitória a mostrar entre as confirmações visíveis: a mais recente que
  /// ainda não comemorou. Todas as visíveis passam a contar como vistas.
  /// Antes de armar, nada comemora.
  mutating func admit(_ candidates: [RegistrationVictory]) -> RegistrationVictory? {
    guard isArmed else {
      absorb(candidates)
      return nil
    }
    let fresh = candidates.last { !seen.contains($0.id) }
    absorb(candidates)
    return fresh
  }

  private mutating func absorb(_ candidates: [RegistrationVictory]) {
    seen.formUnion(candidates.map(\.id))
  }
}

/// As chaves que já comemoraram, guardadas no aparelho para que uma
/// confirmação republicada depois de reabrir o app não comemore de novo.
/// Só chaves opacas (tipo e UUID), nunca conteúdo do registro.
struct RegistrationVictorySeenStore: Sendable {
  static let defaultsKey = "flow.registration-victory.seen.v1"
  static let limit = 200
  let defaultsSuite: String?

  init(defaultsSuite: String? = nil) { self.defaultsSuite = defaultsSuite }

  private var defaults: UserDefaults {
    defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
  }

  func load() -> Set<String> {
    Set(defaults.stringArray(forKey: Self.defaultsKey) ?? [])
  }

  /// Junta as novas chaves às guardadas, mantendo só as mais recentes.
  func record(_ keys: [String]) {
    guard !keys.isEmpty else { return }
    var kept = defaults.stringArray(forKey: Self.defaultsKey) ?? []
    for key in keys where !kept.contains(key) { kept.append(key) }
    if kept.count > Self.limit { kept.removeFirst(kept.count - Self.limit) }
    defaults.set(kept, forKey: Self.defaultsKey)
  }
}
