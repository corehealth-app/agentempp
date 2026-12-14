import Foundation

/// Only the comment of one registration whose card is already on screen. It
/// says nothing about the meal, the day or any saved effect.
struct ConversationRegistrationCommentSnapshot: Decodable, Equatable, Sendable {
  /// `fixed`: the reviewed text that came with the card is the final one.
  /// `restricted`: the current guidance hides comments; the history decides.
  enum Status: Equatable, Sendable { case available(String), fixed, pending, restricted }

  let authUserID: UUID
  let ownerID: UUID
  let epoch: UUID
  let observedAt: String
  let registrationID: String
  let kind: String
  let status: Status

  private enum CodingKeys: String, CodingKey {
    case schema, epoch, kind, status, text
    case authUserID = "auth_user_id"
    case ownerID = "owner_id"
    case observedAt = "observed_at"
    case registrationID = "registration_id"
  }
  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    authUserID = try values.decode(UUID.self, forKey: .authUserID)
    ownerID = try values.decode(UUID.self, forKey: .ownerID)
    epoch = try values.decode(UUID.self, forKey: .epoch)
    observedAt = try values.decode(String.self, forKey: .observedAt)
    registrationID = try values.decode(String.self, forKey: .registrationID)
    kind = try values.decode(String.self, forKey: .kind)
    let text = try values.decodeIfPresent(String.self, forKey: .text)
    switch (try values.decode(String.self, forKey: .status), text) {
    case ("available", let text?)
    where !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && text.unicodeScalars.count <= 700:
      status = .available(text)
    case ("fixed", nil): status = .fixed
    case ("pending", nil): status = .pending
    case ("restricted", nil): status = .restricted
    default:
      throw DecodingError.dataCorruptedError(
        forKey: .status, in: values, debugDescription: "Unknown comment status")
    }
    guard try values.decode(String.self, forKey: .schema) == "conversation.registration-comment.v1"
    else {
      throw DecodingError.dataCorruptedError(
        forKey: .schema, in: values, debugDescription: "Unknown comment schema")
    }
  }
}
