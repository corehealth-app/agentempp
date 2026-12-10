import Foundation

struct MobileAPITransport: Sendable {
    private let configuration: MobileAPIConfiguration?
    private let sessionLifecycle: any SessionLifecycleProviding
    private let session: URLSession
    private let clock: any Clock<Duration>
    private let timeout: Duration
    private var responseBodyLimit: Int
    /// The owner/generation are retained; a rotated bearer is read at request time.
    private var boundSession: (userID: String, generation: UInt64)? = nil
    /// Read by routine actions, which the server accepts on its own clock.
    let serverClock: ServerClockEstimate

    /// Public origin metadata only, used to refuse a mismatched clinical
    /// composition before any request or session work begins.
    var configuredOrigin: URL? { configuration?.origin }
    var supportsCurrentClinicalSessionBinding: Bool { !(sessionLifecycle is LegacySessionLifecycleAdapter) }

    init(
        configuration: MobileAPIConfiguration?,
        sessionTokenProvider: any SessionTokenProviding,
        session: URLSession,
        clock: any Clock<Duration>,
        timeout: Duration = .seconds(30),
        responseBodyLimit: Int = 64 * 1_024,
        maximumRetryCount: Int = 1
    ) {
        let lifecycle = LegacySessionLifecycleAdapter(provider: sessionTokenProvider)
        self.init(
            configuration: configuration,
            sessionLifecycle: lifecycle,
            session: session,
            clock: clock,
            timeout: timeout,
            responseBodyLimit: responseBodyLimit
        )
        _ = maximumRetryCount
    }

    init(
        configuration: MobileAPIConfiguration?,
        sessionLifecycle: any SessionLifecycleProviding,
        session: URLSession,
        clock: any Clock<Duration>,
        timeout: Duration = .seconds(30),
        responseBodyLimit: Int = 64 * 1_024,
        serverClock: ServerClockEstimate = ServerClockEstimate()
    ) {
        self.serverClock = serverClock
        self.configuration = configuration
        self.sessionLifecycle = sessionLifecycle
        let sessionConfiguration = session.configuration
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        sessionConfiguration.urlCache = nil
        sessionConfiguration.httpShouldSetCookies = false
        sessionConfiguration.httpCookieStorage = nil
        sessionConfiguration.urlCredentialStorage = nil
        // The session ceilings (idle and total) admit the longest per-request
        // limit; each request is still bounded by its own limit and clock race.
        sessionConfiguration.timeoutIntervalForRequest = Self.seconds(max(timeout, Self.longestRequestTimeout))
        sessionConfiguration.timeoutIntervalForResource = Self.seconds(max(timeout, Self.longestRequestTimeout))
        self.session = URLSession(configuration: sessionConfiguration)
        self.clock = clock
        self.timeout = timeout
        self.responseBodyLimit = responseBodyLimit
    }

    init(
        configuration: MobileAPIConfiguration?,
        sessionTokenProvider: any SessionTokenProviding,
        session: URLSession = .shared
    ) {
        self.init(
            configuration: configuration,
            sessionTokenProvider: sessionTokenProvider,
            session: session,
            clock: ContinuousClock()
        )
    }

    func execute<Response: Decodable & Sendable>(
        _ request: MobileAPIRequest<Response>
    ) async throws -> Response {
        try await executeSuccessEnvelope(request).data
    }

    /// Same path as `execute`, keeping the envelope so read surfaces that
    /// show the server's request ID carry the real one.
    func executeEnvelope<Response: Codable & Sendable>(
        _ request: MobileAPIRequest<Response>
    ) async throws -> MobileResponse<Response> {
        let envelope = try await executeSuccessEnvelope(request)
        return MobileResponse(data: envelope.data, meta: envelope.meta)
    }

    /// Preserves status for protocols where 202 pending is distinct from a
    /// terminal 200 packet. Uses the same auth, cancellation and URL policy.
    func executeHTTP<Response: Decodable & Sendable>(
        _ request: MobileAPIRequest<Response>
    ) async throws -> MobileAPIHTTPResponse<Response> {
        try await executeSuccessEnvelope(request)
    }

    private func executeSuccessEnvelope<Response: Decodable & Sendable>(
        _ request: MobileAPIRequest<Response>
    ) async throws -> MobileAPIHTTPResponse<Response> {
        guard let configuration else {
            throw MobileAPITransportError.unavailableConfiguration
        }
        let requestID = UUID().uuidString.lowercased()
        let lease: SessionLease
        do {
            lease = try await leaseForBoundRequest()
        } catch is CancellationError {
            throw CancellationError()
        } catch SessionLifecycleError.sessionSuperseded {
            throw MobileAPITransportError.sessionSuperseded
        } catch {
            throw MobileAPITransportError.missingSession
        }

        try Task.checkCancellation()
        let firstResult = try await executeAttempt(
            request,
            configuration: configuration,
            requestID: requestID,
            lease: lease
        )
        try request.conversation?.validateResponseProtocol(firstResult.response)
        try request.trainingExecution?.validateResponseProtocol(firstResult.response)
        try request.journeySocial?.validateResponseProtocol(firstResult.response)
        guard firstResult.response.statusCode == 401,
              request.isRetryEligible
        else {
            return try await validatedDecode(
                Response.self,
                result: firstResult,
                lease: lease,
                closedEnvelope: request.conversation != nil || request.trainingExecution != nil || request.journeySocial != nil,
                feedbackPresentation: request.feedbackPresentation,
                intakeMediaProvenance: request.conversation?.intakeMediaProvenance,
                conversationTurns: request.conversationTurns,
                workoutActivities: request.conversation?.requestsWorkoutActivities == true,
                journalActivityGroups: request.conversation?.requestsJournalActivityGroups == true
            )
        }

        let refreshedLease: SessionLease
        do {
            refreshedLease = try await sessionLifecycle
                .refreshAfterUnauthorized(lease: lease)
            try await validateBoundSession(matching: refreshedLease)
        } catch is CancellationError {
            throw CancellationError()
        } catch SessionLifecycleError.sessionSuperseded {
            throw MobileAPITransportError.sessionSuperseded
        } catch {
            return try decode(
                Response.self,
                data: firstResult.data,
                response: firstResult.response,
                closedEnvelope: request.conversation != nil || request.trainingExecution != nil || request.journeySocial != nil,
                feedbackPresentation: request.feedbackPresentation,
                intakeMediaProvenance: request.conversation?.intakeMediaProvenance,
                conversationTurns: request.conversationTurns,
                workoutActivities: request.conversation?.requestsWorkoutActivities == true,
                journalActivityGroups: request.conversation?.requestsJournalActivityGroups == true
            )
        }

        let secondResult = try await executeAttempt(
            request,
            configuration: configuration,
            requestID: requestID,
            lease: refreshedLease
        )
        try request.conversation?.validateResponseProtocol(secondResult.response)
        try request.trainingExecution?.validateResponseProtocol(secondResult.response)
        try request.journeySocial?.validateResponseProtocol(secondResult.response)
        return try await validatedDecode(
            Response.self,
            result: secondResult,
            lease: refreshedLease,
            closedEnvelope: request.conversation != nil || request.trainingExecution != nil || request.journeySocial != nil,
            feedbackPresentation: request.feedbackPresentation,
            intakeMediaProvenance: request.conversation?.intakeMediaProvenance,
            conversationTurns: request.conversationTurns,
                workoutActivities: request.conversation?.requestsWorkoutActivities == true,
                journalActivityGroups: request.conversation?.requestsJournalActivityGroups == true
        )
    }

    private func leaseForBoundRequest() async throws -> SessionLease {
        if let boundSession {
            try await sessionLifecycle.validate(SessionLease(
                userID: boundSession.userID, generation: boundSession.generation, bearer: ""
            ))
        }
        let lease = try await sessionLifecycle.leaseForRequest()
        try await validateBoundSession(matching: lease)
        return lease
    }

    private func validateBoundSession(matching lease: SessionLease) async throws {
        guard let boundSession else { return }
        guard lease.userID == boundSession.userID,
              lease.generation == boundSession.generation else {
            throw SessionLifecycleError.sessionSuperseded
        }
        try await sessionLifecycle.validate(SessionLease(
            userID: boundSession.userID, generation: boundSession.generation, bearer: ""
        ))
    }

    private func validatedDecode<Response: Decodable & Sendable>(
        _ type: Response.Type,
        result: NetworkResult,
        lease: SessionLease,
        closedEnvelope: Bool,
        feedbackPresentation: ConversationFeedbackPresentationSelection?,
        intakeMediaProvenance: ConversationIntakeMediaProvenanceSelection?,
        conversationTurns: Bool,
        workoutActivities: Bool,
        journalActivityGroups: Bool = false
    ) async throws -> MobileAPIHTTPResponse<Response> {
        do {
            try await sessionLifecycle.validate(lease)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MobileAPITransportError.sessionSuperseded
        }
        return try decode(
            type,
            data: result.data,
            response: result.response,
            closedEnvelope: closedEnvelope,
            feedbackPresentation: feedbackPresentation,
            intakeMediaProvenance: intakeMediaProvenance,
            conversationTurns: conversationTurns,
            workoutActivities: workoutActivities,
            journalActivityGroups: journalActivityGroups
        )
    }

    private func executeAttempt<Response: Decodable & Sendable>(
        _ request: MobileAPIRequest<Response>,
        configuration: MobileAPIConfiguration,
        requestID: String,
        lease: SessionLease
    ) async throws -> NetworkResult {
        guard !lease.bearer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MobileAPITransportError.missingSession
        }

        try request.journeySocial?.validate(lease: lease)
        try request.journeySocial?.validate(origin: configuration.origin)
        let url = try request.url(using: configuration)
        guard configuration.approves(url) else {
            throw MobileAPIRequestError.invalidPath
        }

        let attemptTimeout = min(request.timeout ?? timeout, max(timeout, Self.longestRequestTimeout))
        var urlRequest = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
            timeoutInterval: Self.seconds(attemptTimeout)
        )
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue("Bearer \(lease.bearer)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue(requestID, forHTTPHeaderField: "X-Request-Id")
        if request.body != nil {
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if case .required(let key) = request.idempotency {
            urlRequest.setValue(key.value, forHTTPHeaderField: "Idempotency-Key")
        }

        request.conversation?.apply(to: &urlRequest)
        request.trainingExecution?.apply(to: &urlRequest)
        request.journeySocial?.apply(to: &urlRequest)
        if let selection = request.feedbackPresentation {
            urlRequest.setValue(selection.rawValue, forHTTPHeaderField: ConversationFeedbackPresentationSelection.header)
        }
        if request.conversationTurns {
            urlRequest.setValue("1", forHTTPHeaderField: ConversationTurnReplySelection.header)
            // C4: the intake reply can carry the plan suggestion and the swap.
            if request.conversation?.requestsWorkoutActivities == true {
                urlRequest.setValue("1", forHTTPHeaderField: ConversationTurnReplySelection.draftsHeader)
                urlRequest.setValue("1", forHTTPHeaderField: ConversationTurnReplySelection.correctionsHeader)
            }
        }
        if request.conversation?.supportsMealPlacement == true {
            urlRequest.setValue("1", forHTTPHeaderField: "X-Conversation-Meal-Placement")
            // C3: the trash next to the pencil (one food out, with undo).
            urlRequest.setValue("1", forHTTPHeaderField: "X-Conversation-Meal-Item-Removal")
        }
        if request.conversationTurns, case .mealGroup? = request.conversation {
            urlRequest.setValue("1", forHTTPHeaderField: "X-Conversation-Photo-Estimate")
        }
        if let owner = request.conversationMediaOwnerID { urlRequest.setValue(owner.uuidString.lowercased(), forHTTPHeaderField: "X-Conversation-Owner") }
        let preparedRequest = urlRequest
        let redirectDelegate = MobileAPIRedirectDelegate(configuration: configuration, allowsReadRedirects: request.conversation == nil && request.conversationMediaOwnerID == nil && request.trainingExecution == nil && request.journeySocial == nil)
        let cancellationRelay = NetworkTaskCancellationRelay()
        return try await withTaskCancellationHandler {
            let workID: UUID
            do {
                workID = try await sessionLifecycle.beginPatientWork(
                    lease: lease,
                    cancel: cancellationRelay.cancel
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw MobileAPITransportError.sessionSuperseded
            }

            let startGate = NetworkTaskStartGate()
            let networkTask = Task {
                await startGate.waitUntilOpen()
                try Task.checkCancellation()
                return try await withThrowingTaskGroup(of: NetworkResult.self) { group in
                    group.addTask {
                        try await readBounded(
                            preparedRequest,
                            redirectDelegate: redirectDelegate
                        )
                    }
                    group.addTask {
                        try await clock.sleep(for: attemptTimeout)
                        throw MobileAPITransportError.timeout
                    }

                    guard let first = try await group.next() else {
                        throw MobileAPITransportError.network
                    }
                    group.cancelAll()
                    return first
                }
            }
            cancellationRelay.install(networkTask)
            await startGate.open()
            do {
                let result = try await networkTask.value
                await sessionLifecycle.finishPatientWork(workID)
                do {
                    try await sessionLifecycle.validate(lease)
                } catch {
                    throw MobileAPITransportError.sessionSuperseded
                }
                return result
            } catch is CancellationError {
                await sessionLifecycle.finishPatientWork(workID)
                if Task.isCancelled { throw CancellationError() }
                do {
                    try await sessionLifecycle.validate(lease)
                } catch {
                    throw MobileAPITransportError.sessionSuperseded
                }
                throw MobileAPITransportError.network
            } catch let error as MobileAPITransportError {
                await sessionLifecycle.finishPatientWork(workID)
                throw error
            } catch let error as URLError where error.code == .cancelled {
                await sessionLifecycle.finishPatientWork(workID)
                if Task.isCancelled { throw CancellationError() }
                do {
                    try await sessionLifecycle.validate(lease)
                } catch {
                    throw MobileAPITransportError.sessionSuperseded
                }
                throw MobileAPITransportError.network
            } catch let error as URLError where error.code == .timedOut {
                await sessionLifecycle.finishPatientWork(workID)
                throw MobileAPITransportError.timeout
            } catch {
                await sessionLifecycle.finishPatientWork(workID)
                throw MobileAPITransportError.network
            }
        } onCancel: {
            cancellationRelay.cancel()
        }
    }

    private func readBounded(
        _ request: URLRequest,
        redirectDelegate: MobileAPIRedirectDelegate
    ) async throws -> NetworkResult {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(
                for: request,
                delegate: redirectDelegate
            )
        } catch {
            if redirectDelegate.wasRejected {
                throw MobileAPITransportError.redirectNotAllowed
            }
            throw error
        }
        if redirectDelegate.wasRejected {
            throw MobileAPITransportError.redirectNotAllowed
        }
        guard let response = response as? HTTPURLResponse else {
            throw MobileAPITransportError.invalidResponse
        }
        serverClock.record(
            dateHeader: response.value(forHTTPHeaderField: "Date"),
            receivedAt: Date()
        )
        if response.expectedContentLength > Int64(responseBodyLimit) {
            throw MobileAPITransportError.responseTooLarge(limit: responseBodyLimit)
        }

        var data = Data()
        data.reserveCapacity(
            min(max(Int(response.expectedContentLength), 0), responseBodyLimit)
        )
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < responseBodyLimit else {
                throw MobileAPITransportError.responseTooLarge(limit: responseBodyLimit)
            }
            data.append(byte)
        }
        try Task.checkCancellation()
        if redirectDelegate.wasRejected {
            throw MobileAPITransportError.redirectNotAllowed
        }
        return NetworkResult(data: data, response: response)
    }

    private func decode<Response: Decodable & Sendable>(
        _ type: Response.Type,
        data: Data,
        response: HTTPURLResponse,
        closedEnvelope: Bool,
        feedbackPresentation: ConversationFeedbackPresentationSelection?,
        intakeMediaProvenance: ConversationIntakeMediaProvenanceSelection?,
        conversationTurns: Bool,
        workoutActivities: Bool = false,
        journalActivityGroups: Bool = false
    ) throws -> MobileAPIHTTPResponse<Response> {
        let decoder = ConversationFeedbackPresentationSelection.decoder(selection: .negotiated(
            request: feedbackPresentation,
            echo: response.value(forHTTPHeaderField: ConversationFeedbackPresentationSelection.header)))
        ConversationIntakeMediaProvenanceSelection.configure(decoder, selection: .negotiated(
            request: intakeMediaProvenance,
            echo: response.value(forHTTPHeaderField: ConversationIntakeMediaProvenanceSelection.header)))
        ConversationTurnReplySelection.configure(
            decoder, requested: conversationTurns,
            echo: response.value(forHTTPHeaderField: ConversationTurnReplySelection.header),
            drafts: workoutActivities
                ? response.value(forHTTPHeaderField: ConversationTurnReplySelection.draftsHeader) : nil,
            corrections: workoutActivities
                ? response.value(forHTTPHeaderField: ConversationTurnReplySelection.correctionsHeader) : nil)
        ConversationWorkoutActivitiesSelection.configure(
            decoder, requested: workoutActivities,
            echo: response.value(forHTTPHeaderField: ConversationWorkoutActivitiesSelection.header))
        ConversationJournalActivityGroupSelection.configure(
            decoder, requested: journalActivityGroups,
            echo: response.value(forHTTPHeaderField: ConversationJournalActivityGroupSelection.header))
        if (200...299).contains(response.statusCode) {
            do {
                if closedEnvelope {
                    do { _ = try decoder.decode(MobileConversationEnvelopeShape.self, from: data) }
                    catch { throw MobileAPITransportError.invalidResponse }
                }
                let envelope = try decoder.decode(
                    MobileAPISuccessEnvelope<Response>.self,
                    from: data
                )
                guard envelope.meta.apiVersion == "v1",
                      Self.isValidRequestID(envelope.meta.requestID)
                else {
                    throw MobileAPITransportError.invalidResponse
                }
                return MobileAPIHTTPResponse(statusCode: response.statusCode, data: envelope.data, meta: envelope.meta)
            } catch let error as MobileAPITransportError {
                throw error
            } catch {
                throw MobileAPITransportError.decodingFailure
            }
        }

        let payload = try? decoder.decode(MobileAPIErrorEnvelope.self, from: data).error
        let code = Self.safeDiagnosticValue(payload?.code) ?? "http_error"
        let requestID = Self.safeRequestID(payload?.requestID)
            ?? Self.safeRequestID(response.value(forHTTPHeaderField: "X-Request-Id"))
        switch response.statusCode {
        case 401:
            throw MobileAPITransportError.unauthorized(code: code, requestID: requestID)
        case 403:
            throw MobileAPITransportError.forbidden(code: code, requestID: requestID)
        case 409:
            throw MobileAPITransportError.conflict(code: code, requestID: requestID)
        case 422:
            throw MobileAPITransportError.validation(code: code, requestID: requestID)
        case 429:
            throw MobileAPITransportError.rateLimited(code: code, requestID: requestID)
        case 500...599:
            throw MobileAPITransportError.server(
                status: response.statusCode,
                code: code,
                requestID: requestID
            )
        default:
            throw MobileAPITransportError.http(
                status: response.statusCode,
                code: code,
                requestID: requestID
            )
        }
    }

    /// Upper bound for a per-request limit (Flow plan turns; the server allows 300 s).
    static let longestRequestTimeout: Duration = .seconds(180)

    private static func seconds(_ duration: Duration) -> TimeInterval {
        let components = duration.components
        return max(
            Double(components.seconds)
                + Double(components.attoseconds) / 1_000_000_000_000_000_000,
            0.001
        )
    }

    private static func safeRequestID(_ value: String?) -> String? {
        guard let value, isValidRequestID(value) else { return nil }
        return value
    }

    private static func isValidRequestID(_ value: String) -> Bool {
        (8...128).contains(value.count)
            && value.unicodeScalars.allSatisfy { scalar in
                switch scalar.value {
                case 45...46, 48...58, 65...90, 95, 97...122:
                    true
                default:
                    false
                }
            }
    }

    private static func safeDiagnosticValue(_ value: String?) -> String? {
        guard let value,
              (1...96).contains(value.count),
              value.unicodeScalars.allSatisfy({ scalar in
                  switch scalar.value {
                  case 48...57, 65...90, 95, 97...122:
                      true
                  default:
                      false
                  }
              })
        else { return nil }
        return value
    }
}

private struct LegacySessionLifecycleAdapter: SessionLifecycleProviding {
    let provider: any SessionTokenProviding

    func currentBearerToken() async -> String? {
        await provider.currentBearerToken()
    }

    func leaseForRequest() async throws -> SessionLease {
        guard let bearer = await provider.currentBearerToken(),
              !bearer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw SessionLifecycleError.missingSession }
        return SessionLease(userID: "legacy", generation: 0, bearer: bearer)
    }

    func refreshAfterUnauthorized(lease: SessionLease) async throws
        -> SessionLease {
        throw SessionLifecycleError.refreshFailed
    }

    func validate(_ lease: SessionLease) async throws {}
    func signOut() async -> RemoteRevocationOutcome { .unconfirmed }
    func beginPatientWork(
        lease: SessionLease,
        cancel: @escaping @Sendable () -> Void
    ) async throws -> UUID { UUID() }
    func finishPatientWork(_ id: UUID) async {}
}

extension MobileAPITransport: APIClient {
    func send<Response: Decodable & Sendable>(
        _ request: APIRequest<Response>
    ) async throws -> Response {
        let mobileRequest = try MobileAPIRequest<Response>(
            method: request.method,
            path: request.path
        )
        return try await execute(mobileRequest)
    }
}

private struct NetworkResult: Sendable {
    let data: Data
    let response: HTTPURLResponse
}

private actor NetworkTaskStartGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func waitUntilOpen() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll(keepingCapacity: false)
        pending.forEach { $0.resume() }
    }
}

private final class NetworkTaskCancellationRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<NetworkResult, Error>?
    private var isCancelled = false

    func install(_ task: Task<NetworkResult, Error>) {
        let cancelImmediately = lock.withLock {
            self.task = task
            return isCancelled
        }
        if cancelImmediately { task.cancel() }
    }

    func cancel() {
        let task = lock.withLock {
            isCancelled = true
            return self.task
        }
        task?.cancel()
    }
}

private extension MobileAPIRequest {
    var isRetryEligible: Bool {
        guard unauthorizedReplay != .never else { return false }
        if method == .get { return true }
        if case .required = idempotency { return true }
        return false
    }
}

private final class MobileAPIRedirectDelegate: NSObject,
    URLSessionTaskDelegate,
    @unchecked Sendable {
    private let configuration: MobileAPIConfiguration
    private let allowsReadRedirects: Bool
    private let lock = NSLock()
    private var rejected = false

    init(configuration: MobileAPIConfiguration, allowsReadRedirects: Bool) {
        self.configuration = configuration
        self.allowsReadRedirects = allowsReadRedirects
    }

    var wasRejected: Bool {
        lock.withLock { rejected }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let allowedStatusCodes = [301, 302, 303, 307, 308]
        guard allowsReadRedirects, allowedStatusCodes.contains(response.statusCode),
              task.originalRequest?.httpMethod == HTTPMethod.get.rawValue,
              request.httpMethod == HTTPMethod.get.rawValue,
              request.value(forHTTPHeaderField: "Idempotency-Key") == nil,
              let url = request.url,
              configuration.approves(url),
              request.value(forHTTPHeaderField: "Authorization") != nil
        else {
            lock.withLock { rejected = true }
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
    }
}

extension MobileAPITransport {
    /// Copies the transport for one owner/generation. An already-bound copy
    /// retains its original scope even when asked to bind again.
    func scoped(to lease: SessionLease) -> MobileAPITransport {
        guard boundSession == nil else { return self }
        var copy = self
        copy.boundSession = (lease.userID, lease.generation)
        return copy
    }

    /// Plans and plan drafts carry whole weekly schedules; everything else
    /// keeps the default limit.
    static let planResponseBodyLimit = 1_024 * 1_024

    /// The same origin, session lifecycle and rules, accepting a larger
    /// response. Nothing else about the transport changes.
    ///
    /// The copy keeps the same `URLSession`, so its open connections (TLS and
    /// HTTP/2) are reused instead of a new session paying a new handshake on
    /// every repository read.
    func withResponseBodyLimit(_ limit: Int) -> MobileAPITransport {
        var copy = self
        copy.responseBodyLimit = max(limit, responseBodyLimit)
        return copy
    }

    /// Test seam: copies made by this transport share one connection pool.
    func sharesConnections(with other: MobileAPITransport) -> Bool {
        session === other.session
    }

    /// The cover proxy shares this transport's origin, session lifecycle and
    /// URL session, so a bearer only ever travels where JSON requests go.
    /// Nil while the transport itself has no configuration.
    func makeContentCoverByteStream() -> (any ContentCoverByteStreaming)? {
        guard let configuration else { return nil }
        return MobileContentCoverByteStream(
            configuration: configuration,
            sessionLifecycle: sessionLifecycle,
            session: session
        )
    }

    var contentCoverTrustedOrigin: ContentCoverTrustedOrigin? {
        configuration.flatMap { try? ContentCoverTrustedOrigin(validating: $0.origin) }
    }
}

extension MobileAPITransport: CurrentClinicalSessionAuthorizing {
    /// A protocol factory cannot silently inherit a transport already bound
    /// to a different owner/generation or the token-only compatibility adapter.
    func validateOriginalSession(_ lease: SessionLease) async throws {
        guard boundSession != nil, !(sessionLifecycle is LegacySessionLifecycleAdapter) else { throw SessionLifecycleError.sessionSuperseded }
        try Task.checkCancellation()
        try await validateBoundSession(matching: lease)
        try await sessionLifecycle.validate(lease)
        try Task.checkCancellation()
    }

    func validateCurrentClinicalSession() async throws {
        guard boundSession != nil, !(sessionLifecycle is LegacySessionLifecycleAdapter) else {
            throw SessionLifecycleError.sessionSuperseded
        }
        try Task.checkCancellation()
        _ = try await leaseForBoundRequest()
        try Task.checkCancellation()
    }
}
