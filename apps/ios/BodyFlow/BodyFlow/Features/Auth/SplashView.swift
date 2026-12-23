import SwiftUI

/// The first frame after the static launch screen is that screen (the mark
/// at the same place and size, so the handoff is seamless); then the symbol
/// assembles in color piece by piece and its spark twinkles while the
/// session is restored (design of 22/12, `PerformeSplashMark`), the name
/// rises in, three dots wait under it, and the mark finally travels to the
/// brand action of the tab bar (`performeBrandContinuity`). A short tip
/// replaces the loading line only when the wait is long enough to need one.
/// Reduce Motion, Low Power and a hot device keep everything still.
@MainActor
struct SplashView: View {
    @Environment(\.locale) private var locale
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion
    @Environment(\.bodyFlowVisualPolicy) private var visualPolicy
    @State private var entered = false
    @State private var breathing = false
    @State private var showsLoadingText = false
    /// Which tip is on screen; starts at a random one, as in the design.
    @State private var tipIndex = Int.random(in: 0..<SplashTips.count)
    /// The mesh starts flat (identical to the launch screen) and drifts
    /// into its colors once, over `meshDuration`; then it is still.
    @State private var meshLive = false
    var loadingLabel: String? = nil
    nonisolated static let meshDuration: TimeInterval = 1.5

    /// Shown only after this wait: a fast restore never reads "Carregando".
    nonisolated static let loadingTextDelay: Duration = .milliseconds(1200)
    /// The breath is a slow 3% swell around the launch-screen size, for a
    /// few cycles only: a restore that takes longer shows the loading line
    /// and a still mark, never an endless animation.
    nonisolated static let breathScale: CGFloat = 1.03
    nonisolated static let breathCycles = 3
    nonisolated static let breathDuration: TimeInterval = 1.6
    /// A tip stays this long before the next one.
    nonisolated static let tipInterval: Duration = .milliseconds(3200)

    var body: some View {
        GeometryReader { geometry in
            ViewThatFits(in: .vertical) {
                // Match the static launch center whenever the whole content
                // fits. The hidden reservation is never allowed to fill a
                // short viewport with an empty first frame.
                VStack(spacing: BodyFlowSpacing.lg) {
                    status(reservesOnly: true).hidden().accessibilityHidden(true)
                    mark
                    status(reservesOnly: false)
                }
                .padding(BodyFlowSpacing.xl)
                .fixedSize(horizontal: false, vertical: true)

                ScrollView {
                    VStack(spacing: BodyFlowSpacing.lg) {
                        mark
                        status(reservesOnly: false)
                    }
                    .padding(BodyFlowSpacing.xl)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        .background { meshBackground.ignoresSafeArea() }
        .foregroundStyle(BodyFlowColor.color(.onHero))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(loadingText)
        .accessibilityIdentifier("screen.splash")
        .onAppear {
            withAnimation(BodyFlowMotion.animation(.brand, reduceMotion: motionReduced)) {
                entered = true
            }
        }
        .task {
            // The breath starts once the mark has settled and ends after a
            // few cycles, back at the launch-screen size.
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled, !motionReduced else { return }
            withAnimation(
                .easeInOut(duration: Self.breathDuration)
                    .repeatCount(Self.breathCycles * 2 - 1, autoreverses: true)
            ) {
                breathing = true
            }
            try? await Task.sleep(for: .seconds(Self.breathDuration * Double(Self.breathCycles * 2 - 1)))
            guard !Task.isCancelled else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { breathing = false }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, !motionReduced else { return }
            withAnimation(.easeInOut(duration: Self.meshDuration)) { meshLive = true }
        }
        .task {
            guard loadingLabel == nil else { return }
            try? await Task.sleep(for: Self.loadingTextDelay)
            guard !Task.isCancelled else { return }
            withAnimation(BodyFlowMotion.animation(.content, reduceMotion: motionReduced)) {
                showsLoadingText = true
            }
            // The tips turn while the wait lasts; a still screen keeps one.
            guard !motionReduced else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.tipInterval)
                guard !Task.isCancelled else { return }
                withAnimation(BodyFlowMotion.animation(.content, reduceMotion: motionReduced)) {
                    tipIndex += 1
                }
            }
        }
    }

    private var motionReduced: Bool { reduceMotion || !visualPolicy.allowsMotion }

    /// Nine control points; only the colors animate, from the flat hero
    /// teal to a soft sweep toward the brand aqua at the top-left.
    private var meshBackground: some View {
        let base = BodyFlowColor.color(.heroBackground)
        let end = BodyFlowColor.color(.heroGradientEnd)
        let glow = BodyFlowColor.color(.brandPrimary)
        let colors: [Color] = meshLive
            ? [glow, end, base, end, base, base, base, base, end]
            : Array(repeating: base, count: 9)
        return MeshGradient(
            width: 3, height: 3,
            points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.45, 0.55], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ],
            colors: colors
        )
    }

    private var mark: some View {
        PerformeSplashMark()
            .frame(width: 112, height: 112)
            .scaleEffect(breathing && !motionReduced ? Self.breathScale : 1)
            .performeBrandContinuity(source: true)
            .accessibilityHidden(true)
    }

    private var loadingText: String {
        loadingLabel ?? PremiumPresentationCopy.string(
            "splash.loading", locale: locale, fallback: "Carregando"
        )
    }

    /// "Performe AI" with "AI" in the brand aqua, read as one name.
    private var productName: Text {
        let name = BrandIdentity.productName
        guard name.hasSuffix(" AI") else { return Text(verbatim: name) }
        return Text(verbatim: String(name.dropLast(2)))
            + Text(verbatim: "AI").foregroundStyle(BodyFlowColor.color(.brandSecondary))
    }

    /// The line under the dots: the caller's label at once (a long
    /// restore), otherwise a tip once the wait passes `loadingTextDelay`.
    private var waitingText: String {
        loadingLabel ?? SplashTips.tip(at: tipIndex, language: BodyFlowPresentationLanguage.resolve(locale))
    }

    private func status(reservesOnly: Bool) -> some View {
        VStack(spacing: BodyFlowSpacing.sm) {
            productName
                .font(.system(.title, design: .rounded).weight(.heavy))
                .opacity(reservesOnly || entered || motionReduced ? 1 : 0)
                // The name rises into place as it fades in.
                .offset(y: reservesOnly || entered || motionReduced ? 0 : BodyFlowSpacing.sm)
                .accessibilityIdentifier(reservesOnly ? "" : "brand.product-name")
            // The mirrored reservation above the mark only keeps the space:
            // one set of dots.
            Group {
                if reservesOnly {
                    Color.clear
                } else {
                    BodyFlowTypingDots(role: .onHero)
                        .opacity(entered || motionReduced ? 1 : 0)
                }
            }
            .frame(
                width: BodyFlowTypingDotsMetrics.size.width,
                height: BodyFlowTypingDotsMetrics.size.height
            )
            .padding(.top, BodyFlowSpacing.md)
            .accessibilityHidden(true)
            // Two lines are always reserved so the mark never jumps when a
            // tip appears or a longer one replaces it.
            ZStack {
                Text(verbatim: "\n").hidden()
                Text(verbatim: waitingText)
                    .id(loadingLabel == nil ? tipIndex : -1)
                    .transition(.opacity)
                    .foregroundStyle(
                        loadingLabel == nil
                            ? BodyFlowColor.color(.heroSupporting)
                            : BodyFlowColor.color(.onHero)
                    )
            }
            .frame(maxWidth: 290)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(reservesOnly ? 0 : (loadingLabel != nil || showsLoadingText ? 1 : 0))
            .accessibilityHidden(reservesOnly || (loadingLabel == nil && !showsLoadingText))
        }
        .font(.subheadline)
        .multilineTextAlignment(.center)
    }
}

/// Short tips shown while the session is restored (design of 22/12).
enum SplashTips {
    static let count = 4

    static func tip(at index: Int, language: SupportedAppLanguage) -> String {
        let english = language == .englishUnitedStates
        switch ((index % count) + count) % count {
        case 0: return english
            ? "Tip: a photo of your plate is enough for Flow to understand the meal."
            : "Dica: uma foto do prato já basta para o Flow entender a refeição."
        case 1: return english
            ? "Streak: one log a day keeps your flame alive."
            : "Sequência: um registro por dia mantém sua chama acesa."
        case 2: return english
            ? "Missions: workout and protein on target earn XP."
            : "Missões: treino e proteína na meta rendem XP."
        default: return english
            ? "Tip: you can send Flow a voice message. It understands."
            : "Dica: pode mandar áudio para o Flow. Ele entende."
        }
    }
}

#Preview("Splash") { SplashView() }
