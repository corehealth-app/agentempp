import CryptoKit
import Foundation
import Testing

@testable import BodyFlow

@MainActor @Suite("Actual Flow composition sends neutral text without retagging old meals")
struct FlowNeutralIntakeVisibleModelTests {
  @Test(arguments: ["create", "upload", "complete"])
  func terminatedPreEnqueueMediaRestoresExactOriginalAfterTemporaryFilesArePurged(_ phase: String)
    async throws
  {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
    let bytes = Data("PRIVATE ORIGINAL AUDIO".utf8)
    let file = try stageConversationSyntheticMedia(
      staging: staging, data: bytes, fileExtension: "mp3")
    let barrier = ConversationControllerBarrier()
    let server = NeutralCaptureUnitServer(sessions: f.server, kind: "audio_note")
    await f.http.stub.respond { request, _ in
      if (phase == "create" && request.url?.path == "/api/mobile/v1/media")
        || (phase == "complete" && request.url?.path.hasSuffix("/complete") == true)
      {
        await barrier.enter()
      }
      return try await server.reply(request)
    }
    let uploader: any StorageUploading =
      phase == "upload"
      ? NeutralCapturePausedUploader(barrier: barrier) : ConversationMediaUploaderProbe()
    let old = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, media: .init(uploader: uploader, staging: staging),
      neutralIntakeEnabled: true)
    let original = try #require(old.neutralIntake)
    try old.attach(
      .init(
        fileURL: file, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: bytes.count,
        duration: 12, channel: .audioRecording), expectedContext: #require(old.captureContext))
    let attachment = try #require(old.attachment)
    original.composer = "Legenda original preservada 😀"
    original.mealTypeHint = .cafe
    let sending = Task {
      await original.submit()
      await barrier.finish()
    }
    #expect(await barrier.waitEnteredOrFinished())
    await old.close()
    await barrier.release()
    await sending.value
    staging.purge()
    #expect(!FileManager.default.fileExists(atPath: file.path))
    let reopened = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, media: .init(uploader: ConversationMediaUploaderProbe(), staging: staging),
      neutralIntakeEnabled: true)
    let restored = try #require(reopened.neutralIntake)
    #expect(restored.isComposerLocked && restored.canSubmit)
    #expect(restored.preparedIntakeID == attachment.commandID)
    #expect(restored.composer == "Legenda original preservada 😀" && restored.mealTypeHint == .cafe)
    if let recovered = reopened.attachment {
      #expect(recovered.id == attachment.id && recovered.commandID == attachment.commandID)
      #expect(try Data(contentsOf: recovered.staged.fileURL) == bytes)
    } else {
      Issue.record("Cold reopen lost the send original")
    }
    if restored.canSubmit {
      await restored.submit()
      let requests = await f.http.stub.requests
      let creates = requests.filter {
        $0.httpMethod == "POST" && $0.url?.path == "/api/mobile/v1/media"
      }
      #expect(
        creates.count == 2
          && Set(creates.compactMap { $0.value(forHTTPHeaderField: "Idempotency-Key") }).count == 1)
      let sent = try #require(
        requests.first {
          $0.httpMethod == "POST" && $0.url?.path == "/api/mobile/v1/conversation/intakes"
        })
      let input = try FlowNeutralIntakeInput(wireBody: #require(sent.httpBody))
      #expect(input.intakeID == attachment.commandID && input.mealTypeHint == .cafe)
    }
    #expect(reopened.savedEffectRevision == 0 && restored.savedRows.isEmpty)
    await reopened.close()
    #expect(!(await f.http.stub.requests).contains { $0.httpMethod == "DELETE" })
  }
  @Test func refreshRestagingCannotReplaceAnIndependentDraftOrAttachment() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
    let server = NeutralCaptureUnitServer(sessions: f.server, kind: "audio_note", failCreate: true)
    await f.http.stub.respond { request, _ in try await server.reply(request) }
    let barrier = ConversationControllerBarrier()
    let worker = NeutralOriginalBlockingFileWorker(barrier: barrier, blockRestage: true)
    let current = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle,
      store: f.disk.store, keyVault: f.vault,
      media: .init(
        uploader: ConversationMediaUploaderProbe(),
        staging: staging, originalFileWorker: worker), neutralIntakeEnabled: true)
    let other = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle,
      store: f.disk.store, keyVault: f.vault,
      media: .init(
        uploader: ConversationMediaUploaderProbe(),
        staging: staging), neutralIntakeEnabled: true)
    let bytes = Data("synthetic-media".utf8)
    let oldFile = try staging.stage(bytes, fileExtension: "mp3")
    try other.attach(
      .init(
        fileURL: oldFile, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: bytes.count,
        duration: 12, channel: .audioRecording), expectedContext: #require(other.captureContext))
    let old = try #require(other.neutralIntake)
    old.composer = "Legenda antiga"
    await old.submit()
    let oldID = try #require(old.preparedIntakeID)
    let neutral = try #require(current.neutralIntake)
    let freshFile = try staging.stage(bytes, fileExtension: "mp3")
    try current.attach(
      .init(
        fileURL: freshFile, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: bytes.count,
        duration: 12, channel: .audioRecording), expectedContext: #require(current.captureContext))
    let freshID = try #require(current.attachment?.id)
    let refreshing = Task {
      await neutral.refresh()
      await barrier.finish()
    }
    #expect(await barrier.waitEnteredOrFinished())
    neutral.composer = "Legenda independente durante a recuperação"
    neutral.mealTypeHint = .jantar
    await barrier.release()
    await refreshing.value
    #expect(neutral.hasHeldOriginal && !neutral.isComposerLocked)
    #expect(
      neutral.composer == "Legenda independente durante a recuperação"
        && neutral.mealTypeHint == .jantar)
    #expect(current.attachment?.id == freshID)
    await neutral.discardUnsent(intakeID: oldID)
    #expect(!neutral.hasHeldOriginal && current.attachment?.id == freshID)
    #expect(
      neutral.composer == "Legenda independente durante a recuperação"
        && neutral.mealTypeHint == .jantar)
    #expect(FileManager.default.fileExists(atPath: freshFile.path))
    await current.close()
    await other.close()
  }
  @Test func bulkOriginalFileWorkSuspendsTheUIAndCannotPublishAfterInvalidation() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
    let server = NeutralCaptureUnitServer(sessions: f.server, kind: "audio_note", failCreate: true)
    await f.http.stub.respond { request, _ in try await server.reply(request) }
    let barrier = ConversationControllerBarrier()
    let worker = NeutralOriginalBlockingFileWorker(barrier: barrier)
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle,
      store: f.disk.store, keyVault: f.vault,
      media: .init(
        uploader: ConversationMediaUploaderProbe(),
        staging: staging, originalFileWorker: worker), neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    let bytes = Data("synthetic-media".utf8)
    let file = try staging.stage(bytes, fileExtension: "mp3")
    try model.attach(
      .init(
        fileURL: file, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: bytes.count,
        duration: 12, channel: .audioRecording), expectedContext: #require(model.captureContext))
    let task = Task {
      await neutral.submit()
      await barrier.finish()
    }
    let entered = await barrier.waitEnteredOrFinished()
    #expect(entered)
    if entered {
      #expect(neutral.isWorking)
      #expect(await worker.ranOnMain == false)
      // This MainActor test continues while the real file-worker boundary waits.
      model.invalidateSynchronously()
      await barrier.release()
    }
    await task.value
    #expect(
      !(await f.http.stub.requests).contains {
        $0.httpMethod == "POST" && $0.url?.path == "/api/mobile/v1/media"
      })
    #expect(model.savedEffectRevision == 0)
    await model.close()
  }
  @Test(arguments: [false, true])
  func anotherCurrentComposerCannotResurrectCancelledOriginal(_ reuseSlot: Bool) async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
    let server = NeutralCaptureUnitServer(sessions: f.server, kind: "audio_note")
    await f.http.stub.respond { request, _ in
      if request.httpMethod == "POST", request.url?.path == "/api/mobile/v1/media" {
        return .init(
          status: 503,
          body: Data("{\"error\":{\"code\":\"media_unavailable\",\"message\":\"synthetic\"}}".utf8))
      }
      return try await server.reply(request)
    }
    let media = FlowConversationMediaDependencies(
      uploader: ConversationMediaUploaderProbe(), staging: staging)
    let first = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle,
      store: f.disk.store, keyVault: f.vault, media: media, neutralIntakeEnabled: true)
    let a = try #require(first.neutralIntake)
    let bytes = Data("synthetic-media".utf8)
    let file = try staging.stage(bytes, fileExtension: "mp3")
    try first.attach(
      .init(
        fileURL: file, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: bytes.count,
        duration: 12, channel: .audioRecording), expectedContext: #require(first.captureContext))
    await a.submit()
    let id = try #require(a.preparedIntakeID)
    let second = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle,
      store: f.disk.store, keyVault: f.vault, media: media, neutralIntakeEnabled: true)
    let b = try #require(second.neutralIntake)
    #expect(b.preparedIntakeID == id)
    await b.discardUnsent(intakeID: id)
    if reuseSlot {
      let next = try staging.stage(bytes, fileExtension: "mp3")
      try second.attach(
        .init(
          fileURL: next, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: bytes.count,
          duration: 12, channel: .audioRecording), expectedContext: #require(second.captureContext))
      await b.submit()
      await b.discardUnsent(intakeID: try #require(b.preparedIntakeID))
    }
    let before = await f.http.stub.requests.count
    await a.submit()
    #expect(await f.http.stub.requests.count == before)
    let lease = try await f.http.lifecycle.leaseForRequest()
    let owner = try ConversationOutboxOwner(lease: lease)
    let key = try await f.vault.key(owner: owner, mayCreate: false)
    #expect(try f.disk.store.loadOriginal(owner: owner, key: key) == nil)
    await first.close()
    await second.close()
  }
  @Test func returningRestoresAnInterruptedIntakeSession() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, historyVersion: .v3, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    #expect(!neutral.needsRestoreOnReturn)
    let barrier = ConversationControllerBarrier()
    await f.http.stub.respond { request, _ in
      if request.url?.path == "/api/mobile/v1/conversation/intakes/session" {
        await barrier.enter()
      }
      return try await f.server.reply(request)
    }
    let refreshing = Task { await neutral.refresh() }
    #expect(await barrier.waitEnteredOrFinished())
    model.cancelTransientWork()
    await barrier.release()
    await refreshing.value
    #expect(neutral.needsRestoreOnReturn)
    await f.http.stub.respond { request, _ in try await f.server.reply(request) }
    await model.resumeConversationView()
    #expect(neutral.isVisible && !neutral.needsRestoreOnReturn)
    #expect(await f.http.stub.requests.allSatisfy { $0.httpMethod == "GET" })
    await model.close()
  }

  @Test("Leaving the tab mid-send pauses reads but never cancels the send")
  func leavingTheTabDuringASendKeepsItGoing() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, historyVersion: .v3, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    let barrier = ConversationControllerBarrier()
    await f.http.stub.respond { request, _ in
      if request.httpMethod == "POST", request.url?.path == "/api/mobile/v1/conversation/intakes" {
        await barrier.enter()
      }
      return try await f.server.reply(request)
    }
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    let sending = Task { await neutral.submit() }
    #expect(await barrier.waitEnteredOrFinished())
    model.pauseReadsForDisappear()
    await barrier.release()
    await sending.value
    #expect(neutral.savedRows.count == 1 && model.savedEffectRevision == 1)
    #expect(!neutral.needsRestoreOnReturn && neutral.failure == nil)
    #expect(await f.http.stub.requests.filter { $0.httpMethod == "POST" }.count == 1)
    await model.close()
  }

  @Test func retryHistoryRestoresTheOriginalQueuedOfflineWithoutSendingIt() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, historyVersion: .v3, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    let text = "O que comi hoje?"

    await f.http.stub.respond { _, _ in throw URLError(.notConnectedToInternet) }
    neutral.composer = text
    await neutral.submit()
    #expect(neutral.offlineQueuedCount == 1 && neutral.pendingRows.isEmpty)
    #expect(neutral.failure == .offline)
    #if canImport(UIKit)
      let host = SignUpRenderingProbe.host(
        FlowConversationHistoryRecoveryContent(model: model, english: false),
        width: 390, height: 800)
      defer { host.detach() }
      let recovery = try #require(
        host.nodes().first { $0.identifier == "conversation.history.retry" })
      #expect(recovery.label == "Retomar conversa" && recovery.isEnabled)
    #endif

    await f.http.stub.respond { request, _ in
      if request.url?.path == "/api/mobile/v1/conversation/journal" {
        return .failure(503, "conversation_journal_unavailable")
      }
      return try await f.server.reply(request)
    }
    await model.retryHistory()
    #expect(neutral.isVisible && neutral.offlineQueuedCount == 0)
    #expect(neutral.pendingRows.count == 1)
    let original = try #require(neutral.pendingRows.first)
    #expect(original.state == .queued)
    if case .text(let recovered) = original.input.source {
      #expect(recovered == text)
    } else {
      Issue.record("The recovered original was not text.")
    }
    #expect(await f.http.stub.requests.allSatisfy { $0.httpMethod == "GET" })
    #expect(model.savedEffectRevision == 0)
    await model.close()
  }

  @Test(arguments: ["upload", "processing"])
  func foregroundRefreshDuringMediaRestoresOriginalControlsWithoutDuplicateDispatch(_ stage: String)
    async throws
  {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
    let file = try stageConversationSyntheticMedia(
      staging: staging, data: Data("synthetic-media".utf8), fileExtension: "mp3")
    let barrier = ConversationControllerBarrier()
    let server = NeutralCaptureUnitServer(sessions: f.server, kind: "audio_note")
    if stage == "processing" { await server.watchProcessing { await barrier.enter() } }
    await f.http.stub.respond { request, _ in try await server.reply(request) }
    let uploader: any StorageUploading =
      stage == "upload"
      ? NeutralCapturePausedUploader(barrier: barrier) : ConversationMediaUploaderProbe()
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, media: .init(uploader: uploader, staging: staging),
      neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    let identity = try #require(model.captureContext)
    try model.attach(
      .init(
        fileURL: file, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: 15,
        duration: 12, channel: .audioRecording), expectedContext: identity)
    neutral.composer = "Relato original antes de voltar ao app"
    let submitting = Task {
      await neutral.submit()
      await barrier.finish()
    }
    #expect(await barrier.waitEnteredOrFinished())
    // Same lifecycle hook as scenePhase.active; complete the root request
    // before releasing the actual upload/processing boundary.
    await model.refreshConversation()
    await barrier.release()
    await submitting.value
    #expect(neutral.isVisible && model.captureContext == identity)
    #expect(neutral.pendingRows.count == 1 && neutral.offlineQueuedCount == 0)
    let requests = await f.http.stub.requests
    let sends = requests.filter {
      $0.httpMethod == "POST" && $0.url?.path == "/api/mobile/v1/conversation/intakes"
    }
    #expect(sends.count == 1)
    #expect(
      requests.filter { $0.httpMethod == "POST" && $0.url?.path.hasSuffix("/process") == true }
        .count == 1)
    if let send = sends.first, let body = send.httpBody {
      let input = try FlowNeutralIntakeInput(wireBody: body)
      #expect(neutral.pendingRows.first?.input.wireBody == body)
      guard case .media(_, let caption) = input.source else {
        Issue.record("Original audio became text")
        await model.close()
        return
      }
      #expect(caption == "Relato original antes de voltar ao app")
    }
    #expect(neutral.savedRows.isEmpty && model.savedEffectRevision == 0)
    await model.close()
  }
  @Test(arguments: ["conversation_photo", "audio_note"])
  func originalAttachmentUsesNeutralQueueBeforeProcessingWithoutLegacyRegistration(_ kind: String)
    async throws
  {
    let mediaKind = try #require(MediaUploadKind(rawValue: kind))
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
    let url = try stageConversationSyntheticMedia(
      staging: staging, data: Data("synthetic-media".utf8),
      fileExtension: kind == "audio_note" ? "mp3" : "jpg")
    let staged = StagedMedia(
      fileURL: url, kind: mediaKind, mimeType: kind == "audio_note" ? "audio/mpeg" : "image/jpeg",
      sizeBytes: 15, duration: kind == "audio_note" ? 12 : nil,
      channel: kind == "audio_note" ? .audioRecording : .camera)
    let server = NeutralCaptureUnitServer(sessions: f.server, kind: kind)
    await f.http.stub.respond { request, _ in try await server.reply(request) }
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, media: .init(uploader: ConversationMediaUploaderProbe(), staging: staging),
      neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    let identity = try #require(model.captureContext)
    try model.attach(staged, expectedContext: identity)
    let processLease = await f.http.lifecycle.leaseForRequest()
    let processOwner = try ConversationOutboxOwner(lease: processLease)
    let processKey = try await f.vault.key(owner: processOwner, mayCreate: false)
    let processStore = f.disk.store
    await server.watchProcessing {
      let row = try #require(processStore.loadIntakes(owner: processOwner, key: processKey).first)
      #expect(row.state == .queued && row.hold == nil)
      let sealedOriginal = try Data(contentsOf: processStore.originalFileURL(owner: processOwner))
      let capsule = try AES.GCM.SealedBox(combined: sealedOriginal.dropFirst(8))
      let capsuleBody = try AES.GCM.open(
        capsule, using: processKey,
        authenticating: Data(
          "performe.conversation.original\0version=1\0owner=\(processOwner.hash)".utf8))
      let originalState = try #require(
        JSONSerialization.jsonObject(with: capsuleBody) as? [String: Any])
      #expect(originalState["original"] == nil)
      #expect((originalState["retired"] as? [String: Any])?["cancelled"] as? Bool == false)
      guard case .media(let asset, let caption) = row.input.source else {
        Issue.record("Missing durable original media")
        return
      }
      #expect(
        asset.uuidString.lowercased() == NeutralCaptureUnitServer.assetID
          && caption == "Relato original com anexo")
    }
    neutral.composer = "Relato original com anexo"
    neutral.mealTypeHint = .cafe
    await neutral.submit()
    let requests = await f.http.stub.requests
    let intake = try #require(
      requests.first {
        $0.httpMethod == "POST" && $0.url?.path == "/api/mobile/v1/conversation/intakes"
      })
    let input = try FlowNeutralIntakeInput(wireBody: #require(intake.httpBody))
    guard case .media(let id, let caption) = input.source else {
      Issue.record("Attachment was downgraded to text")
      await model.close()
      return
    }
    #expect(id.uuidString.lowercased() == NeutralCaptureUnitServer.assetID)
    #expect(caption == "Relato original com anexo" && input.mealTypeHint == .cafe)
    #expect(intake.value(forHTTPHeaderField: "X-Conversation-Media-Provenance") == "1")
    let lease = await f.http.lifecycle.leaseForRequest()
    let owner = try ConversationOutboxOwner(lease: lease)
    let key = try await f.vault.key(owner: owner, mayCreate: false)
    #expect(
      try f.disk.store.loadIntakes(owner: owner, key: key).first?.input.wireBody == input.wireBody)
    #expect(
      requests.contains { $0.httpMethod == "POST" && $0.url?.path.hasSuffix("/process") == true })
    #expect(
      !requests.contains {
        $0.url?.path.contains("meal-drafts") == true
          || ($0.httpMethod == "POST" && $0.url?.path.contains("meal-commands") == true)
      })
    #expect(neutral.savedRows.isEmpty && model.savedEffectRevision == 0)
    await model.close()
    #expect(!(await f.http.stub.requests).contains { $0.httpMethod == "DELETE" })
  }
  @Test func synchronousSessionInvalidationRemovesOnlyItsLateUnattachedCapture() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, media: .init(uploader: ConversationMediaUploaderProbe(), staging: staging),
      neutralIntakeEnabled: true)
    let identity = try #require(model.captureContext)
    model.invalidateSynchronously()
    let file = try stageConversationSyntheticMedia(
      staging: staging, data: Data("synthetic-media".utf8), fileExtension: "mp3")
    let late = StagedMedia(
      fileURL: file, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: 15, duration: 12,
      channel: .audioRecording)
    let before = await f.http.stub.requests.count
    #expect(throws: (any Error).self) { try model.attach(late, expectedContext: identity) }
    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(await f.http.stub.requests.count == before)
    await model.close()
  }
  @Test func processingLossResumesTheSameEncryptedMediaAfterColdReopenWithoutAnotherProcessPost()
    async throws
  {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
    let file = try stageConversationSyntheticMedia(
      staging: staging, data: Data("synthetic-media".utf8), fileExtension: "mp3")
    let staged = StagedMedia(
      fileURL: file, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: 15, duration: 12,
      channel: .audioRecording)
    let server = NeutralCaptureUnitServer(
      sessions: f.server, kind: "audio_note", loseProcessing: true)
    await f.http.stub.respond { request, _ in try await server.reply(request) }
    let dependencies = FlowConversationMediaDependencies(
      uploader: ConversationMediaUploaderProbe(), staging: staging)
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, media: dependencies, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    try model.attach(staged, expectedContext: #require(model.captureContext))
    neutral.composer = "Fiz caminhada por 12 minutos"
    await neutral.submit()
    let lease = await f.http.lifecycle.leaseForRequest()
    let owner = try ConversationOutboxOwner(lease: lease)
    let key = try await f.vault.key(owner: owner, mayCreate: false)
    let original = try #require(f.disk.store.loadIntakes(owner: owner, key: key).first)
    #expect(original.state == .queued && original.hold == nil)
    #expect(
      !(await f.http.stub.requests).contains {
        $0.httpMethod == "POST" && $0.url?.path == "/api/mobile/v1/conversation/intakes"
      })
    await model.close()
    let reopened = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, media: dependencies, neutralIntakeEnabled: true)
    let restored = try #require(reopened.neutralIntake)
    #expect(restored.pendingRows.first?.input.wireBody == original.input.wireBody)
    await restored.sendQueued(intakeID: original.input.intakeID)
    let requests = await f.http.stub.requests
    #expect(
      requests.filter { $0.httpMethod == "POST" && $0.url?.path.hasSuffix("/process") == true }
        .count == 1)
    let intake = try #require(
      requests.first {
        $0.httpMethod == "POST" && $0.url?.path == "/api/mobile/v1/conversation/intakes"
      })
    #expect(intake.httpBody == original.input.wireBody)
    #expect(restored.savedRows.isEmpty && reopened.savedEffectRevision == 0)
    await reopened.close()
    #expect(!(await f.http.stub.requests).contains { $0.httpMethod == "DELETE" })
  }
  @Test func accountChangeDuringUploadCannotEnqueueOrAcceptALatePickerResult() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
    let file = try stageConversationSyntheticMedia(
      staging: staging, data: Data("synthetic-media".utf8), fileExtension: "mp3")
    let staged = StagedMedia(
      fileURL: file, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: 15, duration: 12,
      channel: .audioRecording)
    let server = NeutralCaptureUnitServer(sessions: f.server, kind: "audio_note")
    await f.http.stub.respond { request, _ in try await server.reply(request) }
    let barrier = ConversationControllerBarrier()
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault,
      media: .init(uploader: NeutralCapturePausedUploader(barrier: barrier), staging: staging),
      neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    let identity = try #require(model.captureContext)
    try model.attach(staged, expectedContext: identity)
    let submitted = Task {
      await neutral.submit()
      await barrier.finish()
    }
    #expect(await barrier.waitEnteredOrFinished())
    let oldLease = await f.http.lifecycle.leaseForRequest()
    await f.http.lifecycle.replace(
      .init(
        userID: UUID().uuidString.lowercased(), generation: oldLease.generation + 1,
        bearer: "synthetic-new"))
    await barrier.release()
    await submitted.value
    let requests = await f.http.stub.requests
    #expect(
      !requests.contains {
        $0.url?.path.hasSuffix("/complete") == true || $0.url?.path.hasSuffix("/process") == true
          || $0.url?.path == "/api/mobile/v1/conversation/intakes"
      })
    #expect(neutral.savedRows.isEmpty && model.captureContext == nil)
    let late = try stageConversationSyntheticMedia(
      staging: staging, data: Data("synthetic-media".utf8), fileExtension: "mp3")
    let lateResult = StagedMedia(
      fileURL: late, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: 15, duration: 12,
      channel: .audioRecording)
    #expect(throws: (any Error).self) { try model.attach(lateResult, expectedContext: identity) }
    #expect(!FileManager.default.fileExists(atPath: late.path))
    await model.close()
  }
  @Test func actualComposerModeSavesOneGenuineTypedMealAndInvalidatesOfficialReadsOnce()
    async throws
  {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    #expect(neutral.canSubmit)
    await neutral.submit()
    #expect(neutral.composer.isEmpty)
    #expect(neutral.savedRows.count == 1)
    #expect(model.savedEffectRevision == 1)
    #expect(model.pendingRows.isEmpty)
    let requests = await f.http.stub.requests.filter { $0.httpMethod == "POST" }
    #expect(requests.count == 1 && requests[0].url?.path == "/api/mobile/v1/conversation/intakes")
    let receivedBody = try #require(requests[0].httpBody)
    let raw = try #require(JSONSerialization.jsonObject(with: receivedBody) as? [String: Any])
    #expect(raw["kind"] == nil && raw["intake_protocol"] as? String == "conversation.intake.v1")
    #expect((raw["source"] as? [String: Any])?["text"] as? String == "leite integral 206 g")
    #expect(
      requests[0].value(forHTTPHeaderField: "Idempotency-Key") == "cintake1:"
        + (raw["intake_id"] as! String))
    await model.close()
  }
  @Test func lostResponseKeepsOriginalInputAndExplicitGetPublishesSavedWithoutAnotherPost()
    async throws
  {
    let f = try await neutralVisibleFixture(loseFirstPost: true)
    defer { f.disk.remove() }
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    await neutral.submit()
    #expect(neutral.savedRows.isEmpty)
    let id = try #require(neutral.pendingRows.first?.input.intakeID)
    await neutral.reconcile(intakeID: id)
    #expect(neutral.savedRows.count == 1 && model.savedEffectRevision == 1)
    #expect(await f.http.stub.requests.filter { $0.httpMethod == "POST" }.count == 1)
    await model.close()
  }
  @Test(arguments: ["workout_known_unit", "workout_unknown_unit"])
  func actualNeutralControllerPublishesTypedWorkoutWithoutMealBindingOrEnergyFallback(
    _ variant: String
  ) async throws {
    let f = try await neutralVisibleFixture(variant: variant)
    defer { f.disk.remove() }
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    neutral.composer = "Fiz 30 minutos de caminhada."
    await neutral.submit()
    let row = try #require(neutral.savedRows.first)
    guard case .workout(let saved) = row.acknowledgement else {
      Issue.record("Workout must stay typed")
      return
    }
    #expect(saved.activity.estimatedKcal == (variant == "workout_known_unit" ? 154 : nil))
    #expect(model.savedEffectRevision == 1 && model.savedRows.isEmpty)
    await model.close()
  }
  @Test func oldQueuedMealStaysByteExactWhileNewComposerUsesOnlyNeutralEndpoint() async throws {
    let f = try await neutralVisibleFixture()
    defer { f.disk.remove() }
    let lease = try await f.http.lifecycle.leaseForRequest()
    let owner = try ConversationOutboxOwner(lease: lease)
    let key = try await f.vault.key(owner: owner, mayCreate: true)
    let old = try ConversationMealCommand(source: .text("original old queued meal"))
    let t = try neutralRuntimeTicket()
    try f.disk.store.update(owner: owner, key: key) {
      $0.append(
        .init(command: old, originalServerEpoch: t.epoch, originalPatientOwnerID: t.ownerID))
    }
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    neutral.composer = "leite integral 206 g"
    neutral.mealTypeHint = .cafe
    await neutral.submit()
    let remaining = try #require(f.disk.store.load(owner: owner, key: key).first)
    #expect(
      remaining.commandID == old.commandID && remaining.wireBody == old.wireBody
        && remaining.inputHash == old.inputHash && remaining.state == .queued)
    #expect(
      await f.http.stub.requests.filter {
        $0.httpMethod == "POST" && $0.url?.path.contains("meal-commands") == true
      }.isEmpty)
    await model.close()
  }
  @Test(arguments: ["pt", "en"])
  func workoutPresentationHasItsOwnFactBindingAndKeepsSixCurrentPolicySections(_ language: String)
    throws
  {
    let (saved, scope) = try neutralWorkoutPresentationUnit(language: language)
    let bound = try #require(
      ConversationFeedbackPresentationSnapshot.boundWorkout(saved, scope: scope))
    guard case .v3Sections(let recorded, let sections) = bound.presentation.content,
      case .workout = recorded
    else {
      Issue.record("Workout must not acquire meal binding")
      return
    }
    #expect(
      sections.map(\.key.rawValue) == ["saved", "items", "summary", "day", "block", "education"])
    #expect(
      ConversationFeedbackPresentationSnapshot.boundWorkout(
        saved,
        scope: .init(
          ownerID: UUID().uuidString.lowercased(), sessionGeneration: scope.sessionGeneration,
          epoch: scope.epoch)) == nil)
    #expect(
      ConversationFeedbackPresentationSnapshot.boundWorkout(
        saved,
        scope: .init(
          ownerID: scope.ownerID, sessionGeneration: scope.sessionGeneration,
          epoch: UUID().uuidString.lowercased())) == nil)
  }
  @Test(arguments: [
    "outer_not_recorded_unit", "meal_not_recorded_unit", "workout_not_recorded_unit",
  ])
  func provenNotRecordedClosesOnlyItsNeutralRowWithoutFactualInvalidation(_ variant: String)
    async throws
  {
    let f = try await neutralVisibleFixture(variant: variant)
    defer { f.disk.remove() }
    let lease = try await f.http.lifecycle.leaseForRequest()
    let owner = try ConversationOutboxOwner(lease: lease)
    let key = try await f.vault.key(owner: owner, mayCreate: true)
    let old = try ConversationMealCommand(source: .text("preserve queued literal"))
    let t = try neutralRuntimeTicket()
    try f.disk.store.update(owner: owner, key: key) {
      $0.append(
        .init(command: old, originalServerEpoch: t.epoch, originalPatientOwnerID: t.ownerID))
    }
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    neutral.composer = "Mensagem de teste sem registro"
    await neutral.submit()
    #expect(try f.disk.store.loadIntakes(owner: owner, key: key).isEmpty)
    #expect(
      neutral.terminalRows.count == 1
        && neutral.terminalRows.first?.response.deliveryState == .notRecorded)
    #expect(
      neutral.pendingRows.isEmpty && neutral.savedRows.isEmpty && model.savedEffectRevision == 0)
    #expect(try f.disk.store.load(owner: owner, key: key).first?.wireBody == old.wireBody)
    #expect(await f.http.stub.requests.filter { $0.httpMethod == "POST" }.count == 1)
    await model.close()
  }
  @Test(arguments: ["clarification_unit", "workout_needs_reply_unit"])
  func unansweredQuestionsStayProtectedWithoutSavedOrContinuation(_ variant: String) async throws {
    let f = try await neutralVisibleFixture(variant: variant)
    defer { f.disk.remove() }
    let lease = try await f.http.lifecycle.leaseForRequest()
    let owner = try ConversationOutboxOwner(lease: lease)
    let key = try await f.vault.key(owner: owner, mayCreate: true)
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    neutral.composer = "Fiz atividade"
    await neutral.submit()
    let pending = try #require(neutral.pendingRows.first)
    try #require(neutral.state(intakeID: pending.input.intakeID))
    await neutral.reconcile(intakeID: pending.input.intakeID)
    let response = try #require(neutral.state(intakeID: pending.input.intakeID))
    #expect(
      neutral.terminalRows.isEmpty && neutral.savedRows.isEmpty && model.savedEffectRevision == 0)
    #expect(!neutral.canContinue(intakeID: pending.input.intakeID))
    #expect(
      try f.disk.store.loadIntakes(owner: owner, key: key).first?.input.wireBody
        == pending.input.wireBody)
    if variant == "clarification_unit" {
      #expect(response.question?.text == "O que você já consumiu ou realizou?")
    } else {
      guard case .workout(.state(let state)) = response.result else {
        Issue.record("Typed question required")
        return
      }
      #expect(state.question?.text == "Quantos minutos você realizou?")
    }
    #expect(await f.http.stub.requests.filter { $0.httpMethod == "POST" }.count == 1)
    await model.close()
  }
  @Test func bundledSelectionIsExplicitAndKeepsOldSelectionLiteral() {
    #expect(FlowConversationRuntimeSelection.load("neutral_intake_v1") == .neutralIntakeV1)
    #expect(FlowConversationRuntimeSelection.load("meal_command_v1") == .mealCommandV1)
    #expect(FlowConversationRuntimeSelection.load(nil) == .legacy)
  }
}
struct NeutralVisibleFixture {
  let http: ConversationHTTPFixture
  let disk: OutboxDiskFixture
  let vault: ConversationOutboxKeyVault
  let server: NeutralVisibleUnitServer
}
func neutralVisibleFixture(loseFirstPost: Bool = false, variant: String = "meal_unit") async throws
  -> NeutralVisibleFixture
{
  let http = try ConversationHTTPFixture()
  let disk = try OutboxDiskFixture()
  let lease = try await http.lifecycle.leaseForRequest()
  let server = try NeutralVisibleUnitServer(
    auth: lease.userID, loseFirstPost: loseFirstPost, variant: variant)
  await http.stub.respond { request, _ in try await server.reply(request) }
  return .init(
    http: http, disk: disk,
    vault: .init(service: "neutral-visible-unit", security: OutboxKeychainFake()), server: server)
}
/// Controlled UNIT server around the unchanged actual typed projector packet.
/// Rebinding neutral metadata here proves client routing, not persisted HTTP/PG.
actor NeutralVisibleUnitServer {
  let auth: String
  var loseFirstPost: Bool
  var original: Data?
  let base: Data
  let session: Data
  init(auth: String, loseFirstPost: Bool, variant: String) throws {
    self.auth = auth
    self.loseFirstPost = loseFirstPost
    let controlled =
      variant.contains("not_recorded") || variant == "clarification_unit"
      || variant == "workout_needs_reply_unit"
    let basis =
      controlled ? (variant.hasPrefix("workout") ? "workout_known_unit" : "meal_unit") : variant
    let unit = try neutralFixture()[basis] as! [String: Any]
    let binding = unit["binding"] as! [String: Any]
    if variant == "clarification_unit" {
      self.base = try neutralData(neutralUncertainUnit("clarification"))
    } else if variant == "workout_needs_reply_unit" {
      var packet = unit["response"] as! [String: Any]
      var selection = packet["selection"] as! [String: Any]
      var child = selection["command"] as! [String: Any]
      packet["result"] = [
        "schema": "conversation.workout-command-state.v1", "status": "needs_reply",
        "owner_id": child["owner_id"]!, "command_id": child["command_id"]!,
        "input_hash": child["input_hash"]!, "epoch": child["epoch"]!,
        "question": [
          "key": String(repeating: "a", count: 64), "field": "duration_min",
          "text": "Quantos minutos você realizou?",
        ],
      ]
      self.base = try neutralData(packet)
    } else {
      self.base = try neutralData(
        variant.contains("not_recorded")
          ? neutralNotRecordedUnit(variant: variant) : unit["response"]!)
    }
    self.session = try neutralData([
      "schema": "conversation.intake-session.v1", "auth_user_id": auth,
      "owner_id": binding["owner_id"]!, "epoch": binding["epoch"]!,
      "observed_at": basis == "meal_unit" ? "2026-11-03T12:00:00Z" : "2026-11-05T12:00:00Z",
      "intake_protocol": "conversation.intake.v1",
    ])
  }
  func reply(_ request: URLRequest) throws -> ConversationHTTPReply {
    let path = request.url!.path
    if path == "/api/mobile/v1/conversation/session" {
      var p = try JSONSerialization.jsonObject(with: session) as! [String: Any]
      p["schema"] = "conversation.session.v1"
      p.removeValue(forKey: "intake_protocol")
      p["meal_command_protocol"] = "conversation.command.v1"
      var r = try neutralHTTP(p)
      r.headers["X-Conversation-Protocol"] = "meal-command-v1"
      return r
    }
    if path == "/api/mobile/v1/conversation/intakes/session" {
      return try neutralHTTP(JSONSerialization.jsonObject(with: session))
    }
    if request.httpMethod == "POST" {
      original = request.httpBody
      if loseFirstPost {
        loseFirstPost = false
        throw URLError(.networkConnectionLost)
      }
    }
    guard let original,
      let input = try JSONSerialization.jsonObject(with: original) as? [String: Any]
    else { throw URLError(.badServerResponse) }
    var p = try JSONSerialization.jsonObject(with: base) as! [String: Any]
    var binding = p["intake"] as! [String: Any]
    binding["intake_id"] = input["intake_id"]
    binding["input_hash"] = SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined()
    p["intake"] = binding
    return try neutralHTTP(p)
  }
}

/// Current-policy wrapper is unchanged from the pinned pure prepare/render
/// fixture. Outer ACK scope/clocks are explicitly UNIT, never HTTP/PG proof.
func neutralWorkoutPresentationUnit(language: String = "pt") throws -> (
  SavedConversationWorkoutCommandResultSnapshot, ConversationFeedbackPresentationSnapshot.Scope
) {
  let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
    "Fixtures/ConversationFeedbackPresentationV2Fixtures.json")
  let root = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as! [String: Any]
  let example = try #require(
    (root["fixtures"] as! [[String: Any]]).first {
      $0["case"] as? String
        == (language == "en" ? "pure-unit-unknown_workout-en" : "pg-original-known_workout-pt")
    })
  let wrapper = example["expected"] as! [String: Any]
  let binding = example["external_binding"] as! [String: Any]
  let provenance = wrapper["provenance"] as! [String: Any]
  let facts = wrapper["recorded"] as! [String: Any]
  let identity = wrapper["original"] as! [String: Any]
  let unit = try neutralFixture()["workout_known_unit"] as! [String: Any]
  let response = unit["response"] as! [String: Any]
  var packet = response["result"] as! [String: Any]
  var registration = packet["registration"] as! [String: Any]
  packet["owner_id"] = binding["owner_id"]
  packet["command_id"] = provenance["command_id"]
  packet["epoch"] = provenance["epoch"]
  registration["registration_id"] = identity["registration_id"]
  registration["workout_id"] = facts["log_id"]
  registration["performed_at"] = binding["admitted_at"]
  registration["committed_at"] = provenance["observed_at"]
  registration["local_date"] = identity["local_date"]
  registration["time_zone"] = "UTC"
  packet["registration"] = registration
  packet["activity"] = facts
  packet["feedback"] = wrapper
  let saved = try ConversationFeedbackPresentationSelection.decoder(selection: .v2).decode(
    SavedConversationWorkoutCommandResultSnapshot.self, from: neutralData(packet))
  return (
    saved,
    .init(
      ownerID: binding["owner_id"] as! String, sessionGeneration: 7,
      epoch: provenance["epoch"] as! String)
  )
}

/// Counterfactual closed state UNIT around unchanged real typed binding pieces.
/// This is not a SQL or publicHTTP terminal response.
func neutralNotRecordedUnit(variant: String) throws -> [String: Any] {
  let basis = variant.hasPrefix("workout") ? "workout_known_unit" : "meal_unit"
  let unit = try neutralFixture()[basis] as! [String: Any]
  var packet = unit["response"] as! [String: Any]
  let selection = packet["selection"] as! [String: Any]
  let child = selection["command"] as! [String: Any]
  if variant.hasPrefix("outer") {
    return [
      "schema": "conversation.intake-result.v1", "status": "not_recorded",
      "intake": packet["intake"]!, "source_hash": selection["source_hash"]!,
      "decision_hash": selection["decision_hash"]!, "reason": "not_consumed",
    ]
  }
  var state: [String: Any] = [
    "schema": basis == "meal_unit"
      ? "conversation.meal-command-state.v1" : "conversation.workout-command-state.v1",
    "status": "not_recorded", "owner_id": child["owner_id"]!, "command_id": child["command_id"]!,
    "input_hash": child["input_hash"]!, "epoch": child["epoch"]!, "reason": "not_consumed",
  ]
  if basis == "meal_unit" { state["food_indexes"] = [] as [Int] }
  packet["result"] = state
  return packet
}

/// Controlled pending response only; never fabricates a consumed/performed ACK.
actor NeutralCaptureUnitServer {
  static let assetID = "40000000-0000-4000-8000-000000000001"
  let sessions: NeutralVisibleUnitServer
  let kind: String
  private var processed = false
  private var loseProcessing: Bool
  private var failCreate: Bool
  private let failProcessing: Bool
  private var processingProbe: (@Sendable () async throws -> Void)?
  func watchProcessing(_ probe: @escaping @Sendable () async throws -> Void) {
    processingProbe = probe
  }
  init(
    sessions: NeutralVisibleUnitServer, kind: String, loseProcessing: Bool = false,
    failCreate: Bool = false, failProcessing: Bool = false
  ) {
    self.sessions = sessions
    self.kind = kind
    self.loseProcessing = loseProcessing
    self.failCreate = failCreate
    self.failProcessing = failProcessing
  }
  func reply(_ request: URLRequest) async throws -> ConversationHTTPReply {
    let path = request.url!.path
    if path == "/api/mobile/v1/media" || path.hasPrefix("/api/mobile/v1/media/") {
      let create = path == "/api/mobile/v1/media"
      if create && failCreate {
        failCreate = false
        return .init(
          status: 503,
          body: Data("{\"error\":{\"code\":\"media_unavailable\",\"message\":\"synthetic\"}}".utf8))
      }
      if path.hasSuffix("/process") && request.httpMethod == "POST" {
        try await processingProbe?()
        processed = true
        if loseProcessing {
          loseProcessing = false
          throw URLError(.networkConnectionLost)
        }
      }
      let asset: [String: Any] = [
        "id": Self.assetID, "kind": kind,
        "status": processed ? (failProcessing ? "failed" : "processed") : "uploaded",
        "failure_stage": processed && failProcessing ? "processing" as Any : NSNull(),
        "failure_code": processed && failProcessing ? "provider_error" as Any : NSNull(),
      ]
      if create {
        var pending = asset
        pending["status"] = "pending_upload"
        let ticket: [String: Any] = [
          "signed_url":
            "https://synthetic.invalid/storage/v1/object/upload/sign/bucket/fixture?token=synthetic",
          "method": "PUT",
          "headers": ["content-type": kind == "audio_note" ? "audio/mpeg" : "image/jpeg"],
          "expires_at": "2030-01-01T00:00:00Z",
        ]
        return try neutralHTTP(["asset": pending, "upload": ticket, "replayed": false])
      }
      return try neutralHTTP(asset)
    }
    if path == "/api/mobile/v1/conversation/intakes", request.httpMethod == "POST",
      let data = request.httpBody
    {
      let input = try FlowNeutralIntakeInput(wireBody: data)
      let unit = try neutralFixture()["meal_unit"] as! [String: Any]
      let binding = unit["binding"] as! [String: Any]
      return try mediaIntakeHTTP(
        [
          "schema": "conversation.intake-result.v1", "status": "pending", "intake": NSNull(),
          "lookup": [
            "ownerId": binding["owner_id"]!, "intakeId": input.intakeID.uuidString.lowercased(),
            "inputHash": input.inputHash, "epoch": binding["epoch"]!,
          ], "reason": "routing_pending",
        ], status: 202)
    }
    return try await sessions.reply(request)
  }
}

actor NeutralCapturePausedUploader: StorageUploading {
  let barrier: ConversationControllerBarrier
  init(barrier: ConversationControllerBarrier) { self.barrier = barrier }
  func upload(_ media: StagedMedia, with ticket: MediaUploadTicket) async throws {
    await barrier.enter()
    try Task.checkCancellation()
  }
}

actor NeutralOriginalBlockingFileWorker: ConversationOriginalFileWorking {
  let barrier: ConversationControllerBarrier
  let blockRestage: Bool
  private(set) var ranOnMain: Bool?
  init(barrier: ConversationControllerBarrier, blockRestage: Bool = false) {
    self.barrier = barrier
    self.blockRestage = blockRestage
  }
  private func isMainThread() -> Bool { Thread.isMainThread }
  func prepare(
    staged: StagedMedia, staging: MediaStagingStore, captureID: UUID, intakeID: UUID,
    identity: ConversationCommandContext.Identity, caption: String?,
    hint: ConversationMealCommand.MealType?
  ) async throws -> ConversationMediaOriginal {
    ranOnMain = isMainThread()
    if !blockRestage { await barrier.enter() }
    return try .init(
      staged: staged, staging: staging, captureID: captureID, intakeID: intakeID,
      context: identity, caption: caption, mealTypeHint: hint)
  }
  func ensure(
    _ original: ConversationMediaOriginal, staged: StagedMedia, staging: MediaStagingStore
  ) throws {
    try original.ensureStaged(staged, in: staging)
  }
  func restage(_ original: ConversationMediaOriginal, staging: MediaStagingStore) async throws
    -> StagedMedia
  {
    if blockRestage { await barrier.enter() }
    return try original.restage(in: staging)
  }
}

@MainActor @Suite("Neutral work history refresh signals", .serialized)
struct FlowNeutralHistoryRefreshSignalTests {
  @Test(arguments: [false, true])
  func actualSendAndLostResponseRequestHistoryButReadOnlyRefreshDoesNot(_ loseResponse: Bool) async throws {
    let f = try await neutralVisibleFixture(loseFirstPost: loseResponse)
    defer { f.disk.remove() }
    let model = try await FlowConversationModel.open(
      transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
      keyVault: f.vault, neutralIntakeEnabled: true)
    let neutral = try #require(model.neutralIntake)
    #expect(neutral.historyRefreshID == nil)
    await neutral.refresh()
    #expect(neutral.historyRefreshID == nil)
    neutral.composer = "Comi uma caneca de leite com uma medida de whey"
    await neutral.submit()
    let afterSend = try #require(neutral.historyRefreshID)
    #expect(!neutral.isWorking)
    #expect(await f.http.stub.requests.contains {
      $0.httpMethod == "POST" && $0.url?.path == "/api/mobile/v1/conversation/intakes"
    })
    await neutral.refresh()
    #expect(neutral.historyRefreshID == afterSend)
    await model.close()
    await neutral.submit()
    #expect(neutral.historyRefreshID == afterSend)
  }
}
