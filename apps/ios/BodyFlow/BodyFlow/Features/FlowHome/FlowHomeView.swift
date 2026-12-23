import SwiftUI

/// A home do Flow, raiz da aba do meio (design de 22/12, `flow-home.html`).
/// Cada toque abre a conversa do Flow já começada na ação escolhida
/// (`AppRoute.flowConversation`). "Seu dia" lê só o Hoje que o app já carrega.
@MainActor
struct FlowHomeView: View {
    let today: TodayViewModel
    let invalidationCenter: FeatureInvalidationCenter
    /// Leva ao Hoje ("Ver o Hoje").
    let selectedTab: Binding<AppTab>
    /// A aba que mostra esta home quando ela é um destino empilhado (menu
    /// "Mais" do layout de 4 abas): a conversa abre nessa mesma pilha e a
    /// barra de navegação fica, com o voltar. `nil` na aba do meio.
    var secondaryHost: AppTab? = nil
    @Environment(AppRouter.self) private var router
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion
    @State private var greeting = FlowHomeGreeting.current()

    private var language: SupportedAppLanguage { BodyFlowPresentationLanguage.resolve(locale) }
    private var english: Bool { language == .englishUnitedStates }
    private var stacksTiles: Bool { dynamicTypeSize > .xLarge }

    var body: some View {
        ZStack {
            BodyFlowColor.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
                    header
                    hero.bodyFlowArrival(index: 0)
                    dayCard.bodyFlowArrival(index: 1)
                    quickSection.bodyFlowArrival(index: 2)
                    resumeRow.bodyFlowArrival(index: 3)
                    notice
                }
                .padding(.horizontal, BodyFlowSpacing.md)
                .padding(.vertical, BodyFlowSpacing.xs)
                .containerRelativeFrame(.horizontal)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AppTab.register.rootAccessibilityIdentifier)
        .navigationTitle(Text(verbatim: "Flow"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(secondaryHost == nil ? .hidden : .visible, for: .navigationBar)
        .task(id: invalidationCenter.revision(for: .today)) {
            // O mesmo leitor do Hoje; uma revisão já lida não é lida de novo.
            await today.load(revision: invalidationCenter.revision(for: .today))
        }
        .onAppear { greeting = FlowHomeGreeting.current() }
    }

    private func open(_ action: FlowHomeAction) {
        if let secondaryHost {
            router.open(.flowConversation(action), from: secondaryHost)
        } else {
            router.navigate(to: .flowConversation(action), in: .register)
        }
    }

    // MARK: Cabeçalho

    private var header: some View {
        HStack(spacing: BodyFlowSpacing.sm) {
            FlowHomeAvatar(diameter: 36)
            Text(verbatim: "Flow")
                .font(BodyFlowTypography.screenTitle)
                .foregroundStyle(BodyFlowColor.primaryText)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: BodyFlowSpacing.sm)
            Button { open(.resume) } label: {
                Image(symbol: .clock)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(BodyFlowColor.color(.brandPrimary))
                    .frame(width: BodyFlowSpacing.minimumTapTarget, height: BodyFlowSpacing.minimumTapTarget)
                    .background(BodyFlowColor.color(.surfaceElevated), in: Circle())
                    .shadow(color: .black.opacity(BodyFlowElevation.heroOpacity),
                            radius: BodyFlowElevation.heroBlur, y: BodyFlowElevation.heroY)
            }
            .buttonStyle(.bodyFlowRow)
            .accessibilityLabel(english ? "Open conversation" : "Abrir conversa")
            .accessibilityIdentifier("flow.home.header.conversation")
        }
        .padding(.top, BodyFlowSpacing.xxs)
    }

    // MARK: Cartão principal

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                Text(verbatim: greeting.text(english: english))
                    .font(BodyFlowTypography.headline)
                    .foregroundStyle(BodyFlowColor.color(.onHero))
                Text(verbatim: english ? "Tell me by photo, audio or text." : "Me conta por foto, áudio ou texto.")
                    .font(.subheadline)
                    .foregroundStyle(BodyFlowColor.color(.heroSupporting))
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("flow.home.greeting")

            fieldButton.padding(.top, BodyFlowSpacing.sm)
            modes.padding(.top, BodyFlowSpacing.sm)

            Label {
                Text(verbatim: english
                    ? "Flow logs what it understood, and you can adjust it later"
                    : "O Flow registra o que entendeu e você pode ajustar depois")
            } icon: {
                Image(symbol: .confirm)
            }
            .font(BodyFlowTypography.caption)
            .foregroundStyle(BodyFlowColor.color(.heroSupporting))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, BodyFlowSpacing.sm)
            .accessibilityIdentifier("flow.home.hero.notice")
        }
        .padding(BodyFlowSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { FlowHomeHeroBackground() }
        .clipShape(RoundedRectangle(cornerRadius: BodyFlowRadius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("flow.home.hero")
        // A dica do registro (aba do meio) aponta para o cartão principal.
        .guidedTourTarget(.mealCommand)
    }

    private var fieldButton: some View {
        Button { open(.text) } label: {
            HStack(spacing: BodyFlowSpacing.xs) {
                Text(verbatim: english ? "Tell Flow what you did…" : "Conte ao Flow o que você fez…")
                    .font(.subheadline)
                    .foregroundStyle(BodyFlowColor.color(.onHero).opacity(0.75))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(symbol: .microphone)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BodyFlowColor.color(.heroBackground))
                    .frame(width: 36, height: 36)
                    .background(BodyFlowColor.color(.brandSecondary), in: Circle())
                    .accessibilityHidden(true)
            }
            .padding(.leading, BodyFlowSpacing.md)
            .padding(.trailing, BodyFlowSpacing.xxs + 2)
            .padding(.vertical, BodyFlowSpacing.xxs + 1)
            .frame(minHeight: 46)
            .background(BodyFlowColor.color(.onHero).opacity(0.12), in: Capsule())
            .overlay { Capsule().strokeBorder(BodyFlowColor.color(.onHero).opacity(0.18), lineWidth: 1) }
            .contentShape(Capsule())
        }
        .buttonStyle(.bodyFlowRowAction)
        .accessibilityLabel(english ? "Tell Flow what you did" : "Conte ao Flow o que você fez")
        .accessibilityHint(english ? "Opens the conversation with the keyboard" : "Abre a conversa com o teclado")
        .accessibilityIdentifier("flow.home.field")
    }

    private struct ModeItem: Identifiable {
        let action: FlowHomeAction
        let symbol: BodyFlowSymbol
        let title: String
        var id: String { action.rawValue }
    }

    private var modes: some View {
        let items = [
            ModeItem(action: .photo, symbol: .camera, title: english ? "Photo" : "Foto"),
            ModeItem(action: .audio, symbol: .microphone, title: english ? "Audio" : "Áudio"),
            ModeItem(action: .text, symbol: .compose, title: english ? "Text" : "Texto"),
        ]
        return Group {
            if stacksTiles {
                VStack(spacing: BodyFlowSpacing.xs) {
                    ForEach(items) { item in modeButton(item.action, symbol: item.symbol, title: item.title, stacked: true) }
                }
            } else {
                HStack(spacing: BodyFlowSpacing.xs) {
                    ForEach(items) { item in modeButton(item.action, symbol: item.symbol, title: item.title, stacked: false) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func modeButton(_ action: FlowHomeAction, symbol: BodyFlowSymbol, title: String, stacked: Bool) -> some View {
        Button { open(action) } label: {
            Group {
                if stacked {
                    HStack(spacing: BodyFlowSpacing.sm) {
                        Image(symbol: symbol).font(BodyFlowTypography.headline).accessibilityHidden(true)
                        Text(verbatim: title).font(BodyFlowTypography.headline)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, BodyFlowSpacing.md)
                    .padding(.vertical, BodyFlowSpacing.sm)
                } else {
                    VStack(spacing: BodyFlowSpacing.xxs) {
                        // Altura fixa: câmera, microfone e texto têm alturas
                        // diferentes e os títulos ficariam desalinhados.
                        Image(symbol: symbol).font(.system(size: 20, weight: .medium))
                            .frame(height: 26).accessibilityHidden(true)
                        Text(verbatim: title).font(.subheadline.weight(.semibold))
                    }
                    .padding(.vertical, BodyFlowSpacing.xs)
                }
            }
            .foregroundStyle(BodyFlowColor.color(.brandPrimary))
            .frame(maxWidth: .infinity, minHeight: 58, maxHeight: .infinity)
            .background(BodyFlowColor.color(.surfaceElevated),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.bodyFlowRowAction)
        .accessibilityLabel(title)
        .accessibilityIdentifier("flow.home.mode.\(action.rawValue)")
    }

    // MARK: Seu dia

    private enum DayContent {
        case loading
        case rows(FlowHomeDayDescriptor, hydration: TodayHydrationDescriptor, workouts: Int)
        case empty
        case hidden
    }

    private var dayContent: DayContent {
        let presentation = today.state.presentation
        if let snapshot = presentation.value {
            let today = TodayPresentation(snapshot: snapshot, language: language)
            return .rows(FlowHomeDayDescriptor(presentation: today, language: language),
                         hydration: today.hydration, workouts: today.workouts.count)
        }
        switch today.state {
        case .idle, .loading: return .loading
        case .empty: return .empty
        default: return .hidden
        }
    }

    @ViewBuilder private var dayCard: some View {
        switch dayContent {
        case .hidden:
            EmptyView()
        case .loading:
            dayCardFrame { FlowHomeDaySkeleton() }
        case .empty:
            dayCardFrame {
                Text(verbatim: english ? "Nothing logged today yet." : "Nada registrado hoje ainda.")
                    .font(BodyFlowTypography.callout)
                    .foregroundStyle(BodyFlowColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, BodyFlowSpacing.sm)
                    .accessibilityIdentifier("flow.home.day.empty")
            }
        case let .rows(descriptor, _, _):
            dayCardFrame {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(descriptor.rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider().overlay(BodyFlowColor.color(.borderSubtle)) }
                        FlowHomeDayRowView(row: row) { open($0) }
                    }
                }
            }
        }
    }

    private func dayCardFrame<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        BodyFlowCard(surface: .elevated, padding: BodyFlowSpacing.md) {
            VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: english ? "Your day" : "Seu dia")
                        .font(BodyFlowTypography.sectionTitle)
                        .foregroundStyle(BodyFlowColor.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: BodyFlowSpacing.sm)
                    Button { selectedTab.wrappedValue = .today } label: {
                        HStack(spacing: 2) {
                            Text(verbatim: english ? "See Today" : "Ver o Hoje")
                            Image(symbol: .chevron).font(.caption.weight(.semibold)).accessibilityHidden(true)
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(BodyFlowColor.color(.brandPrimary))
                        .frame(minHeight: BodyFlowSpacing.minimumTapTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bodyFlowRow)
                    .accessibilityIdentifier("flow.home.day.today")
                }
                content()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("flow.home.day")
    }

    // MARK: Registro rápido

    private var quickSection: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
            Text(verbatim: english ? "Quick log" : "Registro rápido")
                .font(BodyFlowTypography.sectionTitle)
                .foregroundStyle(BodyFlowColor.primaryText)
                .accessibilityAddTraits(.isHeader)
            let tiles = quickTiles
            if stacksTiles {
                VStack(spacing: BodyFlowSpacing.sm) {
                    ForEach(tiles) { tile in quickTile(tile, stacked: true) }
                }
            } else {
                HStack(alignment: .top, spacing: BodyFlowSpacing.sm) {
                    ForEach(tiles) { tile in quickTile(tile, stacked: false) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private struct QuickTile: Identifiable {
        let action: FlowHomeAction
        let domain: BodyFlowDomain
        let title: String
        let detail: String
        var id: String { action.rawValue }
    }

    private var quickTiles: [QuickTile] {
        var workoutsDone = 0
        var waterText: String?
        if case let .rows(_, hydration, workouts) = dayContent {
            workoutsDone = workouts
            waterText = TodayValueFormatter.milliliters(hydration.consumedML, language: language)
        }
        return [
            QuickTile(action: .workout, domain: .exercise, title: english ? "Workout" : "Treino",
                      detail: workoutsDone > 0
                        ? (english ? "Done today" : "Feito hoje")
                        : (english ? "Tell what you did" : "Conte o que fez")),
            QuickTile(action: .weight, domain: .progress, title: english ? "Weight" : "Peso",
                      detail: english ? "Log today's" : "Anote o de hoje"),
            QuickTile(action: .water, domain: .hydration, title: english ? "Hydration" : "Hidratação",
                      detail: waterText.map { english ? "\($0) today" : "\($0) hoje" }
                        ?? (english ? "Log a glass" : "Anote um copo")),
        ]
    }

    private func quickTile(_ tile: QuickTile, stacked: Bool) -> some View {
        Button { open(tile.action) } label: {
            Group {
                if stacked {
                    HStack(spacing: BodyFlowSpacing.sm) {
                        BodyFlowDomainGlyph(domain: tile.domain, diameter: 34)
                        tileTexts(tile)
                        Spacer(minLength: 0)
                    }
                } else {
                    VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
                        BodyFlowDomainGlyph(domain: tile.domain, diameter: 34)
                        tileTexts(tile)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .padding(BodyFlowSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: BodyFlowSpacing.minimumTapTarget, alignment: .leading)
            .background { FlowHomeTileBackground(cornerRadius: 18) }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.bodyFlowRowAction)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("flow.home.quick.\(tile.action.rawValue)")
    }

    private func tileTexts(_ tile: QuickTile) -> some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
            Text(verbatim: tile.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BodyFlowColor.primaryText)
            Text(verbatim: tile.detail)
                .font(BodyFlowTypography.caption)
                .foregroundStyle(BodyFlowColor.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Continuar conversa e aviso

    private var resumeRow: some View {
        Button { open(.resume) } label: {
            HStack(spacing: BodyFlowSpacing.sm) {
                Image(symbol: .flow)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BodyFlowColor.color(.brandPrimary))
                    .frame(width: 34, height: 34)
                    .background(BodyFlowColor.color(.brandPrimary).opacity(BodyFlowOpacity.glyphWash), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: english ? "Continue conversation" : "Continuar conversa")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BodyFlowColor.primaryText)
                    Text(verbatim: english ? "Open the conversation with Flow" : "Abrir a conversa com o Flow")
                        .font(.footnote)
                        .foregroundStyle(BodyFlowColor.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: BodyFlowSpacing.xs)
                Image(symbol: .chevron)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(BodyFlowColor.color(.textTertiary))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, BodyFlowSpacing.md)
            .padding(.vertical, BodyFlowSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: BodyFlowSpacing.minimumTapTarget, alignment: .leading)
            .background { FlowHomeTileBackground(cornerRadius: 18) }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.bodyFlowRowAction)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("flow.home.resume")
    }

    private var notice: some View {
        Label {
            Text(verbatim: english
                ? "Flow guides you based on your data, but does not replace a medical evaluation."
                : "O Flow orienta com base nos seus dados, mas não substitui avaliação médica.")
        } icon: {
            Image(symbol: .info)
        }
        .font(BodyFlowTypography.caption)
        .foregroundStyle(BodyFlowColor.color(.textTertiary))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, BodyFlowSpacing.xxs)
        .padding(.bottom, BodyFlowSpacing.md)
        .accessibilityIdentifier("flow.home.notice")
    }
}

/// O avatar do Flow: o símbolo da marca sobre o gradiente do herói.
struct FlowHomeAvatar: View {
    var diameter: CGFloat = 36

    var body: some View {
        Image(decorative: PerformeAIBrandAsset.symbolNegative.resourceName)
            .resizable().renderingMode(.original).scaledToFit()
            .frame(width: diameter * 0.6, height: diameter * 0.6)
            .frame(width: diameter, height: diameter)
            .background(
                LinearGradient(colors: [BodyFlowColor.color(.heroBackground), BodyFlowColor.color(.heroGradientEnd)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Circle()
            )
            .accessibilityHidden(true)
    }
}

/// Fundo do cartão principal: o gradiente do herói com um brilho suave no
/// canto superior direito.
private struct FlowHomeHeroBackground: View {
    var body: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(colors: [BodyFlowColor.color(.heroBackground), BodyFlowColor.color(.heroGradientEnd)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [BodyFlowColor.color(.brandSecondary).opacity(0.35), .clear],
                           center: .center, startRadius: 0, endRadius: 85)
                .frame(width: 170, height: 170)
                .offset(x: 40, y: -50)
                .allowsHitTesting(false)
        }
    }
}

/// Superfície elevada dos atalhos, com a mesma sombra leve dos cartões no
/// modo claro.
private struct FlowHomeTileBackground: View {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(BodyFlowColor.color(.surfaceElevated))
            .shadow(color: .black.opacity(colorScheme == .light ? BodyFlowElevation.heroOpacity : 0),
                    radius: BodyFlowElevation.heroBlur, y: BodyFlowElevation.heroY)
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(BodyFlowColor.color(.controlBoundary), lineWidth: 1)
                }
            }
    }
}

/// Uma linha de "Seu dia": marca (feito ou falta), texto e, quando há, o
/// botão que abre a conversa naquela ação.
private struct FlowHomeDayRowView: View {
    let row: FlowHomeDayDescriptor.Row
    let open: (FlowHomeAction) -> Void
    @Environment(\.bodyFlowReduceMotion) private var reduceMotion
    @State private var barShown = false

    private var color: Color {
        switch row.kind {
        case .meal: BodyFlowColor.color(.energyVivid)
        case .workout: BodyFlowColor.color(.exerciseVivid)
        case .water: BodyFlowColor.color(.hydrationVivid)
        }
    }

    private var symbol: BodyFlowSymbol {
        switch row.kind {
        case .meal: .meals
        case .workout: .workouts
        case .water: .hydration
        }
    }

    var body: some View {
        HStack(spacing: BodyFlowSpacing.sm) {
            mark
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(row.isDone && row.kind != .water
                        ? BodyFlowColor.secondaryText : BodyFlowColor.primaryText)
                if let detail = row.detail {
                    Text(verbatim: detail)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(BodyFlowColor.secondaryText)
                }
                if let progress = row.progress { bar(progress) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let action = row.action, let title = row.actionTitle {
                Button { open(action) } label: {
                    Text(verbatim: title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(BodyFlowColor.color(.brandPrimary))
                        .padding(.horizontal, BodyFlowSpacing.sm)
                        .frame(minHeight: 32)
                        .background(BodyFlowColor.color(.brandPrimary).opacity(0.11), in: Capsule())
                        .frame(minHeight: BodyFlowSpacing.minimumTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bodyFlowRowAction)
                .accessibilityLabel(accessibilityActionLabel(title))
                .accessibilityIdentifier("flow.home.day.\(row.id).action")
            }
        }
        .padding(.vertical, BodyFlowSpacing.xs)
        .frame(minHeight: 52)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("flow.home.day.\(row.id)")
    }

    private func accessibilityActionLabel(_ title: String) -> String {
        "\(title), \(row.title)"
    }

    @ViewBuilder private var mark: some View {
        if row.isDone {
            Image(symbol: .confirm)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(BodyFlowColor.color(.onPrimary))
                .frame(width: 26, height: 26)
                .background(BodyFlowColor.color(.feedbackPositive), in: Circle())
                .accessibilityHidden(true)
        } else {
            Image(symbol: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 26, height: 26)
                .overlay {
                    Circle().strokeBorder(color.opacity(0.55), style: StrokeStyle(lineWidth: 2, dash: [3, 2.5]))
                }
                .accessibilityHidden(true)
        }
    }

    private func bar(_ progress: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(BodyFlowColor.color(.hydrationVivid).opacity(BodyFlowOpacity.glyphWash))
                Capsule().fill(BodyFlowColor.color(.hydrationVivid))
                    .frame(width: proxy.size.width * (barShown || reduceMotion ? progress : 0))
            }
        }
        .frame(height: 5)
        .padding(.top, BodyFlowSpacing.xxs)
        .animation(BodyFlowMotion.animation(.sweep, reduceMotion: reduceMotion), value: barShown)
        .onAppear { barShown = true }
        .accessibilityHidden(true)
    }
}

/// Formas paradas no lugar das linhas enquanto o Hoje carrega; sem brilho
/// nem pulso (o mesmo critério do `BodyFlowFeatureSkeleton`).
private struct FlowHomeDaySkeleton: View {
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: BodyFlowSpacing.sm) {
                    Circle().fill(BodyFlowColor.color(.borderSubtle)).frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: BodyFlowSpacing.xxs) {
                        Capsule().fill(BodyFlowColor.color(.borderSubtle)).frame(width: 140, height: 10)
                        Capsule().fill(BodyFlowColor.color(.borderSubtle)).frame(width: 90, height: 8)
                    }
                }
                .frame(minHeight: 44)
            }
        }
        .padding(.vertical, BodyFlowSpacing.xxs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(BodyFlowPresentationLanguage.resolve(locale) == .englishUnitedStates
            ? "Loading your day" : "Carregando seu dia")
        .accessibilityIdentifier("flow.home.day.loading")
    }
}

#Preview("Flow · home") {
    let dependencies = AppDependencies.scaffold()
    let owner = Prompt14SessionOwner(userID: "fixture-user", dependencies: dependencies)
    NavigationStack {
        FlowHomeView(today: TodayViewModel(provider: owner.today),
                     invalidationCenter: FeatureInvalidationCenter(),
                     selectedTab: .constant(.register))
    }
    .environment(AppRouter())
    .installAppDependencies(dependencies)
}
