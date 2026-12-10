import Foundation

/// Representation selection only. Neither the header nor decoder metadata is
/// authentication, current clinical permission, a receipt or a write grant.
/// No shipped runtime factory selects this dormant port.
enum ConversationFeedbackPresentationSelection: String, Sendable, Equatable {
  case v2 = "2"
  /// C1: the three Flow bubbles (record, day card, comment).
  case v3 = "3"
  static let header = "X-Conversation-Feedback-Presentation"
  private static let key = CodingUserInfoKey(
    rawValue: "conversation.feedback.presentation.selection")!

  static func selected(from decoder: any Decoder) -> Self? {
    guard let raw = decoder.userInfo[key] as? String else { return nil }
    return Self(rawValue: raw)
  }
  static func decoder(selection: Self?) -> JSONDecoder {
    let decoder = JSONDecoder()
    if let selection { decoder.userInfo[key] = selection.rawValue }
    return decoder
  }
  /// Only a matching frozen request and exact response echo select a wrapper.
  /// A server without the bubbles answers "3" with "2": the app reads v2.
  static func negotiated(request: Self?, echo: String?) -> Self? {
    guard let request, let echo else { return nil }
    if echo == request.rawValue { return request }
    return request == .v3 && echo == Self.v2.rawValue ? .v2 : nil
  }
}
