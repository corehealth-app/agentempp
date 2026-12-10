import SwiftUI

/// How the conversation answers the finger: the keyboard leaves as soon as
/// the person scrolls, and a new registration plays one success haptic and
/// one short burst. Only a factual saved event of this session advances
/// `savedEffectRevision`; history reads, refreshes and account changes never
/// do, so nothing celebrates on its own or twice.
enum FlowConversationFeel {
  /// Scrolling the transcript dismisses the keyboard at once (the composer's
  /// own clearance follows the keyboard notifications).
  static let keyboardDismissal: ScrollDismissesKeyboardMode = .immediately

  /// Success only when the revision moved forward to a new registration.
  static func result(revision: UInt64) -> BodyFlowHaptics.Result? {
    revision > 0 ? .success : nil
  }

  /// The burst takes the colour of what was recorded: calories for a meal,
  /// training for an activity.
  static func celebration(
    revision: UInt64, latest: FlowNeutralIntakeFactualAcknowledgement?
  ) -> BodyFlowDomain? {
    guard revision > 0 else { return nil }
    switch latest {
    case .workout: return .exercise
    case .meal, nil: return .energy
    }
  }
}
