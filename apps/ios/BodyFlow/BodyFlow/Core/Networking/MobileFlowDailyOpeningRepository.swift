import Foundation

/// C5 (paridade com o WhatsApp): o bom dia do Flow, montado pelo servidor a
/// partir do dia de ontem já fechado. É o primeiro balão do Flow no dia.
/// Opcional: qualquer falha ou `null` simplesmente não mostra o balão.
struct FlowDailyOpening: Codable, Equatable, Sendable {
  static let schema = "conversation.daily-opening.v1"

  let localDate: String
  let text: String

  enum CodingKeys: String, CodingKey {
    case schema, text
    case localDate = "local_date"
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(Self.schema, forKey: .schema)
    try container.encode(localDate, forKey: .localDate)
    try container.encode(text, forKey: .text)
  }

  /// The device's civil date, to place the bubble before today's messages.
  static func deviceToday(_ now: Date = Date()) -> String { civilDate(now) }
  static func civilDate(_ date: Date, timeZone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let day = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
  }
  /// The device civil date of an RFC 3339 message time, or nil if unreadable.
  static func civilDate(rfc3339 value: String) -> String? {
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    guard let date = fractional.date(from: value) ?? plain.date(from: value) else { return nil }
    return civilDate(date)
  }

  init(localDate: String, text: String) {
    self.localDate = localDate
    self.text = text
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    guard try container.decode(String.self, forKey: .schema) == Self.schema else {
      throw DecodingError.dataCorruptedError(
        forKey: .schema, in: container, debugDescription: "unknown daily opening schema")
    }
    let localDate = try container.decode(String.self, forKey: .localDate)
    let text = try container.decode(String.self, forKey: .text)
    guard localDate.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 2_000
    else {
      throw DecodingError.dataCorruptedError(
        forKey: .text, in: container, debugDescription: "invalid daily opening")
    }
    self.localDate = localDate
    self.text = text
  }
}

protocol FlowDailyOpeningProviding: Sendable {
  func dailyOpening() async throws -> FlowDailyOpening?
}

struct MobileFlowDailyOpeningRepository: FlowDailyOpeningProviding {
  private struct Payload: Codable, Sendable {
    let dailyOpening: FlowDailyOpening?
    enum CodingKeys: String, CodingKey { case dailyOpening = "daily_opening" }
  }

  let transport: any MobileAPIEnvelopeExecuting

  func dailyOpening() async throws -> FlowDailyOpening? {
    let response: MobileResponse<Payload> = try await transport.executeCapability {
      try MobileAPIRequest(method: .get, path: "/api/mobile/v1/conversation/daily-opening")
    }
    return response.data.dailyOpening
  }
}
