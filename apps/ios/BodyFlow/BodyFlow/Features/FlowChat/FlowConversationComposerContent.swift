import SwiftUI

/// The actual composer content, also hosted independently for native control
/// verification. Its parent retains the existing persistent viewport/focus
/// behavior; all actions still use the original authenticated model.
@MainActor
struct FlowConversationComposerContent: View {
  let model: FlowConversationModel
  let capture: FlowConversationCaptureCapability?
  let captureAction: @MainActor (FlowConversationCapturePresentation.Choice) -> Void
  /// Cada novo valor foca o campo (a conversa aberta pela home do Flow).
  var focusRequest = 0
  var focusChanged: @MainActor (Bool) -> Void = { _ in }
  let discardAction: @MainActor (UUID, Bool) -> Void
  @FocusState private var composerFocused: Bool
  @Environment(\.locale) private var locale
  private var english: Bool { BodyFlowPresentationLanguage.resolve(locale) == .englishUnitedStates }
  var body: some View {
    Group {
      if let neutral = model.neutralIntake {
        FlowNeutralIntakeComposerContent(
          model: neutral, capture: capture, captureAction: captureAction,
          focusRequest: focusRequest, focusChanged: focusChanged)
      } else {
        legacyContent.onChange(of: composerFocused, initial: true) { _, focused in
          focusChanged(focused)
        }
        .onChange(of: focusRequest) { composerFocused = true }
      }
    }
    .onDisappear { focusChanged(false) }
  }
  @ViewBuilder private var legacyContent: some View {
    @Bindable var model = model
    VStack(alignment: .leading, spacing: BodyFlowSpacing.sm) {
      if let prepared = model.preparedIntent, !model.isWorking {
        VStack(alignment: .leading, spacing: BodyFlowSpacing.xs) {
          Label(
            FlowCopy.messageSaved.text(english: english),
            systemImage: "lock"
          )
          .font(BodyFlowTypography.headline)
          Text(
            FlowCopy.messageLockedExplanation.text(english: english)
          )
          .font(BodyFlowTypography.caption)
          Button(FlowCopy.checkIfRecorded.text(english: english)) {
            Task { await model.reconcile(commandID: prepared.commandID) }
          }
          Button(
            FlowCopy.discardUnsentMessage.text(english: english), role: .destructive
          ) {
            discardAction(prepared.commandID, true)
          }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conversation.prepared.locked")
      }
      if let attached = model.attachment {
        HStack {
          Label(
            attached.staged.kind == .audioNote
              ? (FlowCopy.audioAttached.text(english: english))
              : (FlowCopy.photoAttached.text(english: english)),
            systemImage: attached.staged.kind == .audioNote ? "waveform" : "photo")
          Spacer()
          Button(FlowCopy.remove.text(english: english)) { Task { await model.removeAttachment() } }
            .disabled(model.isWorking || model.isComposerLocked)
        }
        .accessibilityIdentifier("conversation.attachment")
      }
      // Design 22/12: one rounded field with the attachment inside and the
      // round brand send button beside it.
      HStack(alignment: .bottom, spacing: BodyFlowSpacing.xs) {
        HStack(alignment: .bottom, spacing: BodyFlowSpacing.xxs) {
          if let capture, model.captureContext != nil {
            Menu {
              if capture.camera.isAvailable() {
                Button(FlowCopy.takePhoto.text(english: english), systemImage: "camera") {
                  captureChoice(.camera)
                }
              }
              Button(FlowCopy.photoLibrary.text(english: english), systemImage: "photo") {
                captureChoice(.gallery)
              }
              Button(FlowCopy.recordAudio.text(english: english), systemImage: "mic") {
                captureChoice(.recording)
              }
              Button(FlowCopy.chooseAudio.text(english: english), systemImage: "waveform") {
                captureChoice(.audioFile)
              }
            } label: {
              Image(systemName: "camera")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(attachEnabled ? BodyFlowColor.accent : BodyFlowColor.color(.disabledText))
                .frame(width: 40, height: 46)
            }
            .disabled(!attachEnabled)
            .accessibilityLabel(FlowCopy.attachPhotoOrAudio.text(english: english))
            .accessibilityIdentifier("conversation.attach")
          }
          if model.isComposerLocked {
            Text(
              model.composer.isEmpty
                ? (FlowCopy.attachmentWithoutCaption.text(english: english)) : model.composer
            )
            .font(.subheadline)
            .padding(.vertical, BodyFlowSpacing.sm)
            .padding(.leading, hasAttachMenu ? 0 : BodyFlowSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .accessibilityIdentifier("conversation.composer.locked")
          } else {
            TextField(
              FlowCopy.tellFlowWhatYouAte.text(english: english),
              text: $model.composer, axis: .vertical
            )
            .lineLimit(1...6)
            .focused($composerFocused)
            .font(.subheadline)
            .padding(.vertical, BodyFlowSpacing.sm)
            .padding(.leading, hasAttachMenu ? 0 : BodyFlowSpacing.sm)
            .frame(minHeight: 46)
            .accessibilityIdentifier("conversation.composer")
          }
        }
        .padding(.leading, BodyFlowSpacing.xxs)
        .padding(.trailing, BodyFlowSpacing.sm)
        .frame(minHeight: 48)
        .background { FlowComposerFieldBackground() }
        Button {
          composerFocused = false
          Task { await model.submit() }
        } label: {
          Image(systemName: "paperplane.fill")
        }
        .buttonStyle(FlowComposerRoundButtonStyle())
        .disabled(!model.canSubmit)
        .accessibilityLabel(
          model.isComposerLocked
            ? (FlowCopy.continueWithMessage.text(english: english))
            : (FlowCopy.sendMeal.text(english: english))
        )
        .accessibilityIdentifier("conversation.send")
      }
      if model.isComposerLocked {
        Text(
          model.mealType.map(mealName)
            ?? (FlowCopy.mealNotSelected.text(english: english))
        )
        .font(BodyFlowTypography.caption)
        .accessibilityIdentifier("conversation.meal-selector.locked")
      } else {
        Picker(
          FlowCopy.mealOptional.text(english: english), selection: $model.mealType
        ) {
          Text(FlowCopy.mealOptional.text(english: english)).tag(
            nil as ConversationMealCommand.MealType?)
          ForEach(ConversationMealCommand.MealType.allCases, id: \.self) { type in
            Text(mealName(type)).tag(Optional(type))
          }
        }
        .pickerStyle(.menu)
        .disabled(model.isWorking || model.isComposerLocked || model.terminalQuestion != nil)
        .accessibilityIdentifier("conversation.meal-selector")
      }
    }
    .padding(.horizontal, BodyFlowSpacing.sm)
    .padding(.vertical, BodyFlowSpacing.xs + 2)
  }
  private var hasAttachMenu: Bool { capture != nil && model.captureContext != nil }
  private var attachEnabled: Bool {
    !model.isWorking && !model.isComposerLocked && model.terminalQuestion == nil
  }
  private func captureChoice(_ choice: FlowConversationCapturePresentation.Choice) {
    composerFocused = false
    captureAction(choice)
  }
  private func mealName(_ type: ConversationMealCommand.MealType) -> String {
    FlowCopy.meal(type, english: english)
  }
}
