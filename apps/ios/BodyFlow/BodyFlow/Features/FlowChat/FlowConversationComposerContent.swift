import SwiftUI

/// The actual composer content, also hosted independently for native control
/// verification. Its parent retains the existing persistent viewport/focus
/// behavior; all actions still use the original authenticated model.
@MainActor
struct FlowConversationComposerContent: View {
  let model: FlowConversationModel
  let capture: FlowConversationCaptureCapability?
  let captureAction: @MainActor (FlowConversationCapturePresentation.Choice) -> Void
  var focusChanged: @MainActor (Bool) -> Void = { _ in }
  let discardAction: @MainActor (UUID, Bool) -> Void
  @FocusState private var composerFocused: Bool
  @Environment(\.locale) private var locale
  private var english: Bool { BodyFlowPresentationLanguage.resolve(locale) == .englishUnitedStates }
  var body: some View {
    Group {
      if let neutral = model.neutralIntake {
        FlowNeutralIntakeComposerContent(
          model: neutral, capture: capture, captureAction: captureAction, focusChanged: focusChanged)
      } else {
        legacyContent.onChange(of: composerFocused, initial: true) { _, focused in
          focusChanged(focused)
        }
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
      HStack(alignment: .bottom, spacing: BodyFlowSpacing.sm) {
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
            Image(systemName: "plus").frame(width: 44, height: 44)
          }
          .disabled(model.isWorking || model.isComposerLocked || model.terminalQuestion != nil)
          .accessibilityLabel(FlowCopy.attachPhotoOrAudio.text(english: english))
          .accessibilityIdentifier("conversation.attach")
        }
        if model.isComposerLocked {
          Text(
            model.composer.isEmpty
              ? (FlowCopy.attachmentWithoutCaption.text(english: english)) : model.composer
          )
          .font(BodyFlowTypography.body)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityIdentifier("conversation.composer.locked")
        } else {
          TextField(
            FlowCopy.tellFlowWhatYouAte.text(english: english),
            text: $model.composer, axis: .vertical
          )
          .lineLimit(1...6)
          .focused($composerFocused)
          .font(BodyFlowTypography.body)
          .accessibilityIdentifier("conversation.composer")
        }
        Button {
          composerFocused = false
          Task { await model.submit() }
        } label: {
          Image(systemName: "paperplane.fill")
            .frame(
              width: BodyFlowSpacing.minimumTapTarget,
              height: BodyFlowSpacing.minimumTapTarget)
        }
        .buttonStyle(BodyFlowButtonStyle(role: .primary))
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
    .padding(BodyFlowSpacing.md)
  }
  private func captureChoice(_ choice: FlowConversationCapturePresentation.Choice) {
    composerFocused = false
    captureAction(choice)
  }
  private func mealName(_ type: ConversationMealCommand.MealType) -> String {
    FlowCopy.meal(type, english: english)
  }
}
