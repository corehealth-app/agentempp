import Foundation
import Testing

@testable import BodyFlow

/// C4 — "Adiciono ou corrijo?". The same seven cases as the server golden
/// packages/agent/src/__golden__/audit-12-09-meal-add-or-correct.test.ts
/// (P07-092, 18/05: the salada and then the real lunch at 12h37).
///
/// > RC P07-092 — the print does not say when the salada was logged; like
/// > the server golden, the test uses 12h15.
@Suite("Add or correct the same meal (C4, P07-092)")
struct ConversationMealAddOrCorrectTests {
  typealias Rule = ConversationMealAddOrCorrect

  static let now = Rule.instant("2026-05-18T12:37:00-03:00").map(Date.init(timeIntervalSince1970:))!
  static let salada = Rule.Item(
    id: "a1b2c3d4-0000-4000-8000-000000000001", foodName: "salada", mealType: "almoco",
    loggedAt: "2026-05-18T12:15:00-03:00")
  static let cafe = Rule.Item(
    id: "a1b2c3d4-0000-4000-8000-000000000002", foodName: "leite com whey", mealType: "cafe",
    loggedAt: "2026-05-18T07:40:00-03:00")

  static func item(_ base: Rule.Item, id: String? = nil, name: String? = nil,
    meal: String?? = nil, at: String? = nil) -> Rule.Item
  {
    .init(
      id: id ?? base.id, foodName: name ?? base.foodName,
      mealType: meal ?? base.mealType, loggedAt: at ?? base.loggedAt)
  }

  static func iso(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
  }

  @Test("o almoço de verdade depois da salada: pergunta, e Corrigir apaga só a salada")
  func realLunchAfterSalad() throws {
    let question = try #require(
      Rule.question(todayItems: [Self.cafe, Self.salada], draftMealType: "almoco", now: Self.now))
    #expect(question == .init(
      mealType: .almoco,
      text: "Você já registrou um almoço há pouco (salada). Este é mais um almoço ou corrige o que registrei antes? Corrigir apaga salada e fica só este.",
      addLabel: "Adicionar", correctLabel: "Corrigir",
      correctRemoves: [Self.salada.id], earlierNames: ["salada"]))
    // Sem o estrangeirismo do print ("Heads up").
    #expect(question.text.range(of: "heads up", options: .caseInsensitive) == nil)
  }

  @Test("vários itens da mesma refeição: todos vão para Corrigir")
  func severalItems() {
    let tomate = Self.item(Self.salada, id: "a1b2c3d4-0000-4000-8000-000000000003", name: "tomate")
    let question = Rule.question(
      todayItems: [Self.salada, tomate], draftMealType: "almoco", now: Self.now)
    #expect(question?.text.contains("(salada e tomate)") == true)
    #expect(question?.correctRemoves == [Self.salada.id, tomate.id])
  }

  @Test("outra refeição, sem tipo ou outro: não pergunta")
  func otherMealOrNoType() {
    #expect(Rule.question(todayItems: [Self.cafe, Self.salada], draftMealType: "jantar", now: Self.now) == nil)
    #expect(Rule.question(todayItems: [Self.salada], draftMealType: nil, now: Self.now) == nil)
    #expect(Rule.question(
      todayItems: [Self.item(Self.salada, meal: "outro")], draftMealType: "outro", now: Self.now) == nil)
  }

  @Test("a janela é de 2 horas: mais antigo não entra; no limite, entra")
  func twoHourWindow() {
    func at(_ seconds: TimeInterval) -> String { Self.iso(Self.now.addingTimeInterval(-seconds)) }
    #expect(Rule.question(
      todayItems: [Self.item(Self.salada, at: at(Rule.window + 0.001))],
      draftMealType: "almoco", now: Self.now) == nil)
    #expect(Rule.question(
      todayItems: [Self.item(Self.salada, at: at(Rule.window))],
      draftMealType: "almoco", now: Self.now) != nil)
    // Registrado "no futuro" (relógio adiantado) não entra.
    #expect(Rule.question(
      todayItems: [Self.item(Self.salada, at: at(-60))], draftMealType: "almoco", now: Self.now) == nil)
    #expect(Rule.question(
      todayItems: [Self.item(Self.salada, at: "ontem")], draftMealType: "almoco", now: Self.now) == nil)
  }

  @Test("o almoço antigo fora da janela fica de fora do Corrigir")
  func oldLunchStaysOut() {
    let cedo = Self.item(
      Self.salada, id: "a1b2c3d4-0000-4000-8000-000000000004", at: "2026-05-18T10:00:00-03:00")
    #expect(Rule.question(
      todayItems: [cedo, Self.salada], draftMealType: "almoco", now: Self.now)?.correctRemoves
      == [Self.salada.id])
  }

  @Test("mais de 30 itens: não pergunta (o apagar vai de 1 a 30)")
  func moreThanThirty() {
    let many = (0..<31).map {
      Self.item(Self.salada, id: String(format: "a1b2c3d4-0000-4000-8000-%012d", $0))
    }
    #expect(Rule.question(todayItems: many, draftMealType: "almoco", now: Self.now) == nil)
    #expect(Rule.question(
      todayItems: Array(many.prefix(30)), draftMealType: "almoco", now: Self.now)?.correctRemoves.count
      == 30)
  }

  @Test("ceia no feminino e inglês")
  func feminineAndEnglish() {
    let ceia = Self.item(Self.salada, name: "iogurte", meal: "ceia")
    #expect(Rule.question(todayItems: [ceia], draftMealType: "ceia", now: Self.now)?.text
      == "Você já registrou uma ceia há pouco (iogurte). Este é mais uma ceia ou corrige a que registrei antes? Corrigir apaga iogurte e fica só este.")
    let english = Rule.question(
      todayItems: [Self.salada], draftMealType: "almoco", now: Self.now, english: true)
    #expect(english?.text
      == "You logged a lunch a little while ago (salada). Is this one more lunch, or does it correct what I logged? Correct removes salada and keeps only this one.")
    #expect(english?.addLabel == "Add" && english?.correctLabel == "Correct")
  }

  @Test("a date with Z and fractional seconds is the same instant as with an offset")
  func instants() {
    #expect(Rule.instant("2026-05-18T15:15:00.000000Z") == Rule.instant("2026-05-18T12:15:00-03:00"))
    #expect(Rule.instant("2026-05-18") == nil)
  }
}
