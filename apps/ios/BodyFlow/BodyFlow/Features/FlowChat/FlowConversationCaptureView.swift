import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct FlowConversationCaptureCapability {
  let stager: MealMediaStager
  let camera: MealCameraAccess
}
struct FlowConversationCapturePresentation: Identifiable {
  enum Choice: Equatable { case camera, gallery, recording, audioFile }
  let id = UUID()
  let choice: Choice
  let context: ConversationCommandContext.Identity
  var neutral = false

  static func fromComposer(
    choice: Choice, context: ConversationCommandContext.Identity?, neutral: Bool,
    hasTerminalQuestion: Bool
  ) -> Self? {
    // In the neutral composer a new attachment has its own intake. A linked
    // question can stay available in the transcript while the new intake opens.
    guard let context, neutral || !hasTerminalQuestion else { return nil }
    return .init(choice: choice, context: context, neutral: neutral)
  }
}

/// Captures bytes only. The immutable scope is captured when the picker opens;
/// a later account/epoch change cannot attach its result to another report.
@MainActor
struct FlowConversationCaptureView: View {
  let capability: FlowConversationCaptureCapability
  let presentation: FlowConversationCapturePresentation
  let model: FlowConversationModel
  @State private var recorder: MealAudioRecorder
  @State private var pickedPhoto: PhotosPickerItem?
  @State private var gallery = false
  @State private var importer = false
  @State private var cameraID: CameraPresentation?
  @State private var preparing = false
  @State private var failure = false
  @State private var started = false
  @State private var operation: Task<Void, Never>?
  @State private var stagedWhileRevalidating: StagedMedia?
  @State private var cameraPermissionResult: Bool?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.locale) private var locale
  private var english: Bool { BodyFlowPresentationLanguage.resolve(locale) == .englishUnitedStates }

  init(
    capability: FlowConversationCaptureCapability,
    presentation: FlowConversationCapturePresentation, model: FlowConversationModel
  ) {
    self.capability = capability
    self.presentation = presentation
    self.model = model
    _recorder = State(initialValue: MealAudioRecorder(staging: capability.stager.staging))
  }
  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: BodyFlowSpacing.md) {
        Text(
          presentation.neutral
            ? (FlowCopy.attachToFlow.text(english: english))
            : (FlowCopy.attachToMeal.text(english: english))
        )
        .font(BodyFlowTypography.cardTitle)
        Text(
          FlowCopy.captureExplanation.text(english: english)
        )
        .foregroundStyle(BodyFlowColor.secondaryText)
        if presentation.choice == .recording {
          MealAudioRecorderView(
            recorder: recorder, isBusy: preparing,
            use: { url in stage { try await $0.stageRecording(at: url) } },
            fail: { _ in failure = true })
        }
        if preparing { ProgressView(english ? "Preparing attachment…" : "Preparando anexo…") }
        if failure {
          Text(
            english
              ? "Could not prepare this attachment. Close and choose it again."
              : "Não foi possível preparar este anexo. Feche e selecione novamente."
          )
          .foregroundStyle(BodyFlowColor.secondaryText)
        }
        Spacer(minLength: 0)
      }
      .padding(BodyFlowSpacing.md)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(english ? "Close" : "Fechar") { dismiss() }
        }
      }
    }
    .task { await start() }
    .photosPicker(
      isPresented: $gallery, selection: $pickedPhoto, matching: .images,
      preferredItemEncoding: .compatible
    )
    .onChange(of: gallery) { _, shown in if !shown { closeIfNothingWasPicked() } }
    .onChange(of: importer) { _, shown in if !shown { closeIfNothingWasPicked() } }
    .onChange(of: pickedPhoto) { _, item in
      guard let item else { return }
      pickedPhoto = nil
      stage { stager in
        guard let data = try await item.loadTransferable(type: Data.self) else {
          throw MealCaptureFailure.unreadableMedia
        }
        return try stager.stagePhoto(data, channel: .gallery)
      }
    }
    .fileImporter(
      isPresented: $importer, allowedContentTypes: MealLiveCaptureView.importableAudioTypes
    ) { result in
      switch result {
      case .success(let url):
        stage { stager in
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          return try await stager.stageImportedAudio(from: url)
        }
      case .failure: failure = true
      }
    }
    .fullScreenCover(item: $cameraID) { value in
      MealCameraCover(camera: capability.camera, presentation: value.id) { data in
        cameraID = nil
        if let data {
          stage { try $0.stagePhoto(data, channel: .camera) }
        } else if presentation.choice == .camera, !preparing {
          // Cancelar a câmera volta à conversa: a folha só existia para ela
          // (QA do build 114, 23/12: "Anexar ao Flow" ficava aberta e vazia).
          dismiss()
        }
      }
    }
    .onDisappear {
      operation?.cancel()
      operation = nil
      recorder.discard()
      discardPendingBytes()
    }
    .onChange(of: model.captureSelectionIdentity) { _, identity in
      if identity != presentation.context {
        operation?.cancel()
        discardPendingBytes()
        recorder.discard()
        dismiss()
      }
    }
    .onChange(of: model.captureContext) { _, _ in
      resumeAfterRevalidation()
      if !started { operation = Task { await start() } }
    }
  }
  /// Cancelar a galeria ou o arquivo de áudio volta à conversa, como a
  /// câmera: a folha só existia para a escolha (QA do build 114/115, 23/12).
  /// A seleção chega logo depois de o seletor fechar, então espera um instante.
  private func closeIfNothingWasPicked() {
    guard presentation.choice == .gallery || presentation.choice == .audioFile else { return }
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(400))
      guard !gallery, !importer, pickedPhoto == nil, !preparing, !failure,
        stagedWhileRevalidating == nil
      else { return }
      dismiss()
    }
  }
  private func start() async {
    guard !started, model.captureContext == presentation.context else { return }
    started = true
    switch presentation.choice {
    case .camera:
      let allowed = await capability.camera.requestAccess()
      guard !Task.isCancelled, model.captureSelectionIdentity == presentation.context else {
        return
      }
      cameraPermissionResult = allowed
      resumeAfterRevalidation()
    case .gallery: gallery = true
    case .audioFile: importer = true
    case .recording: break
    }
  }
  private func stage(_ work: @escaping @Sendable (MealMediaStager) async throws -> StagedMedia) {
    guard !preparing, model.captureSelectionIdentity == presentation.context else { return }
    preparing = true
    failure = false
    let stager =
      presentation.neutral
      ? MealMediaStager(staging: capability.stager.staging, photoPurpose: .conversation)
      : capability.stager
    operation = Task {
      do {
        let staged = try await Task.detached(priority: .userInitiated) { try await work(stager) }
          .value
        guard !Task.isCancelled, model.captureSelectionIdentity == presentation.context else {
          stager.staging.remove(staged.fileURL)
          return
        }
        stagedWhileRevalidating = staged
        resumeAfterRevalidation()
      } catch is CancellationError {} catch { failure = true }
      if stagedWhileRevalidating == nil { preparing = false }
    }
  }
  private func resumeAfterRevalidation() {
    // A retained identity owns only these local bytes. Current authority is
    // independently required before camera presentation or model acceptance.
    guard model.captureSelectionIdentity == presentation.context,
      model.captureContext == presentation.context
    else { return }
    if let allowed = cameraPermissionResult {
      cameraPermissionResult = nil
      if allowed && capability.camera.isAvailable() {
        cameraID = .init(id: 1)
      } else {
        failure = true
      }
    }
    if let staged = stagedWhileRevalidating {
      stagedWhileRevalidating = nil
      preparing = false
      do {
        try model.attach(staged, expectedContext: presentation.context)
        dismiss()
      } catch {
        capability.stager.staging.remove(staged.fileURL)
        failure = true
      }
    }
  }
  private func discardPendingBytes() {
    if let staged = stagedWhileRevalidating { capability.stager.staging.remove(staged.fileURL) }
    stagedWhileRevalidating = nil
    cameraPermissionResult = nil
  }
  private struct CameraPresentation: Identifiable { let id: Int }
}
