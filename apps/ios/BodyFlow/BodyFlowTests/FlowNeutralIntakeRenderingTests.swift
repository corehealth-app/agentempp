import Foundation
import Testing

@testable import BodyFlow

#if canImport(UIKit)
  import SwiftUI
  import UIKit
  @MainActor @Suite("Real neutral composer and factual transcript content")
  struct FlowNeutralIntakeRenderingTests {
    @Test(arguments: [.camera, .gallery, .audioFile] as [FlowConversationCapturePresentation.Choice])
    func pendingQuestionAllowsIndependentAttachmentsOnlyInNeutralComposer(
      _ choice: FlowConversationCapturePresentation.Choice
    ) throws {
      let identity = ConversationCommandContext.Identity(
        authUserID: UUID(), ownerID: UUID(), sessionGeneration: 1, epoch: UUID())
      let fresh = try #require(FlowConversationCapturePresentation.fromComposer(
        choice: choice, context: identity, neutral: true, hasTerminalQuestion: true))
      #expect(fresh.choice == choice && fresh.context == identity && fresh.neutral)
      #expect(FlowConversationCapturePresentation.fromComposer(
        choice: choice, context: identity, neutral: false, hasTerminalQuestion: true) == nil)
      #expect(FlowConversationCapturePresentation.fromComposer(
        choice: choice, context: identity, neutral: false, hasTerminalQuestion: false) != nil)
      #expect(FlowConversationCapturePresentation.fromComposer(
        choice: choice, context: nil, neutral: true, hasTerminalQuestion: true) == nil)
    }

    @Test
    func openingConversationAnimatesOnlyWhileTheSkeletonIsMounted() throws {
      let host = PremiumRenderingTestSupport.liveAccessibilityHost(
        FlowHistorySkeleton(label: "Abrindo conversa…", identifier: "conversation.history-loading")
          .environment(\.bodyFlowReduceMotion, false)
          .environment(\.bodyFlowVisualPolicy, BodyFlowVisualPolicy())
          .environment(\.scenePhase, .active), width: 390)
      defer { host.detach() }
      #expect(host.probe().contains { $0.label == "Abrindo conversa…" })
      let loader = try #require(host.nativeViews(FlowLoaderMotionView.self).first)
      #expect(loader.particles.count == 3)
      #expect(loader.particles.allSatisfy {
        $0.layer.animation(forKey: FlowLoaderMotionView.animationKey)?.repeatCount.isInfinite == true
      })
      host.detach()
      #expect(loader.particles.allSatisfy {
        $0.layer.animation(forKey: FlowLoaderMotionView.animationKey) == nil
      })
    }

    @Test
    func pendingSendShowsOneWaitingBubbleAndKeepsUncertainResultAfterConnectionLoss() async throws {
      let f = try await neutralVisibleFixture(loseFirstPost: true)
      defer { f.disk.remove() }
      let delivery = ConversationControllerBarrier()
      await f.http.stub.respond { request, _ in
        if request.httpMethod == "POST", request.url?.path.hasSuffix("/conversation/intakes") == true {
          await delivery.enter()
        }
        return try await f.server.reply(request)
      }
      let conversation = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true)
      let model = try #require(conversation.neutralIntake)
      let host = PremiumRenderingTestSupport.liveAccessibilityHost(
        FlowNeutralIntakeTranscriptContent(model: model)
          .environment(\.locale, Locale(identifier: "pt_BR"))
          .environment(\.bodyFlowReduceMotion, true)
          .environment(\.scenePhase, .active), width: 390)
      defer { host.detach() }
      model.composer = "leite integral 206 g"
      let request = Task {
        await model.submit()
        await delivery.finish()
      }
      let started = await delivery.waitEnteredOrFinished()
      #expect(started)
      #expect(model.respondingIntakeID != nil)
      try? await Task.sleep(for: .milliseconds(300))
      let busy = host.probe()
      #expect(busy.filter { $0.label == FlowCopy.stageAnalyzing.text(english: false) }.count == 1)
      #expect(!busy.contains { $0.identifier == "conversation.neutral.state" })
      let loader = host.nativeViews(FlowLoaderMotionView.self)
      #expect(loader.count == 1 && loader.allSatisfy { !$0.isLooping })

      await delivery.release()
      await request.value
      let settled = host.probe()
      #expect(model.respondingIntakeID == nil && model.pendingRows.count == 1)
      #expect(!settled.contains { $0.label == "Aguardando o Flow…" })
      #expect(settled.contains { $0.identifier == "conversation.neutral.state" })
      #expect(host.nativeViews(FlowLoaderMotionView.self).isEmpty)
      await conversation.close()
    }

    @Test
    func closedDiaryExplainsUnregisteredSendAfterLookupAndReopening() async throws {
      let f = try await neutralVisibleFixture()
      defer { f.disk.remove() }
      await f.http.stub.respond { request, _ in
        let reply = try await f.server.reply(request)
        let path = request.url?.path ?? ""
        guard path.hasSuffix("/conversation/intakes") || path.contains("/conversation/intakes/")
          && !path.hasSuffix("/session")
        else { return reply }
        let envelope = try #require(
          JSONSerialization.jsonObject(with: reply.body) as? [String: Any])
        let payload = try #require(envelope["data"] as? [String: Any])
        let intake = try #require(payload["intake"] as? [String: Any])
        let posted = request.httpMethod == "POST"
        return try neutralHTTP([
          "schema": "conversation.intake-result.v1", "status": posted ? "held" : "pending",
          "intake": intake, "reason": posted ? "day_closed" : "intake_pending",
          "lookup": [
            "ownerId": intake["owner_id"]!, "epoch": intake["epoch"]!,
            "intakeId": intake["intake_id"]!, "inputHash": intake["input_hash"]!,
          ],
        ], status: 202)
      }
      let conversation = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true)
      let model = try #require(conversation.neutralIntake)
      model.composer = "Comi 100 g de morango"
      await model.submit()
      let intakeID = try #require(model.pendingRows.first?.input.intakeID)
      try checkClosedDiaryMessage(model)
      await model.reconcile(intakeID: intakeID)
      try checkClosedDiaryMessage(model)
      #expect(!model.canContinue(intakeID: intakeID))
      await conversation.close()
      let reopened = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true)
      try checkClosedDiaryMessage(#require(reopened.neutralIntake))
      #expect(await f.http.stub.requests.filter { $0.httpMethod == "POST" }.count == 1)
      await reopened.close()
    }

    private func checkClosedDiaryMessage(_ model: FlowNeutralIntakeModel) throws {
      let row = try #require(model.pendingRows.first)
      let host = PremiumRenderingTestSupport.liveAccessibilityHost(
        FlowNeutralIntakeTranscriptContent(model: model).pendingRow(row)
          .environment(\.locale, Locale(identifier: "pt_BR")), width: 390)
      defer { host.detach() }
      let state = host.probe().first { $0.identifier == "conversation.neutral.state" }
      #expect(state?.label == "O diário desse dia está fechado. Este envio não foi registrado.")
    }

    @Test(arguments: ["epoch", "capture_unavailable"])
    func heldOriginalExplainsItsHoldWithoutShowingOldCaptionAndCanBeDiscarded(_ change: String)
      async throws
    {
      let f = try await neutralVisibleFixture()
      defer { f.disk.remove() }
      let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
      let server = NeutralCaptureUnitServer(
        sessions: f.server, kind: "audio_note", failCreate: true)
      await f.http.stub.respond { request, _ in try await server.reply(request) }
      let media = FlowConversationMediaDependencies(
        uploader: ConversationMediaUploaderProbe(), staging: staging)
      let old = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle,
        store: f.disk.store, keyVault: f.vault, media: media, neutralIntakeEnabled: true)
      let original = try #require(old.neutralIntake)
      let file = try stageConversationSyntheticMedia(
        staging: staging, data: Data("synthetic-media".utf8), fileExtension: "mp3")
      try old.attach(
        .init(
          fileURL: file, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: 15,
          duration: 12, channel: .audioRecording), expectedContext: #require(old.captureContext))
      original.composer = "PRIVATE OLD CAPTION"
      await original.submit()
      let intakeID = try #require(original.preparedIntakeID)
      await old.close()
      staging.purge()
      let epoch = UUID().uuidString.lowercased()
      await f.http.stub.respond { request, _ in
        let reply = try await server.reply(request)
        guard change == "epoch", request.url?.path.hasSuffix("/session") == true else {
          return reply
        }
        var body = try JSONSerialization.jsonObject(with: reply.body) as! [String: Any]
        var data = try #require(body["data"] as? [String: Any])
        data["epoch"] = epoch
        body["data"] = data
        return .init(
          status: reply.status, body: try JSONSerialization.data(withJSONObject: body),
          headers: reply.headers)
      }
      let current = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle,
        store: f.disk.store, keyVault: f.vault,
        media: change == "capture_unavailable" ? nil : media,
        neutralIntakeEnabled: true)
      let held = try #require(current.neutralIntake)
      #expect(
        held.heldCount == 1 && !held.isComposerLocked && !held.canSubmit && held.composer.isEmpty)
      #expect(held.preparedIntakeID == intakeID && current.attachment == nil)
      let host = SignUpRenderingProbe.host(
        FlowNeutralIntakeComposerContent(
          model: held,
          capture: .init(stager: .init(staging: staging), camera: .unavailable)
        )
        .environment(\.locale, Locale(identifier: "pt_BR")), width: 390, height: 850)
      defer { host.detach() }
      let nodes = host.nodes()
      #expect(nodes.contains { $0.label.contains("não será enviado") })
      #expect(!nodes.contains { $0.label.contains("PRIVATE OLD CAPTION") })
      held.composer = "Uma mensagem nova"
      held.mealTypeHint = .jantar
      #expect(held.canSubmit)
      await held.submit()
      #expect(held.heldCount == 1 && held.hasHeldOriginal)
      #expect(
        await f.http.stub.requests.contains { request in
          guard request.httpMethod == "POST",
            request.url?.path == "/api/mobile/v1/conversation/intakes",
            let data = request.httpBody, let input = try? FlowNeutralIntakeInput(wireBody: data)
          else { return false }
          if case .text(let text) = input.source { return text == "Uma mensagem nova" }
          return false
        })
      held.composer = "Rascunho independente preservado"
      held.mealTypeHint = .almoco
      await held.discardUnsent(intakeID: intakeID)
      #expect(held.heldCount == 0 && !held.isComposerLocked && held.preparedIntakeID == nil)
      #expect(held.composer == "Rascunho independente preservado" && held.mealTypeHint == .almoco)
      #expect(held.canSubmit)
      await current.close()
      #expect(!(await f.http.stub.requests).contains { $0.httpMethod == "DELETE" })
    }
    @Test(.serialized, arguments: [false, true])
    func actualCaptureSurvivesTemporaryRevalidationButClosesOnSessionInvalidation(_ camera: Bool)
      async throws
    {
      let f = try await neutralVisibleFixture()
      defer { f.disk.remove() }
      let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
      let model = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault,
        media: .init(uploader: ConversationMediaUploaderProbe(), staging: staging),
        neutralIntakeEnabled: true)
      let neutral = try #require(model.neutralIntake)
      let identity = try #require(model.captureContext)
      let permission = ConversationControllerBarrier()
      let access = MealCameraAccess(
        origin: .none, isAvailable: { false }, permission: { .notAsked },
        requestAccess: {
          await permission.enter()
          return false
        })
      let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
      let oldWindow = scene.windows.first(where: \.isKeyWindow)
      let window = UIWindow(windowScene: scene)
      let probe = NeutralCaptureSheetPresentationProbe()
      let root = UIHostingController(
        rootView:
          Text("Capture root").sheet(
            isPresented: Binding(
              get: { probe.isPresented }, set: { probe.isPresented = $0 })
          ) {
            FlowConversationCaptureView(
              capability: .init(stager: .init(staging: staging), camera: access),
              presentation: .init(
                choice: camera ? .camera : .recording, context: identity, neutral: true),
              model: model
            ).environment(\.locale, Locale(identifier: "pt_BR"))
              .environment(\.accessibilityEnabled, true)
          })
      window.rootViewController = root
      window.makeKeyAndVisible()
      for _ in 0..<40 {
        if root.presentedViewController != nil { break }
        try await Task.sleep(for: .milliseconds(15))
      }
      let capture = try #require(root.presentedViewController)
      defer {
        window.isHidden = true
        oldWindow?.makeKeyAndVisible()
      }
      if camera { #expect(await permission.waitEnteredOrFinished()) }
      neutral.suspendVisibility()
      // Allow the actual view's onChange/dismiss and permission callback to run.
      if camera { await permission.release() }
      for _ in 0..<12 { try await Task.sleep(for: .milliseconds(15)) }
      #expect(probe.isPresented && capture.presentingViewController != nil)
      await model.refreshConversation()
      for _ in 0..<12 { try await Task.sleep(for: .milliseconds(15)) }
      #expect(
        model.captureContext == identity && probe.isPresented
          && capture.presentingViewController != nil)
      if camera {
        // Parameter cases own a real modal window and must not race each
        // other's presentation. Read only after SwiftUI has rendered the
        // permission result in that window; no fixed frame-time assumption.
        capture.view.setNeedsLayout()
        capture.view.layoutIfNeeded()
        UIAccessibility.post(notification: .screenChanged, argument: capture.view)
        for _ in 0..<150 {
          if SignUpRenderingProbe.nodes(in: capture.view).contains(where: {
            $0.label.contains("Não foi possível preparar este anexo")
          }) {
            break
          }
          try await Task.sleep(for: .milliseconds(15))
        }
        #expect(
          SignUpRenderingProbe.nodes(in: capture.view).contains {
            $0.label.contains("Não foi possível preparar este anexo")
          }, Comment(rawValue: String(describing: SignUpRenderingProbe.nodes(in: capture.view))))
      }
      model.invalidateSynchronously()
      // The binding is invalidated synchronously; UIKit tears down its modal
      // asynchronously. Await that observable transition instead of assuming
      // a fixed animation duration while the full rendering suite is running.
      for _ in 0..<150 {
        if !probe.isPresented && capture.presentingViewController == nil { break }
        try await Task.sleep(for: .milliseconds(15))
      }
      #expect(!probe.isPresented && capture.presentingViewController == nil)
      root.dismiss(animated: false)
      await model.close()
    }
    @Test func actualNeutralComposerOffersCaptureWhenItsScopedMediaServiceExists() async throws {
      let f = try await neutralVisibleFixture()
      defer { f.disk.remove() }
      let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
      let model = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault,
        media: .init(uploader: ConversationMediaUploaderProbe(), staging: staging),
        neutralIntakeEnabled: true)
      let host = SignUpRenderingProbe.host(
        FlowConversationComposerContent(
          model: model, capture: .init(stager: .init(staging: staging), camera: .device),
          captureAction: { _ in }, discardAction: { _, _ in }
        ).environment(\.locale, Locale(identifier: "pt_BR")), width: 390, height: 500)
      defer { host.detach() }
      #expect(
        host.nodes().contains {
          $0.identifier == "conversation.neutral.attach" && $0.label == "Anexar foto ou áudio"
            && $0.isEnabled
        })
      #expect(host.nodes().contains { $0.identifier == "conversation.neutral.record-audio" })
      #expect(!host.nodes().contains { $0.identifier == "conversation.neutral.send" })
      #expect(model.neutralIntake?.inlineVoiceContext != nil)
      #expect(
        !host.nodes().contains {
          $0.label.contains(
            "Fotos, áudio e respostas vinculadas de atividade ainda não estão disponíveis")
        })
      let neutral = try #require(model.neutralIntake)
      neutral.suspendVisibility()
      #expect(neutral.captureContext == nil)
      for _ in 0..<25 {
        if host.nodes().contains(where: { $0.label == "Anexos indisponíveis" }) { break }
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(
        host.nodes().contains {
          $0.identifier == "conversation.neutral.attach" && $0.label == "Anexos indisponíveis"
            && !$0.isEnabled
        })
      #expect(!host.nodes().contains { $0.label.contains("Sem indicação de refeição") })
      await model.close()
    }
    @Test
    func uploadedPhotoWithKnownAnalysisFailureDoesNotOfferToSendItAgain() async throws {
      let f = try await neutralVisibleFixture()
      defer { f.disk.remove() }
      let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
      let server = NeutralCaptureUnitServer(
        sessions: f.server, kind: "conversation_photo", failProcessing: true)
      await f.http.stub.respond { request, _ in try await server.reply(request) }
      let conversation = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault,
        media: .init(uploader: ConversationMediaUploaderProbe(), staging: staging),
        neutralIntakeEnabled: true)
      let model = try #require(conversation.neutralIntake)
      let bytes = Data([0xff, 0xd8, 0xff, 0xd9])
      let file = try stageConversationSyntheticMedia(
        staging: staging, data: bytes, fileExtension: "jpg")
      try conversation.attach(
        .init(fileURL: file, kind: .conversationPhoto, mimeType: "image/jpeg",
          sizeBytes: bytes.count, duration: nil, channel: .camera),
        expectedContext: #require(conversation.captureContext))
      await model.submit()
      let row = try #require(model.pendingRows.first)
      let host = PremiumRenderingTestSupport.liveAccessibilityHost(
        FlowNeutralIntakeTranscriptContent(model: model)
          .environment(\.locale, Locale(identifier: "pt_BR")), width: 390)
      defer { host.detach() }
      let nodes = host.probe()
      #expect(nodes.contains { $0.label.contains("Não consegui analisar este anexo") })
      #expect(!nodes.contains { $0.label == "Guardado e ainda não enviado." })
      #expect(!nodes.contains { $0.label == "Enviar original" })
      await model.sendQueued(intakeID: row.input.intakeID)
      let requests = await f.http.stub.requests
      #expect(requests.filter { $0.url?.path.hasSuffix("/process") == true }.count == 1)
      #expect(!requests.contains {
        $0.httpMethod == "POST" && $0.url?.path.hasSuffix("/conversation/intakes") == true
      })
      await conversation.close()

      let reopened = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault,
        media: .init(uploader: ConversationMediaUploaderProbe(), staging: staging),
        neutralIntakeEnabled: true)
      let restored = try #require(reopened.neutralIntake)
      #expect(restored.pendingRows.contains { $0.input.intakeID == row.input.intakeID })
      let collapsed = SignUpRenderingProbe.host(
        FlowNeutralIntakeTranscriptContent(model: restored)
          .environment(\.locale, Locale(identifier: "pt_BR")), width: 390, height: 900)
      #expect(collapsed.nodes().contains { $0.label == "Mensagens anteriores para revisar" })
      #expect(!collapsed.nodes().contains { $0.label == "Remover pendência" })
      collapsed.detach()
      let expanded = SignUpRenderingProbe.host(
        FlowNeutralIntakeTranscriptContent(model: restored, restoredQuestionsExpanded: true)
          .environment(\.locale, Locale(identifier: "pt_BR")), width: 390, height: 900)
      #expect(expanded.nodes().contains { $0.label == "Remover pendência" && $0.isEnabled })
      expanded.detach()
      await reopened.close()
    }

    @Test(arguments: [false, true])
    func failedUploadHasOneUsableSendActionInsteadOfLookingUpAnUnqueuedMessage(
      _ loseTemporaryFile: Bool
    ) async throws {
      let f = try await neutralVisibleFixture()
      defer { f.disk.remove() }
      let staging = MediaStagingStore(temporaryDirectory: f.disk.directory)
      let file = try stageConversationSyntheticMedia(
        staging: staging, data: Data("synthetic-media".utf8), fileExtension: "mp3")
      let server = NeutralCaptureUnitServer(
        sessions: f.server, kind: "audio_note", failCreate: true)
      await f.http.stub.respond { request, _ in try await server.reply(request) }
      let model = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault,
        media: .init(uploader: ConversationMediaUploaderProbe(), staging: staging),
        neutralIntakeEnabled: true)
      let neutral = try #require(model.neutralIntake)
      try model.attach(
        .init(
          fileURL: file, kind: .audioNote, mimeType: "audio/mpeg", sizeBytes: 15, duration: 12,
          channel: .audioRecording), expectedContext: #require(model.captureContext))
      neutral.composer = "Legenda original"
      await neutral.submit()
      #expect(neutral.preparedInput == nil && neutral.isComposerLocked && neutral.canSubmit)
      let host = SignUpRenderingProbe.host(
        FlowNeutralIntakeComposerContent(
          model: neutral, capture: .init(stager: .init(staging: staging), camera: .device)
        ).environment(\.locale, Locale(identifier: "pt_BR")), width: 390, height: 700)
      defer { host.detach() }
      #expect(!host.nodes().contains { $0.label == "Consultar original" })
      #expect(
        host.nodes().contains { $0.identifier == "conversation.neutral.send" && $0.isEnabled })
      neutral.composer = "Não substituir o original"
      if loseTemporaryFile { staging.purge() }
      await neutral.submit()
      let creates = await f.http.stub.requests.filter {
        $0.httpMethod == "POST" && $0.url?.path == "/api/mobile/v1/media"
      }
      #expect(
        creates.count == 2
          && creates[0].value(forHTTPHeaderField: "Idempotency-Key")
            == creates[1].value(forHTTPHeaderField: "Idempotency-Key")
      )
      let intake = try #require(
        await f.http.stub.requests.first {
          $0.httpMethod == "POST" && $0.url?.path == "/api/mobile/v1/conversation/intakes"
        })
      let input = try FlowNeutralIntakeInput(wireBody: #require(intake.httpBody))
      guard case .media(_, let caption) = input.source else {
        Issue.record("Original attachment lost")
        await model.close()
        return
      }
      #expect(caption == "Legenda original")
      await model.close()
    }
    @Test func actualFlowComposerMountsNeutralInputAndSendInsteadOfMealOnlyComposer() async throws {
      let f = try await neutralVisibleFixture()
      defer { f.disk.remove() }
      let model = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true)
      let neutral = try #require(model.neutralIntake)
      let host = SignUpRenderingProbe.host(
        FlowConversationComposerContent(
          model: model, capture: nil, captureAction: { _ in }, discardAction: { _, _ in }
        ).environment(\.locale, Locale(identifier: "pt_BR")), width: 390, height: 500)
      defer { host.detach() }
      let initial = host.nodes()
      // Vertical SwiftUI TextField embeds a UITextView/ScrollView. The shared
      // probe cannot read that scroll's AX descendants. Exercise the actual
      // mounted native input and its binding instead; no synthetic AX nodes.
      let fields = host.scrollViews().compactMap { $0 as? UITextView }
      #expect(fields.count == 1)
      let field = try #require(fields.first)
      #expect(
        field.window != nil && field.isEditable && field.isUserInteractionEnabled
          && !field.isHidden && field.bounds.width > 0 && field.bounds.height > 0)
      #expect(initial.contains { $0.identifier == "conversation.neutral.send" && !$0.isEnabled })
      #expect(field.becomeFirstResponder())
      field.insertText("leite integral 206 g")
      host.settle()
      #expect(neutral.composer == "leite integral 206 g" && field.text == "leite integral 206 g")
      neutral.mealTypeHint = .cafe
      let typed = host.nodes()
      #expect(
        typed.contains {
          $0.identifier == "conversation.neutral.send" && $0.isEnabled
            && $0.frame.width > 0 && $0.frame.height > 0
        }, Comment(rawValue: String(describing: typed)))
      field.resignFirstResponder()
      await neutral.submit()
      #expect(await f.http.stub.requests.filter { $0.httpMethod == "POST" }.count == 1)
      await model.close()
    }
    @Test(arguments: ["workout_known_unit", "workout_unknown_unit"])
    func confirmedWorkoutRendersFactualDurationAndUnknownEnergyDistinctly(_ variant: String)
      async throws
    {
      let f = try await neutralVisibleFixture(variant: variant)
      defer { f.disk.remove() }
      let model = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true)
      let neutral = try #require(model.neutralIntake)
      neutral.composer = "Fiz 30 minutos de caminhada."
      await neutral.submit()
      let host = SignUpRenderingProbe.host(
        FlowNeutralIntakeTranscriptContent(model: neutral).environment(
          \.locale, Locale(identifier: "pt_BR")), width: 390, height: 1000)
      defer { host.detach() }
      let nodes = host.nodes()
      #expect(nodes.contains { $0.label.contains("Atividade registrada") })
      #expect(nodes.contains { $0.label.contains("30 min") })
      #expect(!nodes.contains { $0.label.contains("0 kcal") || $0.label.contains("comentário atual está indisponível") })
      if variant == "workout_unknown_unit" {
        #expect(nodes.contains { $0.label.contains("Gasto estimado indisponível") })
      } else {
        #expect(nodes.contains { $0.label.contains("154 kcal") })
      }
      await model.close()
    }
    @Test(arguments: ["pt", "en"])
    func workoutSixSectionsRenderVerbatimFromLegitimateCurrentPolicyWrapper(_ language: String)
      throws
    {
      let (saved, scope) = try neutralWorkoutPresentationUnit(language: language)
      let input = try FlowNeutralIntakeInput(intakeID: UUID(), source: .text("Fiz caminhada"))
      let bound = try #require(
        ConversationFeedbackPresentationSnapshot.boundWorkout(saved, scope: scope))
      let row = FlowNeutralIntakeSavedRow(
        input: input, acknowledgement: .workout(saved),
        identity: .init(
          authUserID: UUID(), ownerID: saved.ownerID, sessionGeneration: 7, epoch: saved.epoch),
        feedback: bound)
      let host = SignUpRenderingProbe.host(
        FlowNeutralIntakeSavedContent(row: row, english: language == "en").environment(
          \.locale, Locale(identifier: language == "en" ? "en_US" : "pt_BR")), width: 390,
        height: 2400)
      defer { host.detach() }
      let nodes = host.nodes()
      guard case .v3Sections(_, let sections) = bound.presentation.content else {
        Issue.record("Missing six sections")
        return
      }
      for section in sections {
        let node = try #require(
          nodes.first { $0.identifier == "conversation.feedback.section." + section.key.rawValue })
        #expect(node.label == section.text && node.frame.width > 0 && node.frame.height > 0)
      }
    }
    @Test(arguments: [
      "meal_not_recorded_unit:pt", "meal_not_recorded_unit:en", "workout_not_recorded_unit:pt",
      "workout_not_recorded_unit:en",
    ])
    func selectedTypedNotRecordedRendersClosedWithoutWaitingOrContinuation(_ example: String)
      async throws
    {
      let parts = example.split(separator: ":").map(String.init)
      let english = parts[1] == "en"
      let f = try await neutralVisibleFixture(variant: parts[0])
      defer { f.disk.remove() }
      let model = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true)
      let neutral = try #require(model.neutralIntake)
      neutral.composer = "Relato sem registro"
      await neutral.submit()
      let host = SignUpRenderingProbe.host(
        FlowNeutralIntakeTranscriptContent(model: neutral).environment(
          \.locale, Locale(identifier: english ? "en_US" : "pt_BR")), width: 390, height: 1000)
      defer { host.detach() }
      let nodes = host.nodes()
      let text =
        english
        ? "This message did not record a meal or activity."
        : "Esta mensagem não registrou refeição nem atividade."
      #expect(nodes.contains { $0.label.contains(text) })
      #expect(
        !nodes.contains {
          $0.label.contains("Waiting for the original factual confirmation")
            || $0.label.contains("Aguardando a confirmação do registro")
            || $0.identifier == "conversation.neutral.continue"
        })
      #expect(model.savedEffectRevision == 0 && neutral.savedRows.isEmpty)
      await model.close()
    }
    @Test func confirmedMealRendersFromTheRealControllerPublication() async throws {
      let f = try await neutralVisibleFixture()
      defer { f.disk.remove() }
      let model = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true)
      let neutral = try #require(model.neutralIntake)
      neutral.composer = "leite integral 206 g"
      neutral.mealTypeHint = .cafe
      await neutral.submit()
      let host = SignUpRenderingProbe.host(
        FlowNeutralIntakeTranscriptContent(model: neutral).environment(
          \.locale, Locale(identifier: "pt_BR")), width: 390, height: 900)
      defer { host.detach() }
      #expect(host.nodes().contains { $0.label.contains("Refeição registrada") })
      #expect(host.nodes().contains { $0.label.contains("leite integral 206 g") })
      #expect(!host.nodes().contains { $0.label.contains("Atividade registrada") })
      await model.close()
    }
    @Test func reopenedClarificationShowsItsProvenStatusWithoutResending() async throws {
      let f = try await neutralVisibleFixture(variant: "clarification_unit")
      defer { f.disk.remove() }
      let before = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true)
      let original = try #require(before.neutralIntake)
      original.composer = "Relato que precisa de esclarecimento"
      await original.submit()
      let pending = try #require(original.pendingRows.first)
      #expect(pending.hold == .notRecorded)
      await before.close()

      let reopened = try await FlowConversationModel.open(
        transport: f.http.transport, lifecycle: f.http.lifecycle, store: f.disk.store,
        keyVault: f.vault, neutralIntakeEnabled: true)
      let restored = try #require(reopened.neutralIntake)
      #expect(restored.state(intakeID: pending.input.intakeID) == nil)
      let host = SignUpRenderingProbe.host(
        FlowNeutralIntakeTranscriptContent(model: restored).environment(
          \.locale, Locale(identifier: "pt_BR")), width: 390, height: 900)
      defer { host.detach() }
      let nodes = host.nodes()
      #expect(nodes.contains { $0.label == "Mensagens anteriores para revisar" })
      #expect(!nodes.contains { $0.label == "O Flow precisa de um esclarecimento. Nenhum registro foi confirmado." })
      #expect(!nodes.contains { $0.label.contains("Não sei se a mensagem chegou") })
      let expanded = SignUpRenderingProbe.host(
        FlowNeutralIntakeTranscriptContent(model: restored, restoredQuestionsExpanded: true)
          .environment(\.locale, Locale(identifier: "pt_BR")), width: 390, height: 900)
      defer { expanded.detach() }
      let expandedNodes = expanded.nodes()
      #expect(expandedNodes.contains { $0.label == "Retomar mensagem" && $0.isEnabled })
      #expect(!expandedNodes.contains {
        $0.label == "O Flow precisa de um esclarecimento. Nenhum registro foi confirmado."
          || $0.label == "Ver o que faltou"
      })
      await restored.reconcile(intakeID: pending.input.intakeID)
      #expect(restored.state(intakeID: pending.input.intakeID)?.question?.text
        == "O que você já consumiu ou realizou?")
      #expect(expanded.nodes().contains { $0.label == "O que você já consumiu ou realizou?" })
      #expect(await f.http.stub.requests.contains {
        $0.httpMethod == "GET" && $0.url?.path.hasSuffix(pending.input.intakeID.uuidString.lowercased()) == true
      })
      #expect(await f.http.stub.requests.filter { $0.httpMethod == "POST" }.count == 1)
      await reopened.close()
    }
    @Test func partialPhotoPreviewUsesSavedNutritionAndNamesTheExcludedItem() throws {
      let presentation = try partialPhotoPresentation("queijo ralado")
      let preview = FlowFeedbackPreview(presentation, english: false)
      #expect(preview.title == "Refeição registrada parcialmente.")
      #expect(preview.summary == "Aprox. 126,1 kcal · 6,3 g de proteína")
      #expect(preview.pending == "Falta revisar queijo ralado para incluir no total.")
    }

    @Test func partialPhotoNamesTheFourFoodsFromTheLunchInTheChatReceipt() throws {
      let presentation = try partialPhotoPresentation(
        "bife grelhado, batata frita, alface crespa, tomate")
      let pending: [ConversationMealGroupSnapshot.PhotoQuestion] = [
        .init(id: 0, name: "bife grelhado", estimatedQuantityG: 130),
        .init(id: 3, name: "batata frita", estimatedQuantityG: 90),
        .init(id: 4, name: "alface crespa", estimatedQuantityG: 25),
        .init(id: 5, name: "tomate", estimatedQuantityG: 25),
      ]
      let initial = FlowFeedbackPreview(presentation, english: false)
      #expect(initial.pending == "Falta revisar bife grelhado, batata frita, alface crespa, tomate para incluir no total.")

      let loaded = FlowFeedbackPreview(presentation, english: false, photoReview: pending)
      #expect(loaded.pending == "Falta revisar bife grelhado (≈ 130 g), batata frita (≈ 90 g), alface crespa (≈ 25 g) e tomate (≈ 25 g) para incluir no total.")
      #expect(loaded.summary == initial.summary)
      #expect(loaded.details == initial.details)

      guard case let .v3Sections(.meal(meal), _) = presentation.content else {
        Issue.record("Expected a meal receipt")
        return
      }
      let scope = ConversationFeedbackPresentationSnapshot.Scope(
        ownerID: UUID().uuidString.lowercased(), sessionGeneration: 1, epoch: presentation.provenance.epoch)
      let bound = try #require(presentation.bound(
        to: .init(scope: scope, commandID: presentation.provenance.commandID,
          registrationID: presentation.original.registrationID, localDate: presentation.original.localDate,
          mealKind: meal.mealKind, logIDs: meal.items.map(\.logID), admittedAt: presentation.provenance.observedAt),
        current: scope))
      let host = SignUpRenderingProbe.host(
        ConversationFeedbackPresentationView(feedback: bound, compact: true, photoReview: pending)
          .environment(\.locale, Locale(identifier: "pt_BR")), width: 390, height: 1200)
      defer { host.detach() }
      #expect(host.nodes().contains {
        $0.identifier == "conversation.feedback.photo-question" && $0.label == loaded.pending
      })

      let afterConfirmingSteak = FlowFeedbackPreview(
        presentation, english: false, photoReview: Array(pending.dropFirst()))
      #expect(afterConfirmingSteak.pending ==
        "Falta revisar batata frita (≈ 90 g), alface crespa (≈ 25 g) e tomate (≈ 25 g) para incluir no total.")
      #expect(FlowFeedbackPreview(presentation, english: false, photoReview: []).pending == nil)
    }

    private func partialPhotoPresentation(_ unrecorded: String) throws
      -> ConversationFeedbackPresentationSnapshot
    {
      let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
        "Fixtures/ConversationFeedbackPresentationV2Fixtures.json")
      let root = try #require(
        JSONSerialization.jsonObject(with: Data(contentsOf: source)) as? [String: Any])
      let fixtures = try #require(root["fixtures"] as? [[String: Any]])
      let fixture = try #require(fixtures.first { $0["case"] as? String == "pg-original-known_meal-pt" })
      var wrapper = try #require(fixture["expected"] as? [String: Any])
      var sections = try #require(wrapper["sections"] as? [[String: String]])
      let saved = try #require(sections.firstIndex { $0["key"] == "saved" })
      let summary = try #require(sections.firstIndex { $0["key"] == "summary" })
      sections[saved]["text"] = "Refeição registrada parcialmente."
      sections[summary]["text", default: ""] +=
        "\nFicou para revisar: \(unrecorded). Se confirmar, registre só o que ficou de fora."
      wrapper["sections"] = sections
      return try ConversationFeedbackPresentationSelection.decoder(selection: .v2)
        .decode(ConversationFeedbackPresentationSnapshot.self, from: neutralData(wrapper))
    }

    @Test func compactWorkoutShowsOfficialDayAndEligibleBlockWithoutRepeatingItsSummary() throws {
      let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
        "Fixtures/ConversationFeedbackPresentationV2Fixtures.json")
      let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: source)) as? [String: Any])
      let fixtures = try #require(root["fixtures"] as? [[String: Any]])
      let workout = try #require(fixtures.first { $0["case"] as? String == "pg-original-known_workout-pt" })
      var wrapper = try #require(workout["expected"] as? [String: Any])
      var sections = try #require(wrapper["sections"] as? [[String: String]])
      let day = try #require(sections.firstIndex { $0["key"] == "day" })
      let block = try #require(sections.firstIndex { $0["key"] == "block" })
      let comment = try #require(sections.firstIndex { $0["key"] == "education" })
      sections[day]["text"] = """
        No momento deste registro (2026-11-05):
        Dia: 2026-11-05
        Consumido: 900 / 1.800 kcal (50%).
        Proteína: 52 g. Meta indisponível.
        Restam para comida: 900 kcal.
        Exercício registrado: 154 kcal. Esse gasto não aumenta a comida disponível.
        """
      sections[block]["text"] = """
        Progresso consolidado no momento do registro:
        Bloco 7.700: 770 / 7.700 kcal (10%).
        Saldo total já consolidado: 770 kcal · Blocos concluídos: 0.
        """
      sections[comment]["text"] = """
        Comentário educativo no momento do registro:
        A caminhada ajuda a manter a rotina ativa. Seu valor vai além do gasto estimado.
        Se quiser, podemos conversar sobre como ajustar a duração da próxima caminhada.
        """
      wrapper["sections"] = sections
      let presentation = try ConversationFeedbackPresentationSelection.decoder(selection: .v2)
        .decode(ConversationFeedbackPresentationSnapshot.self, from: neutralData(wrapper))
      let preview = FlowFeedbackPreview(presentation, english: false)
      #expect(preview.summary?.contains("30 min") == true)
      #expect(preview.day == "Consumido: 900 / 1.800 kcal (50%).\nProteína: 52 g\nRestam para comida: 900 kcal.")
      #expect(preview.block == "Bloco 7.700: 770 / 7.700 kcal (10%).")
      #expect(preview.education?.contains("A caminhada ajuda") == true)
      #expect(preview.details.contains { $0.hasPrefix("Intensidade:") })
      #expect(preview.details.contains { $0.hasPrefix("Saldo total já consolidado:") })
      #expect(!preview.details.contains { $0.contains("30 min") || $0.contains("A caminhada ajuda") })
    }

    @Test(arguments: [false, true])
    func oneNutrientContributorDoesNotCompareTheItemToItself(includesWater: Bool) throws {
      let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
        "Fixtures/ConversationFeedbackPresentationV2Fixtures.json")
      let root = try #require(
        JSONSerialization.jsonObject(with: Data(contentsOf: source)) as? [String: Any])
      let fixtures = try #require(root["fixtures"] as? [[String: Any]])
      let fixture = try #require(fixtures.first { $0["case"] as? String == "pg-original-known_meal-pt" })
      var wrapper = try #require(fixture["expected"] as? [String: Any])
      if includesWater {
        var recorded = try #require(wrapper["recorded"] as? [String: Any])
        var items = try #require(recorded["items"] as? [[String: Any]])
        items.append([
          "log_id": UUID().uuidString.lowercased(), "food_name": "água", "quantity_g": 150,
          "quantity": ["value": 150, "unit": "mL", "estimated": false, "reference_id": NSNull()],
          "nutrition_source": "canonical_exact",
          "kcal": 0, "protein_g": 0, "carbs_g": 0, "fat_g": 0,
        ])
        recorded["items"] = items
        wrapper["recorded"] = recorded
      }
      var sections = try #require(wrapper["sections"] as? [[String: String]])
      let comment = try #require(sections.firstIndex { $0["key"] == "education" })
      sections[comment]["text"] = """
        Comentário educativo no momento do registro:
        Entre os itens registrados, leite integral tem a maior contribuição de energia e leite integral a maior contribuição de proteína. Mudar uma porção afeta a energia e os nutrientes; compare os itens antes de decidir o que ajustar.
        Se quiser, podemos conversar sobre seu lanche.
        """
      wrapper["sections"] = sections
      let presentation = try ConversationFeedbackPresentationSelection.decoder(selection: .v2)
        .decode(ConversationFeedbackPresentationSnapshot.self, from: neutralData(wrapper))
      let preview = FlowFeedbackPreview(presentation, english: false)
      #expect(preview.education == "A porção de leite integral faz diferença no total de energia e nutrientes do dia.")
      #expect(preview.details.contains("Se quiser, podemos conversar sobre seu lanche."))
      #expect(!preview.details.contains { $0.contains("compare os itens") })
    }
  }
  @MainActor @Observable private final class NeutralCaptureSheetPresentationProbe {
    var isPresented = true
  }
#endif
