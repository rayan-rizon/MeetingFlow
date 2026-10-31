import CryptoKit
import Foundation
#if canImport(AuthenticationServices)
import AuthenticationServices
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - SupabaseService

/// Centralized Supabase authentication and API client.
/// Handles sign-in, sign-up, Google/Apple OAuth, session management,
/// and authenticated requests to Edge Functions.
@MainActor
public final class SupabaseService: ObservableObject {

    // MARK: - Singleton

    public static let shared = SupabaseService()

    // MARK: - Configuration

    nonisolated static let projectURL = "https://rapewbvtyyscdjrmpqxc.supabase.co"
    nonisolated private static let anonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InJhcGV3YnZ0eXlzY2Rqcm1wcXhjIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzI4MDc0ODcsImV4cCI6MjA4ODM4MzQ4N30.Xgzchz_WJf7Wen6HSvtIutkgjx3uCMmNc_IRsNphsyY"
    nonisolated private static let redirectURL = "meetingflow://auth/callback"

    /// Region of the project database (Singapore).
    nonisolated static let databaseRegion = "ap-southeast-1"
    /// Canonical proxy endpoint for AI requests (answers, batch STT).
    ///
    /// Pinned to the database's region. Edge Functions otherwise run nearest
    /// the user (Mumbai for South Asia), and every admission check — auth,
    /// plan, rate budget, credit hold — then crossed to Singapore and back:
    /// measured ~250–400ms each, ~1s before the model could start. One extra
    /// hop from the user to Singapore costs far less than four DB round trips.
    nonisolated static let proxyURL = URL(
        string: "\(projectURL)/functions/v1/ai-proxy?forceFunctionRegion=\(databaseRegion)"
    )!
    /// Authenticated streaming relay. The Deepgram credential stays server-side
    /// so a modified desktop client cannot open unmetered provider sockets.
    nonisolated static let fluxRelayURL = URL(string: "\(projectURL)/functions/v1/flux-relay")!
    /// Canonical REST API base URL for direct Supabase table/RPC queries.
    nonisolated static let restURL = "\(projectURL)/rest/v1"

    // MARK: - Published State

    @Published public var isAuthenticated: Bool = false {
        didSet {
            guard isAuthenticated != oldValue else { return }
            softwareActivityTask?.cancel()
            softwareActivityTask = nil
            if isAuthenticated { startSoftwareActivity() }
        }
    }
    @Published public var currentUser: SupabaseUser? = nil
    @Published public var isLoading: Bool = true

    // MARK: - Private

    /// Supabase refresh tokens rotate. Coalescing the network refresh prevents
    /// concurrent launch requests from spending the same refresh token twice.
    private actor TokenRefreshCoordinator {
        private var inFlight: Task<SessionData, Error>?

        func refresh(
            using operation: @escaping @Sendable () async throws -> SessionData
        ) async throws -> SessionData {
            if let inFlight {
                return try await inFlight.value
            }

            let task = Task { try await operation() }
            inFlight = task
            defer { inFlight = nil }
            return try await task.value
        }
    }

    private let session = URLSession.shared
    private let tokenRefreshCoordinator = TokenRefreshCoordinator()
    // These observers run on the main actor — a sign-in, a sign-out and every
    // token refresh. Stores go to a serial background queue so the `securityd`
    // round trip does not hold the UI; deletes drain that queue synchronously,
    // because a sign-out must have landed before the process can exit.
    private var accessToken: String? {
        didSet {
            guard !isApplyingPersistedTokens else { return }
            if let token = accessToken {
                KeychainService.storeAsync(key: "supabase_access_token", value: token)
            } else {
                KeychainService.deleteSyncing(key: "supabase_access_token")
            }
        }
    }
    private var refreshToken: String? {
        didSet {
            guard !isApplyingPersistedTokens else { return }
            if let token = refreshToken {
                KeychainService.storeAsync(key: "supabase_refresh_token", value: token)
            } else {
                KeychainService.deleteSyncing(key: "supabase_refresh_token")
            }
        }
    }
    /// Restoring a persisted session must not write the same tokens back to the
    /// Keychain on the main actor. It also distinguishes an initial restore from
    /// a real sign-in/sign-out mutation that should persist normally.
    private var isApplyingPersistedTokens = false

    /// Set once persisted credentials enter network validation. A slow
    /// `getUser()` or refresh must not look like a sign-out at the watchdog.
    private var sessionValidationStarted = false

    // Retained references for OAuth session (prevent deallocation during flow)
    private var activeAuthSession: Any?
    private var activeAuthContextProvider: Any?

    // MARK: - Init

    private init() {
        startSessionRestoreWatchdog()
        restorePersistedSessionAsynchronously()
    }

    /// Longest the app may sit in its "Connecting…" state before it gives up and
    /// offers sign-in while the Keychain read itself is still unresolved.
    ///
    /// `isLoading` gates the sign-in window, so a restore that never resolves
    /// strands the user on a control bar reading "Connecting…" with no way in.
    /// That is reachable in practice — `SecItemCopyMatching` can wait on
    /// securityd indefinitely after a rebuild or a keychain ACL change, which is
    /// the same hazard `restorePersistedSessionAsynchronously` was written for.
    ///
    /// Armed from `init`, ahead of any credential read, because a watchdog that
    /// lives inside the blocked path never gets scheduled.
    private static let sessionRestoreTimeout: DispatchTimeInterval = .seconds(30)

    private func startSessionRestoreWatchdog() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.sessionRestoreTimeout) { [weak self] in
            guard let self,
                  Self.sessionRestoreWatchdogShouldExpire(
                      isLoading: self.isLoading,
                      sessionValidationStarted: self.sessionValidationStarted
                  ) else { return }
            AppLogger.app.warning("Session restore timed out — presenting sign-in")
            self.currentUser = nil
            self.isAuthenticated = false
            self.isLoading = false
        }
    }

    nonisolated static func sessionRestoreWatchdogShouldExpire(
        isLoading: Bool,
        sessionValidationStarted: Bool
    ) -> Bool {
        isLoading && !sessionValidationStarted
    }

    /// `SecItemCopyMatching` can wait on securityd for a long time after a
    /// rebuild or keychain state change. Initializing this singleton from the
    /// menu bar used to perform that work on the main thread, preventing the
    /// control bar from ever appearing. The app now becomes interactive first;
    /// only the credential read runs off-main.
    private func restorePersistedSessionAsynchronously() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let persistedAccessToken = try? KeychainService.retrieve(key: "supabase_access_token")
            let persistedRefreshToken = try? KeychainService.retrieve(key: "supabase_refresh_token")

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Do not let a delayed keychain result overwrite a session the
                // user completed while it was loading.
                guard Self.shouldApplyPersistedSession(
                    currentAccessToken: self.accessToken,
                    currentRefreshToken: self.refreshToken
                ) else { return }

                self.isApplyingPersistedTokens = true
                self.accessToken = persistedAccessToken
                self.refreshToken = persistedRefreshToken
                self.isApplyingPersistedTokens = false
                self.sessionValidationStarted = persistedAccessToken != nil

                Task { await self.restoreSession() }
            }
        }
    }

    nonisolated static func shouldApplyPersistedSession(
        currentAccessToken: String?,
        currentRefreshToken: String?
    ) -> Bool {
        currentAccessToken == nil && currentRefreshToken == nil
    }

    // MARK: - Auth: Email/Password Sign Up

    public func signUp(email: String, password: String, fullName: String) async throws -> SupabaseUser {
        let body: [String: Any] = [
            "email": email,
            "password": password,
            "data": ["full_name": fullName]
        ]
        let result: AuthResponse = try await post(
            path: "/auth/v1/signup",
            body: body,
            authenticated: false
        )
        if let session = result.session {
            updateSession(session)
        }
        let user = SupabaseUser(from: result)
        await MainActor.run {
            currentUser = user
            isAuthenticated = result.session != nil
        }
        return user
    }

    // MARK: - Auth: Email/Password Sign In

    public func signIn(email: String, password: String) async throws -> SupabaseUser {
        let body: [String: Any] = [
            "email": email,
            "password": password
        ]
        let result: AuthResponse = try await post(
            path: "/auth/v1/token?grant_type=password",
            body: body,
            authenticated: false
        )
        guard let session = result.session else {
            throw SupabaseError.authFailed("No session returned")
        }
        updateSession(session)
        let user = SupabaseUser(from: result)
        await MainActor.run {
            currentUser = user
            isAuthenticated = true
        }
        return user
    }

    // MARK: - Auth: OAuth

    enum OAuthProvider: String, Sendable, CaseIterable {
        case google, apple
    }

    public func signInWithGoogle() async throws {
        try await signIn(with: .google)
    }

    public func signInWithApple() async throws {
        try await signIn(with: .apple)
    }

    private func signIn(with provider: OAuthProvider) async throws {
        // PKCE: the authorization code that comes back is useless without this
        // attempt's verifier, which never leaves the process. Matches Windows.
        let verifier = Self.makeOAuthVerifier()
        guard let url = Self.oauthAuthorizeURL(provider: provider, codeChallenge: Self.oauthChallenge(for: verifier)) else {
            throw SupabaseError.invalidURL
        }

        #if canImport(AuthenticationServices) && os(macOS)
        defer {
            activeAuthSession = nil
            activeAuthContextProvider = nil
        }
        let callbackURL = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            // Run on main actor since ASWebAuthenticationSession presents UI
            DispatchQueue.main.async { [weak self] in
                let session = ASWebAuthenticationSession(
                    url: url,
                    callbackURLScheme: "meetingflow"
                ) { callbackURL, error in
                    if let error = error {
                        if (error as NSError).code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                            continuation.resume(throwing: SupabaseError.authFailed("Sign-in cancelled"))
                        } else {
                            continuation.resume(throwing: error)
                        }
                    } else if let callbackURL = callbackURL {
                        continuation.resume(returning: callbackURL)
                    } else {
                        continuation.resume(throwing: SupabaseError.authFailed("No callback URL"))
                    }
                }
                session.prefersEphemeralWebBrowserSession = false

                // Provide presentation context (required on macOS)
                let contextProvider = AuthPresentationContext()
                session.presentationContextProvider = contextProvider

                // Retain to prevent deallocation
                self?.activeAuthSession = session
                self?.activeAuthContextProvider = contextProvider

                if !session.start() {
                    continuation.resume(throwing: SupabaseError.authFailed("Couldn't open sign-in. Try again."))
                }
            }
        }

        try await handleOAuthCallback(callbackURL, verifier: verifier)
        #else
        throw SupabaseError.authFailed("OAuth not available on this platform")
        #endif
    }

    private func handleOAuthCallback(_ url: URL, verifier: String) async throws {
        let code = try Self.authorizationCode(fromCallback: url)
        let result: AuthResponse = try await post(
            path: "/auth/v1/token?grant_type=pkce",
            body: ["auth_code": code, "code_verifier": verifier],
            authenticated: false
        )
        guard let session = result.session, !session.refresh_token.isEmpty else {
            throw SupabaseError.authFailed("Sign-in returned an incomplete session")
        }
        updateSession(session)

        let user = try await getUser()
        await MainActor.run {
            currentUser = user
            isAuthenticated = true
        }
    }

    // MARK: - Auth: PKCE helpers

    nonisolated static func makeOAuthVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return base64URL(Data(bytes))
    }

    nonisolated static func oauthChallenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    nonisolated static func googleAuthorizeURL(codeChallenge: String) -> URL? {
        oauthAuthorizeURL(provider: .google, codeChallenge: codeChallenge)
    }

    nonisolated static func oauthAuthorizeURL(provider: OAuthProvider, codeChallenge: String) -> URL? {
        guard !codeChallenge.isEmpty else { return nil }
        var components = URLComponents(string: "\(projectURL)/auth/v1/authorize")
        components?.queryItems = [
            URLQueryItem(name: "provider", value: provider.rawValue),
            URLQueryItem(name: "redirect_to", value: redirectURL),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "s256"),
        ]
        return components?.url
    }

    /// The one-use authorization code from a sign-in callback. Callbacks that
    /// carry tokens directly (the old implicit flow) are refused: only a code
    /// redeemed with this attempt's verifier may install a session.
    nonisolated static func authorizationCode(fromCallback url: URL) throws -> String {
        guard url.scheme == "meetingflow", url.host == "auth", url.path == "/callback" else {
            throw SupabaseError.authFailed("Unexpected sign-in callback")
        }
        var params: [String: String] = [:]
        for part in [url.query, url.fragment].compactMap({ $0 }) {
            for item in URLComponents(string: "?" + part)?.queryItems ?? [] {
                guard params[item.name] == nil else {
                    throw SupabaseError.authFailed("Ambiguous sign-in callback")
                }
                params[item.name] = item.value ?? ""
            }
        }
        if let error = params["error"] {
            let description = params["error_description"] ?? ""
            throw SupabaseError.authFailed(description.isEmpty ? error : description)
        }
        guard params["access_token"] == nil, params["refresh_token"] == nil else {
            throw SupabaseError.authFailed("Sign-in callback carried tokens instead of a code")
        }
        guard let code = params["code"], !code.isEmpty else {
            throw SupabaseError.authFailed("Sign-in callback is missing an authorization code")
        }
        return code
    }

    nonisolated private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: - Auth: Delete Account

    /// Permanently deletes the signed-in account on the server (`delete_own_account`
    /// removes the auth user; every user table cascades). The caller wipes local
    /// data afterwards. Refused while a paid subscription is still renewing.
    public func deleteAccount() async throws {
        let token = try await getAccessToken()
        var request = URLRequest(url: URL(string: "\(Self.projectURL)/rest/v1/rpc/delete_own_account")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = Data("{}".utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SupabaseError.networkError("Invalid response")
        }
        guard (200...299).contains(http.statusCode) else {
            throw AccountDeletionError(statusCode: http.statusCode, body: data)
        }
    }

    // MARK: - Auth: Sign Out

    public func signOut() async {
        let _ = try? await post(path: "/auth/v1/logout", body: [:] as [String: String], authenticated: true) as EmptyResponse
        accessToken = nil
        refreshToken = nil
        await MainActor.run {
            currentUser = nil
            isAuthenticated = false
        }
    }

    // MARK: - Auth: Password Reset

    public func resetPassword(email: String) async throws {
        let body = ["email": email]
        let _: EmptyResponse = try await post(
            path: "/auth/v1/recover",
            body: body,
            authenticated: false
        )
    }

    // MARK: - Session Management

    private func restoreSession(retryAttempt: Int = 0) async {
        guard accessToken != nil else {
            await MainActor.run { isLoading = false }
            return
        }

        do {
            // Try to get user with existing token
            let user = try await getUser()
            await MainActor.run {
                currentUser = user
                isAuthenticated = true
                isLoading = false
            }
        } catch {
            // Token expired, try refresh
            do {
                try await refreshSession()
                let user = try await getUser()
                await MainActor.run {
                    currentUser = user
                    isAuthenticated = true
                    isLoading = false
                }
            } catch {
                // Only the server rejecting the session ends it. A launch that
                // is offline, times out or meets an outage used to delete a
                // valid refresh token here and sign the user out for good.
                guard Self.isDefinitiveAuthRejection(error) else {
                    AppLogger.network.warning("Session restore deferred (\(error.localizedDescription, privacy: .public)); retrying")
                    await MainActor.run { isLoading = false }
                    scheduleSessionRestoreRetry(after: retryAttempt)
                    return
                }
                accessToken = nil
                refreshToken = nil
                await MainActor.run {
                    currentUser = nil
                    isAuthenticated = false
                    isLoading = false
                }
            }
        }
    }

    /// Whether an auth failure means the session itself is invalid, as opposed
    /// to the network or the server being unavailable.
    nonisolated static func isDefinitiveAuthRejection(_ error: Error) -> Bool {
        switch error as? SupabaseError {
        case .notAuthenticated, .noRefreshToken, .authFailed:
            return true
        case .apiError(let statusCode, _):
            // 402 is Supabase restricting the whole project (org over its
            // quota): an outage on our side, not this session being invalid.
            // Treating it as a rejection would sign every user out.
            return (400..<500).contains(statusCode) && ![402, 408, 429].contains(statusCode)
        default:
            return false
        }
    }

    private var sessionRestoreRetryTask: Task<Void, Never>?

    /// Backs off to once a minute; stops once signed in or signed out.
    private func scheduleSessionRestoreRetry(after attempt: Int) {
        sessionRestoreRetryTask?.cancel()
        let delay = min(60, 2 << min(attempt, 5))
        sessionRestoreRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, !self.isAuthenticated, self.refreshToken != nil else { return }
            await self.restoreSession(retryAttempt: attempt + 1)
        }
    }

    private func refreshSession() async throws {
        guard let refresh = refreshToken else {
            throw SupabaseError.noRefreshToken
        }

        let refreshedSession = try await tokenRefreshCoordinator.refresh { [weak self, refresh] in
            guard let self else { throw SupabaseError.notAuthenticated }
            return try await self.requestRefreshedSession(refreshToken: refresh)
        }

        // Do not let an old refresh overwrite a sign-in or sign-out that
        // occurred while the request was in flight. A coalesced caller may see
        // the already-installed rotated token and can safely use it.
        guard refreshToken == refresh || refreshToken == refreshedSession.refresh_token else { return }
        updateSession(refreshedSession)
    }

    /// Keeps the broad, type-erased auth response on the main actor and only
    /// sends the immutable token pair back to the refresh coordinator.
    private func requestRefreshedSession(refreshToken: String) async throws -> SessionData {
        let result: AuthResponse = try await post(
            path: "/auth/v1/token?grant_type=refresh_token",
            body: ["refresh_token": refreshToken],
            authenticated: false
        )
        guard let session = result.session else {
            throw SupabaseError.authFailed("Refresh failed")
        }
        return session
    }

    private var softwareActivityTask: Task<Void, Never>?
    private static let softwareInstallationID: String = {
        let key = "software-analytics-installation-id"
        if let stored = UserDefaults.standard.string(forKey: key), UUID(uuidString: stored) != nil { return stored }
        let created = UUID().uuidString.lowercased()
        UserDefaults.standard.set(created, forKey: key)
        return created
    }()

    /// One immediate check-in and then every 15 minutes while signed in.
    /// This reports app presence, never meeting content or hardware identity.
    private func startSoftwareActivity() {
        // Test runners and SwiftPM/debug hosts have their own Bundle.main
        // versions. Only the distributed app may enter production analytics.
        #if DEBUG
        return
        #else
        guard Bundle.main.bundleIdentifier == "com.meetingflow.app" else { return }
        softwareActivityTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isAuthenticated else { return }
                await self.recordSoftwareActivity()
                do { try await Task.sleep(for: .seconds(900)) } catch { return }
            }
        }
        #endif
    }

    private func recordSoftwareActivity() async {
        do {
            let token = try await getAccessToken()
            guard isAuthenticated, !Task.isCancelled else { return }
            let version = AppDiagnostics.appVersion == "—" ? "unknown" : AppDiagnostics.appVersion
            let build = AppDiagnostics.buildNumber == "—" ? "unknown" : AppDiagnostics.buildNumber
            #if arch(arm64)
            let architecture = "arm64"
            #else
            let architecture = "x64"
            #endif
            var request = URLRequest(url: URL(string: "\(Self.projectURL)/rest/v1/rpc/record_software_activity")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 8
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(Self.anonKey, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "p_installation_id": Self.softwareInstallationID, "p_platform": "mac",
                "p_architecture": architecture, "p_version": version, "p_build": build,
                "p_channel": (version.lowercased().contains("beta") || (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? "").contains("beta")) ? "beta" : "stable"
            ])
            let (_, response) = try await session.data(for: request)
            if let status = (response as? HTTPURLResponse)?.statusCode, status >= 400 {
                AppLogger.network.debug("Software activity check-in unavailable (\(status))")
            }
        } catch {
            // Offline, old schema, or expired session: retry next interval.
            // Never block sign-in, meetings, or token recovery on analytics.
        }
    }

    private var countryCaptureToken: String?

    /// Best effort through Cloudflare, which supplies trusted request geolocation.
    /// Keep this independent of authentication success and retry on a later session.
    private func captureAccountCountryIfNeeded() {
        guard let token = accessToken, countryCaptureToken != token else { return }
        countryCaptureToken = token
        Task {
            var request = URLRequest(url: URL(string: "https://www.meetingflowapp.com/api/account/country")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 8
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let result = try JSONDecoder().decode(CountryCaptureResult.self, from: data)
                guard (response as? HTTPURLResponse)?.statusCode == 200, result.captured else {
                    if countryCaptureToken == token { countryCaptureToken = nil }
                    return
                }
            } catch {
                if countryCaptureToken == token { countryCaptureToken = nil }
            }
        }
    }

    private struct CountryCaptureResult: Decodable { let captured: Bool }

    private func updateSession(_ session: SessionData) {
        accessToken = session.access_token
        refreshToken = session.refresh_token
        captureAccountCountryIfNeeded()
    }

    /// Clear the cached access token so the next `getAccessToken()` call forces a session refresh.
    /// Use this to recover from 401 errors without exposing the private `refreshSession()` method.
    public func invalidateCachedToken() {
        accessToken = nil
    }

    // MARK: - User

    public func getUser() async throws -> SupabaseUser {
        let result: UserResponse = try await get(path: "/auth/v1/user", authenticated: true)
        captureAccountCountryIfNeeded()
        return SupabaseUser(id: result.id, email: result.email, fullName: result.user_metadata?["full_name"] as? String, avatarURL: result.user_metadata?["avatar_url"] as? String)
    }

    public func updateUserMetadata(metadata: [String: Any]) async throws -> SupabaseUser {
        let body: [String: Any] = ["data": metadata]
        let result: UserResponse = try await put(path: "/auth/v1/user", body: body)
        let updatedUser = SupabaseUser(id: result.id, email: result.email, fullName: result.user_metadata?["full_name"] as? String, avatarURL: result.user_metadata?["avatar_url"] as? String)
        
        await MainActor.run {
            self.currentUser = updatedUser
        }
        
        return updatedUser
    }

    // MARK: - Authenticated Edge Function Calls

    /// Make an authenticated POST request to a Supabase Edge Function.
    /// Automatically retries once with a refreshed token on any auth failure.
    public func callEdgeFunction<T: Decodable>(
        name: String,
        body: [String: Any]? = nil,
        headers: [String: String] = [:]
    ) async throws -> T {
        return try await callEdgeFunctionOnce(name: name, body: body, headers: headers, refreshIfNeeded: true)
    }

    private func callEdgeFunctionOnce<T: Decodable>(
        name: String,
        body: [String: Any]?,
        headers: [String: String],
        refreshIfNeeded: Bool
    ) async throws -> T {
        // 1. Get a fresh, valid token (refreshes proactively if near expiry)
        let token = try await getAccessToken()

        // 2. Build request directly — no ambiguity about which token wins
        let url = URL(string: "\(Self.projectURL)/functions/v1/\(name)")!
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        if let body = body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else {
            request.httpMethod = "GET"
        }

        // 3. Execute
        let (data, response) = try await session.data(for: request)
        let httpResponse = response as? HTTPURLResponse
        let statusCode = httpResponse?.statusCode ?? 0

        // 4. On auth failure, refresh once and retry
        if (statusCode == 401 || statusCode == 403) && refreshIfNeeded {
            AppLogger.network.warning("Edge function '\(name)' returned \(statusCode) — refreshing token and retrying...")
            try await refreshSession()
            return try await callEdgeFunctionOnce(name: name, body: body, headers: headers, refreshIfNeeded: false)
        }

        // 5. Validate status and decode
        try validateResponse(response, data: data)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch let decodeError {
            let body = String(data: data, encoding: .utf8) ?? "<unreadable>"
            AppLogger.network.error("Edge function '\(name)' decode error: \(decodeError). Body: \(body, privacy: .public)")
            throw decodeError
        }
    }

    /// Get current access token for direct API proxy calls.
    /// Automatically refreshes the session if the token is missing or expired.
    public func getAccessToken() async throws -> String {
        if let token = accessToken, !isTokenExpired(token) {
            // Refresh ahead of expiry, off the answer's path: waiting until the
            // token had lapsed put the ~1.7 s refresh in front of the first
            // answer after it (2026-10-27). The proxy warm-up calls this every
            // few seconds during a meeting, so the token never lapses mid-meeting.
            if isTokenExpired(token, within: Self.backgroundRefreshLeadSeconds) {
                refreshAheadOfExpiry()
            }
            return token
        }
        // Try refreshing the session to get a new token
        AppLogger.network.info("Access token missing or expired — attempting session refresh...")
        try await refreshSession()
        guard let token = accessToken else {
            throw SupabaseError.notAuthenticated
        }
        return token
    }

    #if DEBUG
    /// Installs an in-memory session for opt-in integration tests without reading,
    /// replacing, or deleting the signed app's Keychain items.
    func installEphemeralTestSession(accessToken: String, refreshToken: String?) async {
        isApplyingPersistedTokens = true
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        isApplyingPersistedTokens = false
        await restoreSession()
    }
    #endif

    /// Get the anon key for API calls.
    nonisolated public static func getAnonKey() -> String { anonKey }

    /// How long before expiry a still-valid token is refreshed in the background.
    private static let backgroundRefreshLeadSeconds: TimeInterval = 300
    private var aheadOfExpiryRefresh: Task<Void, Never>?

    private func refreshAheadOfExpiry() {
        guard aheadOfExpiryRefresh == nil else { return }
        aheadOfExpiryRefresh = Task { [weak self] in
            do {
                try await self?.refreshSession()
            } catch {
                // The token is still valid; the next call retries, and an
                // expired token falls back to the inline refresh.
                AppLogger.network.info("Background token refresh failed: \(error.localizedDescription, privacy: .public)")
            }
            self?.aheadOfExpiryRefresh = nil
        }
    }

    /// Checks if a JWT token is expired (or will expire in the next 60 seconds).
    private func isTokenExpired(_ token: String, within leadSeconds: TimeInterval = 60) -> Bool {
        let parts = token.components(separatedBy: ".")
        guard parts.count == 3 else { return true }
        var base64 = parts[1]
        base64 = base64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        // Base64 needs length multiple of 4
        let remainder = base64.count % 4
        if remainder != 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        guard let data = Data(base64Encoded: base64),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
        // JSONSerialization decodes JSON integers as Int (not Double/TimeInterval)
        // so we must handle both Int and Double
        let expInterval: TimeInterval
        if let expInt = payload["exp"] as? Int {
            expInterval = TimeInterval(expInt)
        } else if let expDouble = payload["exp"] as? Double {
            expInterval = expDouble
        } else {
            return true
        }
        // Treat the token as expired `leadSeconds` early (60 s by default) to give buffer.
        return Date().timeIntervalSince1970 > (expInterval - leadSeconds)
    }

    // MARK: - Database Queries

    public func fetchSubscription() async throws -> UserSubscriptionResponse {
        return try await get(
            path: "/rest/v1/user_subscriptions?select=*,subscription_plans(*)&limit=1",
            authenticated: true
        )
    }

    public func fetchUsageSummary(subscriptionPeriodStart: String? = nil) async throws -> [UsageSummaryRow] {
        let periodStart: String
        if let subStart = subscriptionPeriodStart {
            periodStart = subStart
        } else {
            periodStart = ISO8601DateFormatter().string(from: Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date()))!)
        }
        
        // Properly URL encode the '+' in timezone offsets so PostgREST doesn't parse it as a space
        let encodedStart = periodStart.replacingOccurrences(of: "+", with: "%2B")
        
        return try await get(
            path: "/rest/v1/usage_summaries?user_id=eq.\(currentUser?.id ?? "")&period_start=gte.\(encodedStart)&order=period_start.desc&limit=1",
            authenticated: true
        )
    }

    public func fetchPlans() async throws -> [PlanRow] {
        return try await get(
            path: "/rest/v1/subscription_plans?is_active=eq.true&order=sort_order",
            authenticated: false
        )
    }

    public func fetchCreditPackBalance() async throws -> [CreditPackBalanceRow] {
        guard let userId = currentUser?.id else { throw SupabaseError.notAuthenticated }
        return try await get(
            path: "/rest/v1/credit_pack_balances?user_id=eq.\(userId)&select=available_credits&limit=1",
            authenticated: true
        )
    }

    /// What the server will actually enforce right now: plan (after any
    /// payment grace), the current monthly window, and every balance. Clients
    /// derive nothing about entitlement on their own from this point on.
    public func fetchCreditStatus() async throws -> CreditStatusRow? {
        let rows: [CreditStatusRow] = try await post(
            path: "/rest/v1/rpc/get_my_credit_status",
            body: [String: Any](),
            authenticated: true
        )
        return rows.first
    }

    /// Whether a Credit Boost pack is bought automatically when about ten
    /// minutes of credits are left, which pack, and how many this month.
    public func fetchAutoTopUp() async throws -> AutoTopUpStatus {
        try await post(path: "/rest/v1/rpc/get_my_auto_top_up", body: [String: Any](), authenticated: true)
    }

    /// Turning it on records consent and clears a pause; the server refuses Free.
    public func setAutoTopUp(enabled: Bool, packId: String) async throws -> AutoTopUpStatus {
        try await post(
            path: "/rest/v1/rpc/set_my_auto_top_up",
            body: ["p_enabled": enabled, "p_pack_id": packId],
            authenticated: true
        )
    }

    /// Why this device may not spend Free credits on this account (one Free
    /// account per device per month, no disposable or aliased mailboxes), or
    /// nil when it may — always nil on a paid plan.
    public func fetchFreeAdmissionRefusal() async throws -> String? {
        let verdict: String? = try await post(
            path: "/rest/v1/rpc/check_my_free_admission",
            body: ["p_device_id": DeviceIdentity.identifier],
            authenticated: true
        )
        return verdict
    }

    public func fetchCreditPacks() async throws -> [CreditPackRow] {
        return try await get(
            path: "/rest/v1/credit_packs?is_active=eq.true&select=id,name,credits,credits_bdt,price_usd_cents,price_bdt_cents,stripe_price_id_usd,stripe_price_id_bdt,sort_order&order=sort_order",
            authenticated: false
        )
    }

    public func insertUserSession(
        sessionID: UUID = UUID(),
        meetingType: String,
        questionCount: Int,
        durationMinutes: Int,
        startedAt: Date?,
        endedAt: Date,
        summary: String? = nil
    ) async throws {
        guard currentUser != nil else { throw SupabaseError.notAuthenticated }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var body: [String: Any] = [
            "p_client_session_id": sessionID.uuidString.lowercased(),
            "p_meeting_type": meetingType,
            "p_question_count": max(0, questionCount),
            "p_duration_minutes": max(0, durationMinutes),
            "p_ended_at": formatter.string(from: endedAt)
        ]

        if let startedAt {
            body["p_started_at"] = formatter.string(from: startedAt)
        } else {
            body["p_started_at"] = NSNull()
        }

        if let summary {
            let compactSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !compactSummary.isEmpty {
                body["p_summary"] = String(compactSummary.prefix(500))
            }
        }
        if body["p_summary"] == nil { body["p_summary"] = NSNull() }

        let _: String = try await post(
            path: "/rest/v1/rpc/record_user_session",
            body: body,
            authenticated: true
        )
    }

    public func updateProfile(countryCode: String, currency: String) async throws {
        guard let userId = currentUser?.id else { throw SupabaseError.notAuthenticated }
        let _: EmptyResponse = try await patch(
            path: "/rest/v1/profiles?id=eq.\(userId)",
            body: ["country_code": countryCode, "currency": currency]
        )
    }

    /// Claims one opaque server-side profile slot. Profile contents stay local;
    /// the database trigger derives the live plan and enforces its slot count.
    func readBasicSync(userID: String) async throws -> [BasicSyncRecord] {
        _ = try await getAccessToken()
        guard currentUser?.id == userID else { throw SupabaseError.notAuthenticated }
        return try await post(path: "/rest/v1/rpc/read_basic_sync", body: [:], authenticated: true)
    }

    func writeBasicSync(userID: String, key: String, revision: Int, payload: [String: SyncValue], deleted: Bool) async throws -> BasicSyncRecord {
        _ = try await getAccessToken()
        guard currentUser?.id == userID else { throw SupabaseError.notAuthenticated }
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(payload))
        return try await post(path: "/rest/v1/rpc/write_basic_sync", body: [
            "p_key": key, "p_expected_revision": revision, "p_payload": object, "p_deleted": deleted
        ], authenticated: true)
    }

    public func claimSavedProfileSlot(profileID: UUID) async throws {
        guard let userId = currentUser?.id, let token = accessToken else {
            throw SupabaseError.notAuthenticated
        }

        var request = URLRequest(url: URL(string: "\(Self.restURL)/saved_profile_slots")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("resolution=ignore-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "user_id": userId,
            "profile_id": profileID.uuidString.lowercased(),
        ])

        let (data, response) = try await session.data(for: request)
        do {
            try validateResponse(response, data: data)
        } catch let SupabaseError.apiError(_, message) where message.contains("P0003") || message.localizedCaseInsensitiveContains("profile limit") {
            throw SavedProfileSlotError.limitReached
        }
    }

    public func releaseSavedProfileSlot(profileID: UUID) async {
        guard let userId = currentUser?.id, let token = accessToken,
              let url = URL(string: "\(Self.restURL)/saved_profile_slots?user_id=eq.\(userId)&profile_id=eq.\(profileID.uuidString.lowercased())") else {
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue(Self.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        do {
            let (data, response) = try await session.data(for: request)
            try validateResponse(response, data: data)
        } catch {
            AppLogger.network.warning("Could not release saved profile slot: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Networking Helpers

    private func get<T: Decodable>(path: String, authenticated: Bool, extraHeaders: [String: String] = [:]) async throws -> T {
        var request = URLRequest(url: URL(string: "\(Self.projectURL)\(path)")!)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.anonKey, forHTTPHeaderField: "apikey")
        if authenticated, let token = accessToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (key, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let (data, response) = try await session.data(for: request)
        try validateResponse(response, data: data)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func post<T: Decodable>(path: String, body: Any, authenticated: Bool, extraHeaders: [String: String] = [:]) async throws -> T {
        var request = URLRequest(url: URL(string: "\(Self.projectURL)\(path)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.anonKey, forHTTPHeaderField: "apikey")
        if authenticated, let token = accessToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (key, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        try validateResponse(response, data: data)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func patch<T: Decodable>(path: String, body: Any) async throws -> T {
        var request = URLRequest(url: URL(string: "\(Self.projectURL)\(path)")!)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        if let token = accessToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        try validateResponse(response, data: data)
        if data.isEmpty {
            if let empty = EmptyResponse() as? T { return empty }
            throw SupabaseError.networkError("Unexpected empty response from \(path)")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func put<T: Decodable>(path: String, body: Any) async throws -> T {
        var request = URLRequest(url: URL(string: "\(Self.projectURL)\(path)")!)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.anonKey, forHTTPHeaderField: "apikey")
        if let token = accessToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        try validateResponse(response, data: data)
        if data.isEmpty {
            if let empty = EmptyResponse() as? T { return empty }
            throw SupabaseError.networkError("Unexpected empty response from \(path)")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func validateResponse(_ response: URLResponse, data: Data) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SupabaseError.networkError("Invalid response")
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
            if httpResponse.statusCode == 401 {
                throw SupabaseError.notAuthenticated
            }
            throw SupabaseError.apiError(statusCode: httpResponse.statusCode, message: errorBody)
        }
    }
}

public enum AccountDeletionError: LocalizedError, Sendable {
    case activeSubscription
    case adminAccount
    case notAuthenticated
    case failed(statusCode: Int, detail: String)

    var shouldContactSupport: Bool {
        if case .failed(let statusCode, _) = self { return statusCode >= 500 }
        return false
    }

    init(statusCode: Int, body: Data) {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let code = object?["code"] as? String
        let message = (object?["message"] as? String) ?? ""
        if code == "P0004" || message.contains("cancel your subscription") {
            self = .activeSubscription
        } else if message.contains("admin role") {
            self = .adminAccount
        } else if statusCode == 401 || message == "not authenticated" {
            self = .notAuthenticated
        } else {
            self = .failed(statusCode: statusCode, detail: message.isEmpty ? "HTTP \(statusCode)" : message)
        }
    }

    public var errorDescription: String? {
        switch self {
        case .activeSubscription:
            return "Cancel your subscription first (Subscription → Manage), then delete the account."
        case .adminAccount:
            return "Admin accounts can't be deleted from the app. Remove the admin role first."
        case .notAuthenticated:
            return "Your session expired. Sign in again, then delete the account."
        case .failed:
            return "Couldn’t confirm account deletion. Check your account before trying again."
        }
    }
}

public enum SavedProfileSlotError: LocalizedError, Sendable {
    case limitReached

    public var errorDescription: String? {
        "Your current plan has no saved profile slots left. Delete a profile or upgrade your plan."
    }
}

// MARK: - Models

public struct SupabaseUser: Codable, Identifiable, Sendable {
    public let id: String
    public let email: String?
    public let fullName: String?
    public let avatarURL: String?
}

extension SupabaseUser {
    init(from response: AuthResponse) {
        self.id = response.user?.id ?? response.id ?? ""
        self.email = response.user?.email ?? response.email
        self.fullName = response.user?.user_metadata?["full_name"] as? String
        self.avatarURL = response.user?.user_metadata?["avatar_url"] as? String
    }
}

struct AuthResponse: Decodable {
    let id: String?
    let email: String?
    let session: SessionData?
    let user: UserResponse?

    enum CodingKeys: String, CodingKey {
        case id, email, session, user
        case access_token, refresh_token
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        email = try container.decodeIfPresent(String.self, forKey: .email)
        user = try container.decodeIfPresent(UserResponse.self, forKey: .user)
        
        // Handle both nested and flat structures
        if let access = try container.decodeIfPresent(String.self, forKey: .access_token) {
            let refresh = try container.decodeIfPresent(String.self, forKey: .refresh_token) ?? ""
            session = SessionData(access_token: access, refresh_token: refresh)
        } else {
            session = try container.decodeIfPresent(SessionData.self, forKey: .session)
        }
    }
}

struct SessionData: Codable, Sendable {
    let access_token: String
    let refresh_token: String
}

struct UserResponse: Codable {
    let id: String
    let email: String?
    let user_metadata: [String: AnyCodable]?
}

struct EmptyResponse: Codable {}

// Flexible JSON value wrapper
struct AnyCodable: Codable {
    let value: Any

    init(_ value: Any) { self.value = value }
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let s = try? container.decode(String.self) { value = s }
        else if let i = try? container.decode(Int.self) { value = i }
        else if let d = try? container.decode(Double.self) { value = d }
        else if let b = try? container.decode(Bool.self) { value = b }
        else { value = "" }
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let s = value as? String { try container.encode(s) }
        else if let i = value as? Int { try container.encode(i) }
        else if let d = value as? Double { try container.encode(d) }
        else if let b = value as? Bool { try container.encode(b) }
    }
}

// MARK: - Database Row Types

public struct UserSubscriptionResponse: Codable {
    public let plan_id: String
    public let status: String
    public let current_period_end: String?
    public let current_period_start: String?
    public let cancel_at_period_end: Bool?
}

public struct UsageSummaryRow: Codable {
    public let total_minutes: Double
    /// Total credits consumed this billing period.
    /// Optional for backward compatibility with older DB rows that don't have this column yet.
    public let total_credits: Double
    public let total_requests: Int
    public let total_tokens_in: Int64?
    public let total_tokens_out: Int64?
    public let period_start: String

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        total_minutes   = try c.decodeIfPresent(Double.self, forKey: .total_minutes) ?? 0
        total_credits   = try c.decodeIfPresent(Double.self, forKey: .total_credits) ?? 0
        total_requests  = try c.decodeIfPresent(Int.self,    forKey: .total_requests) ?? 0
        total_tokens_in = try c.decodeIfPresent(Int64.self,  forKey: .total_tokens_in)
        total_tokens_out = try c.decodeIfPresent(Int64.self, forKey: .total_tokens_out)
        period_start    = try c.decode(String.self, forKey: .period_start)
    }
}

public struct PlanRow: Codable, Sendable {
    public let id: String
    public let name: String
    public let price_usd_annual_cents: Int?
    public let price_usd_cents: Int
    public let price_bdt_cents: Int
    /// Credit budget for this plan. -1 = unlimited.
    /// Optional for backward compat — falls back to a minutes-derived estimate if absent.
    public let credit_limit: Int
    public let credit_limit_bdt: Int?
    public let usage_limit_minutes: Int
    public let max_rpm: Int
    public let allowed_models: [String]
    public let max_languages: Int
    public let max_history_sessions: Int
    public let max_profiles: Int
    public let ai_insights_enabled: Bool
    public let features: [String: Bool]?
    /// Which multimodal path this plan reaches: "none", "basic" (the default
    /// vision model) or "advanced" (the sharper vision model too). The server enforces
    /// it; this copy exists so the UI can disable a control rather than let the
    /// user press it and receive a 403.
    public let vision_tier: String
    /// Screen captures a month on top of `vision_tier`; -1 means no cap. Free
    /// gets five. The server counts them and refuses the next one.
    public let monthly_capture_limit: Int
    public let stripe_price_id_usd: String?
    public let stripe_price_id_bdt: String?
    public let stripe_price_id_usd_annual: String?
    public let stripe_price_id_bdt_annual: String?
    public let sort_order: Int

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id                          = try c.decode(String.self,   forKey: .id)
        name                        = try c.decode(String.self,   forKey: .name)
        price_usd_annual_cents      = try c.decodeIfPresent(Int.self, forKey: .price_usd_annual_cents)
        price_usd_cents             = try c.decode(Int.self,      forKey: .price_usd_cents)
        price_bdt_cents             = try c.decode(Int.self,      forKey: .price_bdt_cents)
        credit_limit_bdt            = try c.decodeIfPresent(Int.self, forKey: .credit_limit_bdt)
        usage_limit_minutes         = try c.decode(Int.self,      forKey: .usage_limit_minutes)
        max_rpm                     = try c.decodeIfPresent(Int.self, forKey: .max_rpm) ?? 10
        allowed_models              = try c.decode([String].self, forKey: .allowed_models)
        max_languages               = try c.decode(Int.self,      forKey: .max_languages)
        max_history_sessions        = try c.decode(Int.self,      forKey: .max_history_sessions)
        max_profiles                = try c.decodeIfPresent(Int.self, forKey: .max_profiles) ?? 1
        ai_insights_enabled         = try c.decodeIfPresent(Bool.self, forKey: .ai_insights_enabled) ?? false
        features                    = try c.decodeIfPresent([String: Bool].self, forKey: .features)
        // Absent on a database that predates multimodal tiering. Defaulting to
        // "none" fails closed: the worst outcome is a paid user seeing the
        // upgrade prompt until the column lands, not a free user reaching a
        // paid model.
        vision_tier                 = try c.decodeIfPresent(String.self, forKey: .vision_tier) ?? "none"
        monthly_capture_limit       = try c.decodeIfPresent(Int.self, forKey: .monthly_capture_limit) ?? -1
        stripe_price_id_usd         = try c.decodeIfPresent(String.self, forKey: .stripe_price_id_usd)
        stripe_price_id_bdt         = try c.decodeIfPresent(String.self, forKey: .stripe_price_id_bdt)
        stripe_price_id_usd_annual  = try c.decodeIfPresent(String.self, forKey: .stripe_price_id_usd_annual)
        stripe_price_id_bdt_annual  = try c.decodeIfPresent(String.self, forKey: .stripe_price_id_bdt_annual)
        sort_order                  = try c.decodeIfPresent(Int.self, forKey: .sort_order) ?? 0
        // credit_limit: use DB value if present, else derive from usage_limit_minutes
        if let cl = try c.decodeIfPresent(Int.self, forKey: .credit_limit) {
            credit_limit = cl
        } else {
            // Only a database that predates `credit_limit` lands here. Use the
            // current allowances; derive anything else from the minute estimate.
            switch id {
            case "free":      credit_limit = 120
            case "starter":   credit_limit = 1000
            case "pro":       credit_limit = 2500
            case "unlimited": credit_limit = 5000
            default:
                credit_limit = usage_limit_minutes < 0
                    ? -1
                    : Int(Double(usage_limit_minutes) * AppConfig.estimatedMixedCreditsPerMinute)
            }
        }
    }

    // Memberwise init for fallback plan construction
    public init(
        id: String, name: String,
        price_usd_cents: Int, price_bdt_cents: Int,
        credit_limit: Int, credit_limit_bdt: Int? = nil, usage_limit_minutes: Int,
        max_rpm: Int, allowed_models: [String],
        max_languages: Int, max_history_sessions: Int,
        max_profiles: Int = 1, ai_insights_enabled: Bool = false,
        features: [String: Bool]?,
        vision_tier: String = "none",
        monthly_capture_limit: Int = -1,
        stripe_price_id_usd: String?, stripe_price_id_bdt: String?,
        stripe_price_id_usd_annual: String?, stripe_price_id_bdt_annual: String?,
        sort_order: Int, price_usd_annual_cents: Int? = nil
    ) {
        self.price_usd_annual_cents = price_usd_annual_cents
        self.id = id; self.name = name
        self.price_usd_cents = price_usd_cents; self.price_bdt_cents = price_bdt_cents
        self.credit_limit = credit_limit; self.credit_limit_bdt = credit_limit_bdt; self.usage_limit_minutes = usage_limit_minutes
        self.max_rpm = max_rpm; self.allowed_models = allowed_models
        self.max_languages = max_languages; self.max_history_sessions = max_history_sessions
        self.max_profiles = max_profiles; self.ai_insights_enabled = ai_insights_enabled
        self.features = features
        self.vision_tier = vision_tier
        self.monthly_capture_limit = monthly_capture_limit
        self.stripe_price_id_usd = stripe_price_id_usd; self.stripe_price_id_bdt = stripe_price_id_bdt
        self.stripe_price_id_usd_annual = stripe_price_id_usd_annual; self.stripe_price_id_bdt_annual = stripe_price_id_bdt_annual
        self.sort_order = sort_order
    }

    /// Annual price in USD cents (exact Stripe price matching).
    public var annualPriceUsdCents: Int {
        price_usd_annual_cents ?? FallbackBillingCatalogue.shared.annualTotalUsdCents(fromMonthly: price_usd_cents)
    }
}

/// Row returned by `get_my_credit_status()`. Nullable numbers mean "unmetered".
/// `get_my_auto_top_up` / `set_my_auto_top_up`.
public struct AutoTopUpStatus: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var pack_id: String
    /// `card_declined`, `authentication_required`, `no_saved_card` or `plan_ended`.
    public var paused_reason: String?
    public var used_this_month: Int
    public var monthly_limit: Int
    public var threshold_credits: Double

    public var isActive: Bool { enabled && paused_reason == nil && used_this_month < monthly_limit }
    public var hasReachedMonthlyLimit: Bool { enabled && used_this_month >= monthly_limit }

    /// What the person needs to know when it stopped on its own.
    public var pauseExplanation: String? {
        switch paused_reason {
        case "card_declined": return "Paused: your card was declined. Update it, then turn auto top-up on again."
        case "authentication_required": return "Paused: your bank asked to confirm a payment. Turn it on again to retry next time."
        case "no_saved_card": return "Paused: there's no card on file. Add one in Manage billing, then turn it on again."
        case "plan_ended": return "Paused: auto top-up needs a paid plan."
        default:
            return hasReachedMonthlyLimit ? "Used \(monthly_limit) of \(monthly_limit) this month. It resumes next month." : nil
        }
    }
}

public struct CreditStatusRow: Codable, Equatable {
    public let plan_id: String
    public let subscription_status: String?
    public let in_payment_grace: Bool
    public let grace_ends_at: String?
    public let period_start: String
    public let resets_at: String
    public let credit_limit: Int
    public let credits_used: Double
    public let allowance_remaining: Double?
    public let pack_credits: Double
    public let overdraft_credits: Double
    public let overdraft_limit: Double
    public let total_available: Double?
    public let is_exhausted: Bool

    /// A live meeting may keep going on this much before it has to stop.
    public var meetingOverdraftRemaining: Double {
        max(0, overdraft_limit - overdraft_credits)
    }

    public var resetsAtDate: Date? { Self.parse(resets_at) }
    public var graceEndsAtDate: Date? { grace_ends_at.flatMap(Self.parse) }

    static func parse(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

public struct CreditPackBalanceRow: Codable {
    public let available_credits: Double
}

public struct CreditPackRow: Codable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let credits: Int
    public let credits_bdt: Int
    public let price_usd_cents: Int
    public let price_bdt_cents: Int
    public let stripe_price_id_usd: String?
    public let stripe_price_id_bdt: String?
    public let sort_order: Int
}

// MARK: - Errors

public enum SupabaseError: Error, LocalizedError {
    case authFailed(String)
    case notAuthenticated
    case noRefreshToken
    case invalidURL
    case networkError(String)
    case apiError(statusCode: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case .authFailed(let msg): return "Authentication failed: \(msg)"
        case .notAuthenticated: return "Please sign in to continue."
        case .noRefreshToken: return "Session expired. Please sign in again."
        case .invalidURL: return "Invalid URL."
        case .networkError(let msg): return "Network error: \(msg)"
        case .apiError(let code, let msg): return "API error (\(code)): \(msg)"
        }
    }

    /// What a signed-out person should actually read.
    ///
    /// `errorDescription` is for logs and interpolates whatever the auth API
    /// returned — which reaches the sign-in form as "API error (400): {...}" or
    /// a raw `NSError` description. GoTrue's own strings are terse and
    /// occasionally alarming ("Invalid login credentials"), so the ones users
    /// actually hit are translated here into something that says what to do next.
    public var userFacingMessage: String {
        switch self {
        case .notAuthenticated:
            return "Please sign in to continue."
        case .noRefreshToken:
            return "Your session expired. Sign in again to continue."
        case .invalidURL:
            return "Couldn't reach the sign-in service. Check your connection and try again."
        case .networkError:
            return "Couldn't reach the server. Check your internet connection and try again."
        case .authFailed(let raw), .apiError(_, let raw):
            return Self.friendlyAuthMessage(raw)
        }
    }

    /// Map the auth service's own wording onto copy that tells the user what to do.
    /// Matching is on substrings because the upstream strings are not a stable,
    /// documented enum; anything unrecognised falls back to a neutral message
    /// rather than being shown verbatim.
    static func friendlyAuthMessage(_ raw: String) -> String {
        let text = raw.lowercased()

        if text.contains("invalid login credentials") || text.contains("invalid_grant") {
            return "That email and password don't match an account. Check both and try again."
        }
        if text.contains("user_banned") { return "This account is restricted. Contact support to review your access." }
        if text.contains("email not confirmed") || text.contains("email_not_confirmed") {
            return "Confirm your email address first — check your inbox for the link we sent."
        }
        if text.contains("already registered") || text.contains("already been registered")
            || text.contains("user_already_exists") {
            return "An account with this email already exists. Try signing in instead."
        }
        if text.contains("password should be") || text.contains("weak_password") {
            return "Choose a longer password — at least 8 characters."
        }
        if text.contains("for security purposes") || text.contains("rate limit")
            || text.contains("too many requests") || text.contains("over_email_send_rate_limit") {
            return "Too many attempts. Wait a minute, then try again."
        }
        if text.contains("captcha") {
            return "The security check didn't pass. Reload the window and try again."
        }
        if text.contains("network") || text.contains("timed out") || text.contains("offline")
            || text.contains("connection") {
            return "Couldn't reach the server. Check your internet connection and try again."
        }
        if text.contains("email address") && text.contains("invalid") {
            return "That email address doesn't look valid. Check it and try again."
        }
        // Unrecognised: never echo the raw payload, which may be JSON or an
        // internal identifier.
        return "Something went wrong signing you in. Try again, or request a password reset link."
    }
}

// MARK: - AuthPresentationContext

#if canImport(AuthenticationServices) && os(macOS)
/// Provides the window for ASWebAuthenticationSession to present its OAuth sheet.
@MainActor
class AuthPresentationContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // Return the key window, or create a fallback window
        return NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow()
    }
}
#endif
