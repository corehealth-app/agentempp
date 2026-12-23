import Foundation
import Testing

@testable import BodyFlow

@Suite("The Flow conversation speaks plain words")
struct FlowCopyTests {
  /// Protocol words of the code that the person should never read.
  static let forbidden = ["original", "relato", "factual", "protegid"]
  private static func hasISODay(_ text: String) -> Bool {
    text.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil
  }

  private static func technicalWord(in text: String) -> String? {
    let lower = text.lowercased()
    return forbidden.first { lower.contains($0) }
  }

  private func day(_ iso: String) throws -> Date {
    try #require(BodyFlowDisplayFormat.day(fromISO: iso))
  }

  @Test(arguments: [false, true])
  func everyLineIsPlainInBothLanguages(english: Bool) {
    for line in FlowCopy.allCases {
      let text = line.text(english: english)
      #expect(!text.trimmingCharacters(in: .whitespaces).isEmpty, "\(line)")
      #expect(Self.technicalWord(in: text) == nil, "\(line): \(text)")
      #expect(!Self.hasISODay(text), "\(line): \(text)")
    }
  }

  @Test func portugueseAndEnglishAreDifferentLinesNotCopies() {
    let same = FlowCopy.allCases.filter {
      $0.text(english: false) == $0.text(english: true) && $0 != .meal
    }
    #expect(same.isEmpty, "\(same)")
  }

  @Test func formattedLinesNeverShowADateCodeOrTechnicalWord() throws {
    let now = try day("2026-12-09")
    let samples: [String] = [
      FlowCopy.recordedOn("2026-12-09", english: false, now: now),
      FlowCopy.recordedOn("2026-12-08", english: false, now: now),
      FlowCopy.recordedOn("2026-12-07", english: false, now: now),
      FlowCopy.recordedOn("2026-12-07", english: true, now: now),
      FlowCopy.recordedOn("não é dia", english: false, now: now),
      FlowCopy.moveMeal(to: "2026-12-08", english: false, now: now),
      FlowCopy.moveMeal(to: "2026-12-05", english: true, now: now),
      FlowCopy.moveMeal(to: "x", english: false, now: now),
      FlowCopy.swap("pepperoni", for: "calabresa", english: false),
      FlowCopy.estimatedExpenditure(154, english: false),
      FlowCopy.workout("musculacao", minutes: 45, english: false),
    ]
    for text in samples {
      #expect(Self.technicalWord(in: text) == nil, "\(text)")
      #expect(!Self.hasISODay(text), "\(text)")
    }
    #expect(FlowCopy.recordedOn("2026-12-09", english: false, now: now) == "Registrada hoje")
    #expect(FlowCopy.recordedOn("2026-12-08", english: false, now: now) == "Registrada ontem")
    #expect(FlowCopy.recordedOn("2026-12-08", english: true, now: now) == "Recorded yesterday")
    #expect(FlowCopy.recordedOn("2026-12-07", english: false, now: now).hasPrefix("Registrada em "))
    #expect(FlowCopy.recordedOn("2026-02-30", english: false, now: now) == "Registrada")
    #expect(FlowCopy.moveMeal(to: "2026-12-08", english: false, now: now) == "Mover esta refeição para ontem")
    #expect(FlowCopy.day("2026-12-09", english: false, now: now) == "Hoje")
    #expect(FlowCopy.day("20261209", english: false, now: now) == nil)
  }

  @Test func mealAndWorkoutNamesAreReadableNotServerCodes() {
    #expect(FlowCopy.meal(.cafe, english: false) == "Café da manhã")
    #expect(FlowCopy.meal(.almoco, english: false) == "Almoço")
    #expect(FlowCopy.meal(.outro, english: false) == "Outra refeição")
    #expect(FlowCopy.meal(.jantar, english: true) == "Dinner")
    for type in ConversationMealCommand.MealType.allCases {
      #expect(FlowCopy.meal(type, english: false) != type.rawValue)
    }
    #expect(FlowCopy.workout("musculacao", english: false) == "Musculação")
    #expect(FlowCopy.workout("musculacao", minutes: 45, english: false) == "Musculação · 45 min")
  }

  @Test func theWaitingLineMovesThroughStagesAndPatience() {
    #expect(FlowCopy.sendStage(.sending, elapsed: .zero, english: false) == "Enviando…")
    #expect(FlowCopy.sendStage(.sendingPhoto, elapsed: .seconds(2), english: false) == "Enviando foto…")
    #expect(FlowCopy.sendStage(.readingPhoto, elapsed: .seconds(3), english: false) == "Lendo a foto…")
    #expect(FlowCopy.sendStage(.analyzing, elapsed: .seconds(1), english: false) == "Flow está analisando…")
    #expect(
      FlowCopy.sendStage(.analyzing, elapsed: .seconds(8), english: false)
        == FlowCopy.patienceShort.text(english: false))
    // A slow upload keeps saying what it is doing until the long patience line.
    #expect(FlowCopy.sendStage(.sendingPhoto, elapsed: .seconds(9), english: false) == "Enviando foto…")
    for stage in [FlowSendStage.sending, .sendingPhoto, .readingPhoto, .analyzing] {
      #expect(
        FlowCopy.sendStage(stage, elapsed: .seconds(30), english: false)
          == FlowCopy.patienceLong.text(english: false))
    }
    #expect(FlowSendStage.sending.progress < FlowSendStage.readingPhoto.progress)
    #expect(FlowSendStage.readingPhoto.progress < FlowSendStage.analyzing.progress)
  }

  /// QA do build 116 (23/12): um arquivo de áudio mostrava "Enviando foto…" e
  /// "Lendo a foto…" enquanto esperava.
  @Test func anAudioFileIsNeverCalledAPhotoWhileWaiting() {
    #expect(FlowSendStage.sendingPhoto.naming(audio: true) == .sendingAudio)
    #expect(FlowSendStage.readingPhoto.naming(audio: true) == .readingAudio)
    #expect(FlowSendStage.analyzing.naming(audio: true) == .analyzing)
    #expect(FlowSendStage.readingPhoto.naming(audio: false) == .readingPhoto)
    #expect(FlowCopy.sendStage(.sendingAudio, elapsed: .seconds(1), english: false) == "Enviando áudio…")
    #expect(FlowCopy.sendStage(.readingAudio, elapsed: .seconds(2), english: false) == "Ouvindo o áudio…")
    #expect(
      FlowCopy.sendStage(.readingAudio, elapsed: .seconds(8), english: false)
        == FlowCopy.patienceShort.text(english: false))
    for stage in [FlowSendStage.sendingAudio, .readingAudio] {
      #expect(!FlowCopy.sendStage(stage, elapsed: .seconds(1), english: false).contains("foto"))
    }
  }

  /// Every sentence literal in the conversation screens. Accessibility
  /// identifiers and protocol keys have no spaces and are not shown, so they
  /// are not read here.
  @Test func noConversationScreenShowsATechnicalWord() throws {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("BodyFlow/Features/FlowChat")
    let files = try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "swift" }
    #expect(files.count > 20)
    let literal = try Regex(#""((?:[^"\\\n]|\\.)*)""#)
    var found: [String] = []
    for file in files {
      let source = try String(contentsOf: file, encoding: .utf8)
      for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
        for match in String(line).matches(of: literal) {
          let text = String(match.output[0].substring ?? "")
          guard text.contains(" ") else { continue }
          if let word = Self.technicalWord(in: text) {
            found.append("\(file.lastPathComponent): \(word) — \(text)")
          }
        }
      }
    }
    #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
  }
}
