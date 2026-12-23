import SwiftUI

/// The app's SF Symbol vocabulary: one glyph per meaning, so the same idea
/// (error, waiting, refresh, chat, library…) never drifts between screens.
/// Screens reference the meaning; the raw name lives here only.
enum BodyFlowSymbol: String, CaseIterable, Sendable {
    // Navigation and actions
    case flow = "bubble.left.and.text.bubble.right"
    case library = "books.vertical"
    case history = "clock.arrow.circlepath"
    case refresh = "arrow.clockwise"
    case list = "list.bullet"
    case chevron = "chevron.right"
    /// Returns to the previous step (the sign-up's command at the top).
    case back = "chevron.backward"
    case send = "arrow.up"
    /// Places a suggestion in a text field without sending it.
    case fillField = "arrow.up.left"
    case add = "plus"
    case stop = "stop.fill"
    case summary = "doc.text.magnifyingglass"
    case compose = "text.alignleft"
    case photo = "photo"
    case audio = "waveform"
    case camera = "camera"
    case microphone = "mic"
    case importFile = "square.and.arrow.down"
    case remove = "trash"

    // Status
    case info = "info.circle"
    case warning = "exclamationmark.triangle"
    case error = "exclamationmark.circle"
    case success = "checkmark.circle"
    case clock = "clock"
    case snoozed = "clock.badge"
    case skipped = "forward.circle"
    case empty = "tray"
    case unavailable = "nosign"
    case offline = "wifi.slash"

    // Today domains
    case energy = "bolt.heart"
    case protein = "leaf"
    case carbs = "circle.grid.2x2"
    case fat = "drop.halffull"
    case hydration = "drop"
    case meals = "fork.knife"
    case workouts = "figure.run"
    case routine = "checklist"
    case attention = "bell.badge"
    case block = "circle.hexagongrid"
    case calendar = "calendar"
    case protocolDocument = "doc.text"
    case netBalance = "plusminus"

    // Progress and achievements
    case xp = "sparkles"
    case level = "rosette"
    case streak = "flame"
    case longestStreak = "trophy"
    case completedBlocks = "checkmark.seal"
    case deficit = "arrow.down.circle"
    case medal = "medal.fill"
    case weight = "scalemass"
    case trends = "chart.xyaxis.line"
    case bodyComposition = "figure"

    // Plan (design of 22/12)
    case trainingPlan = "dumbbell"
    case trainingType = "figure.strengthtraining.traditional"
    case planNote = "quote.opening"

    // Flow's styles and leaving the account (design of 22/12)
    case personaFocus = "scope"
    case personaImpulse = "bolt.fill"
    case personaZen = "heart"
    case signOut = "rectangle.portrait.and.arrow.right"

    // Profile, library and selection
    case person = "person.crop.circle"
    case preferences = "slider.horizontal.3"
    case reminders = "bell"
    case subscription = "creditcard"
    case categoryFilter = "line.3.horizontal.decrease.circle"
    case picker = "chevron.up.chevron.down"
    case save = "bookmark"
    case saved = "bookmark.fill"
    case unsave = "bookmark.slash"
    case article = "book.closed"
    case selected = "checkmark.circle.fill"
    case unselected = "circle"
    case close = "xmark"
    case confirm = "checkmark"

    // Consent / checkbox selection (distinct from the radio-style
    // selected/unselected pair: a document action is checked, not chosen
    // from a set of alternatives)
    case checkboxOn = "checkmark.square.fill"
    case checkboxOff = "square"

    // Appearance (light/dark) control
    case appearanceSchedule = "circle.lefthalf.filled"
    case appearanceSystem = "iphone"
    case appearanceLight = "sun.max"
    case appearanceDark = "moon"

    // Auth / onboarding assurance copy
    case privacy = "lock.shield"
    /// The control of a password field: show what was typed / hide it.
    case showPassword = "eye"
    case hidePassword = "eye.slash"

    // Navigation without the "Mais" menu (Entrega 4)
    /// The day summary opened from Flow.
    case daySummary = "chart.pie"
    /// The plans now listed inside Profile.
    case plans = "list.clipboard"
    /// The earlier (read-only) conversation, now under Journey.
    case earlierConversations = "bubble.left.and.bubble.right"
    case height = "ruler"
    case goal = "target"
    case reevaluation = "calendar.badge.clock"
    case previous = "chevron.left"
    case dayClosed = "lock"

    /// The plan's details share the clipboard of the plans list (same glyph,
    /// one raw value).
    static let planDetails: BodyFlowSymbol = .plans

    var systemName: String { rawValue }
}

extension Image {
    init(symbol: BodyFlowSymbol) {
        self.init(systemName: symbol.systemName)
    }
}

extension Label where Title == Text, Icon == Image {
    /// Localized title, exactly like SwiftUI's own `Label(_:systemImage:)`:
    /// a string literal here is a localization key.
    init(_ titleKey: LocalizedStringKey, symbol: BodyFlowSymbol) {
        self.init(titleKey, systemImage: symbol.systemName)
    }

    /// Already-resolved runtime text (a value, or a string the screen has
    /// localized itself). Spelled out so a localization key can never reach
    /// this overload and render as its own raw key.
    init(verbatim title: String, symbol: BodyFlowSymbol) {
        self.init {
            Text(verbatim: title)
        } icon: {
            Image(symbol: symbol)
        }
    }
}
