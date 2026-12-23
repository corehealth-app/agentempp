#if DEBUG
import Foundation
import Observation
import Security

/// A conversation state the Debug build can show without a server. The real
/// model, controllers, encrypted outbox and decoders run; only the transport
/// answers from repository fixtures (`FlowConversationScenarioServer`).
///
/// Launch (demo mode only):
/// `--ui-testing --ui-testing-prompt14-loaded --ui-testing-conversational-navigation
///  --ui-testing-flow-conversation=<nome>`
enum FlowConversationScenario: String, CaseIterable, Sendable {
  /// No earlier report; a send registers a meal.
  case vazia
  /// Three days of earlier reports; a send registers a meal.
  case historico
  /// Empty, and a send registers a meal (a text ending in "?" gets an answer).
  case salva
  /// The answer to a send takes `delay` to arrive.
  case enviando
  /// A send is answered with a clarification question.
  case pergunta
  /// A send is answered with a conversation reply, nothing registered.
  case conversa
  /// A send is admitted and stays waiting (202) for two status checks.
  case pendente
  /// The conversation opens, then every request fails with no connection.
  case semInternet = "sem-internet"
  /// The send registers, but its answer is lost on the way back.
  case entregaIncerta = "entrega-incerta"
  /// Photo or audio: the upload succeeds and the report stays in analysis.
  case foto
  /// "bebi 500 ml de água" / "pesei 82,4": the Flow proposes, nothing is
  /// saved until Salvar, which answers from the stand-in native routes.
  case medida

  static let argumentPrefix = "--ui-testing-flow-conversation="
  static let delayPrefix = "--ui-testing-flow-conversation-delay="
  static let sendPrefix = "--ui-testing-flow-conversation-send="

  /// Only a UI-test launch can name a scenario.
  static func resolve(arguments: [String]) -> FlowConversationScenario? {
    guard arguments.contains("--ui-testing"),
      let value = arguments.last(where: { $0.hasPrefix(argumentPrefix) })
    else { return nil }
    return .init(rawValue: String(value.dropFirst(argumentPrefix.count)))
  }

  /// Seconds the answer to a send waits, kept under the transport timeout.
  /// Without the argument `enviando` waits 20 s and the others answer at once.
  static func delay(arguments: [String]) -> Duration? {
    guard let value = arguments.last(where: { $0.hasPrefix(delayPrefix) }),
      let seconds = Double(value.dropFirst(delayPrefix.count)), (0...28).contains(seconds)
    else { return nil }
    return .milliseconds(Int(seconds * 1000))
  }

  /// A report typed and sent for the person right after the conversation opens.
  static func automaticSend(arguments: [String]) -> String? {
    guard let value = arguments.last(where: { $0.hasPrefix(sendPrefix) }) else { return nil }
    let text = String(value.dropFirst(sendPrefix.count))
    return text.isEmpty ? nil : text
  }
}

/// One open scenario conversation and everything that keeps it alive.
@MainActor
struct FlowConversationScenarioHost {
  static let authUserID = "90000000-0000-4000-8000-000000000001"

  let scenario: FlowConversationScenario
  let model: FlowConversationModel
  let capture: FlowConversationCaptureCapability
  let server: FlowConversationScenarioServer
  let staging: MediaStagingStore
  let directory: URL

  /// Opened the way `FlowConversationSessionSource` opens the real one:
  /// linked replies, history v3, neutral intake, meal editing and media.
  static func open(
    _ scenario: FlowConversationScenario, delay: Duration? = nil
  ) async throws -> FlowConversationScenarioHost {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "flow-scenario-\(UUID().uuidString.lowercased())", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let server = await FlowConversationScenarioServer(
      scenario: scenario, authUserID: authUserID, delay: delay)
    let host = "\(UUID().uuidString.lowercased()).flow-scenario.invalid"
    FlowConversationScenarioURLProtocol.install(server, host: host)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FlowConversationScenarioURLProtocol.self]
    let lifecycle = FlowConversationScenarioLifecycle(userID: authUserID)
    let transport = MobileAPITransport(
      configuration: try MobileAPIConfiguration(originString: "https://\(host)"),
      sessionLifecycle: lifecycle, session: URLSession(configuration: configuration),
      clock: ContinuousClock())
    let security = FlowConversationScenarioKeychain()
    let staging = MediaStagingStore(
      temporaryDirectory: directory.appendingPathComponent("staging", isDirectory: true))
    let model = try await FlowConversationModel.open(
      transport: transport, lifecycle: lifecycle,
      store: EncryptedConversationOutboxStore(
        directory: directory.appendingPathComponent("outbox", isDirectory: true)),
      keyVault: .init(security: security),
      media: .init(uploader: FlowConversationScenarioUploader(), staging: staging),
      editing: .init(
        store: EncryptedConversationMealEditOutboxStore(
          directory: directory.appendingPathComponent("edits", isDirectory: true)),
        keyVault: .init(
          service: ConversationMealEditOutboxSession.keychainService, security: security)),
      linkedReplies: true, historyVersion: .v3, neutralIntakeEnabled: true)
    return .init(
      scenario: scenario, model: model,
      capture: .init(stager: .init(staging: staging), camera: .synthetic), server: server,
      staging: staging, directory: directory)
  }

  /// Types and sends one report, as the composer's send button does.
  func send(_ text: String) async {
    guard let intake = model.neutralIntake else { return }
    intake.composer = text
    await intake.submit()
  }

  func close() async {
    await model.close()
    try? FileManager.default.removeItem(at: directory)
  }
}

/// The scenario a launch asked for, opened once for the demonstration shell.
@MainActor @Observable
final class FlowConversationScenarioLaunch {
  let scenario: FlowConversationScenario?
  private(set) var host: FlowConversationScenarioHost?
  private(set) var failure: String?
  private var started = false
  private let delay: Duration?
  private let automaticSend: String?

  /// Demo mode only, with the conversational navigation or with the five
  /// tabs opened on the Flow home (`--ui-testing-flow-home`, the navigation
  /// every account has since the design of 22/12); otherwise nothing.
  init(arguments: [String] = ProcessInfo.processInfo.arguments, mode: AppRuntimeMode) {
    let requested =
      mode == .demo
        && (arguments.contains(AppNavigationLayout.previewArgument)
          || arguments.contains(Self.flowHomeArgument))
      ? FlowConversationScenario.resolve(arguments: arguments) : nil
    scenario = requested
    delay = FlowConversationScenario.delay(arguments: arguments)
    automaticSend = FlowConversationScenario.automaticSend(arguments: arguments)
  }

  static let flowHomeArgument = "--ui-testing-flow-home"

  var isOpening: Bool { scenario != nil && host == nil && failure == nil }

  func open() async {
    guard let scenario, !started else { return }
    started = true
    do {
      let opened = try await FlowConversationScenarioHost.open(scenario, delay: delay)
      host = opened
      if let automaticSend {
        Task {
          // As a person would: after the conversation is on screen.
          try? await Task.sleep(for: .milliseconds(1500))
          await opened.send(automaticSend)
        }
      }
    } catch {
      failure = String(describing: error)
    }
  }
}

/// The signed-in session of a scenario: one synthetic lease, never rotated.
actor FlowConversationScenarioLifecycle: SessionLifecycleProviding {
  private let lease: SessionLease
  private var work: Set<UUID> = []

  init(userID: String) {
    lease = SessionLease(userID: userID, generation: 1, bearer: "flow-scenario-synthetic")
  }

  func currentBearerToken() -> String? { lease.bearer }
  func `switch`(to record: AuthenticationSessionRecord) throws {
    throw SessionLifecycleError.sessionSuperseded
  }
  func leaseForRequest() -> SessionLease { lease }
  func refreshAfterUnauthorized(lease: SessionLease) throws -> SessionLease {
    try validate(lease)
    return self.lease
  }
  func validate(_ value: SessionLease) throws {
    guard value.userID == lease.userID, value.generation == lease.generation else {
      throw SessionLifecycleError.sessionSuperseded
    }
  }
  func signOut() -> RemoteRevocationOutcome { .confirmed }
  func beginPatientWork(lease: SessionLease, cancel: @escaping @Sendable () -> Void) throws -> UUID {
    try validate(lease)
    let id = UUID()
    work.insert(id)
    return id
  }
  func finishPatientWork(_ id: UUID) { work.remove(id) }
  func performPatientStateOperation<Value: Sendable>(
    lease: SessionLease, operation: @Sendable () throws -> Value
  ) throws -> Value {
    try validate(lease)
    return try operation()
  }
  func performVisiblePatientStateOperation<Value: Sendable>(
    lease: SessionLease, operation: @MainActor @Sendable () throws -> Value
  ) async throws -> Value {
    try validate(lease)
    return try await MainActor.run(body: operation)
  }
}

/// Outbox keys of a scenario live in memory and never reach the Keychain.
actor FlowConversationScenarioKeychain: KeychainSecurityClient {
  private var values: [String: Data] = [:]
  private func slot(_ descriptor: KeychainItemDescriptor) -> String {
    descriptor.service + "/" + descriptor.account
  }
  func read(_ descriptor: KeychainItemDescriptor) -> KeychainReadResult {
    values[slot(descriptor)].map(KeychainReadResult.data) ?? .notFound
  }
  func update(_ descriptor: KeychainItemDescriptor, data: Data) -> OSStatus {
    values[slot(descriptor)] = data
    return errSecSuccess
  }
  func add(_ descriptor: KeychainItemDescriptor, data: Data) -> OSStatus {
    guard values[slot(descriptor)] == nil else { return errSecDuplicateItem }
    values[slot(descriptor)] = data
    return errSecSuccess
  }
  func delete(_ descriptor: KeychainItemDescriptor) -> OSStatus {
    values.removeValue(forKey: slot(descriptor))
    return errSecSuccess
  }
}

/// The staged file goes nowhere: a scenario has no storage.
struct FlowConversationScenarioUploader: StorageUploading {
  func upload(_ media: StagedMedia, with ticket: MediaUploadTicket) async throws {
    try await Task.sleep(for: .milliseconds(600))
  }
}

/// Hands each request of a scenario host to its stand-in server.
final class FlowConversationScenarioURLProtocol: URLProtocol {
  /// URLSession owns the loader's lifetime; the lock below guards its state.
  private struct Loader: @unchecked Sendable {
    let value: FlowConversationScenarioURLProtocol
  }
  private static let lock = NSLock()
  nonisolated(unsafe) private static var servers: [String: FlowConversationScenarioServer] = [:]
  private let state = NSLock()
  private var stopped = false

  static func install(_ server: FlowConversationScenarioServer, host: String) {
    lock.withLock { servers[host] = server }
  }
  private static func lookup(_ host: String?) -> FlowConversationScenarioServer? {
    lock.withLock { host.flatMap { servers[$0] } }
  }

  override class func canInit(with request: URLRequest) -> Bool {
    request.url?.host?.hasSuffix(".flow-scenario.invalid") == true
  }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let request = self.request
    let loader = Loader(value: self)
    Task {
      let loader = loader.value
      do {
        guard let server = Self.lookup(request.url?.host) else {
          throw URLError(.dataNotAllowed)
        }
        // URLSession may hand the body over as a stream: read the bytes that
        // were actually sent, so the server binds its answer to them.
        var received = request
        if received.httpBody == nil, let stream = received.httpBodyStream {
          stream.open()
          defer { stream.close() }
          var body = Data()
          var buffer = [UInt8](repeating: 0, count: 4096)
          while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count >= 0 else { throw URLError(.cannotDecodeRawData) }
            if count == 0 { break }
            body.append(contentsOf: buffer.prefix(count))
          }
          received.httpBody = body
        }
        let reply = try await server.reply(received)
        guard !loader.state.withLock({ loader.stopped }) else { return }
        guard let url = request.url,
          let response = HTTPURLResponse(
            url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
            headerFields: reply.headers)
        else { throw URLError(.badServerResponse) }
        loader.client?.urlProtocol(loader, didReceive: response, cacheStoragePolicy: .notAllowed)
        loader.client?.urlProtocol(loader, didLoad: reply.body)
        loader.client?.urlProtocolDidFinishLoading(loader)
      } catch {
        guard !loader.state.withLock({ loader.stopped }) else { return }
        loader.client?.urlProtocol(loader, didFailWithError: error)
      }
    }
  }

  override func stopLoading() { state.withLock { stopped = true } }
}
#endif
