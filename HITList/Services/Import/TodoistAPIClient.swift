import Foundation
import OSLog
import HITListCore

/// Brief 187: reads a whole Todoist account once, with the person's API token, from Todoist's unified API v1:
/// `POST https://api.todoist.com/api/v1/sync` with `sync_token=*` and the resource types the import needs
/// (https://developer.todoist.com/api/v1/sync/overview.md), then at once one incremental read with the `sync_token`
/// the full one returned, merged by id, so a change made in Todoist minutes before is not missed (round 2, API review
/// 2), then the archived projects' listing, `GET https://api.todoist.com/api/v1/projects/archived` (projects.md,
/// pagination.md), to count what stays in Todoist. All are reads: no `commands` are ever sent, and HITList never writes
/// to Todoist.
///
/// **The token** goes only to `api.todoist.com`, over HTTPS, in the Authorization header (authorization.md: `Bearer`).
/// It is written nowhere: not the Keychain, not settings, not a cache (an ephemeral session with no URL cache and no
/// cookies), not a log line, not an error's text. A redirect is refused, so it never follows the token elsewhere.
protocol TodoistAccountReading: Sendable {
    func readAccount(token: String) async throws -> TodoistAccount
    /// Brief 188: the account's completed tasks, read only when the person asks, with the token the card still holds.
    /// Never throws: a read that stops part way returns what it read and why it stopped (`stop`). `progress` is told how
    /// many have been read after each page.
    func readCompleted(token: String, account: TodoistAccount, now: Date,
                       progress: @escaping @MainActor @Sendable (Int) -> Void) async -> TodoistCompletedListing
}

extension TodoistAccountReading {
    /// A reader that cannot list completed tasks says so as a stopped read.
    func readCompleted(token: String, account: TodoistAccount, now: Date,
                       progress: @escaping @MainActor @Sendable (Int) -> Void) async -> TodoistCompletedListing {
        var listing = TodoistCompletedListing()
        listing.stop = .failed("this way in cannot list completed tasks")
        return listing
    }
}

/// What can go wrong, each in one plain sentence. None of them carries the token or Todoist's own words.
enum TodoistAPIError: Error, LocalizedError, Equatable {
    case noToken
    case wrongToken
    /// 403: "forbidden", which the documentation does not tie to the token (round 2, API review 12).
    case forbidden
    case noNetwork
    case tooManyRequests
    case serverError
    case notTodoist

    var errorDescription: String? {
        switch self {
        case .noToken: "Paste your Todoist API token first."
        case .wrongToken: "Todoist did not accept that token. Copy it again from Todoist’s Settings → Integrations → Developer."
        case .forbidden: "Todoist refused this read (it answered “forbidden”). Nothing was read; try again in a little while."
        case .noNetwork: "HITList could not reach Todoist. Check the connection and try again."
        case .tooManyRequests: "Todoist asked HITList to wait. Try again in a few minutes."
        case .serverError: "Todoist had a problem answering. Try again in a little while."
        case .notTodoist: "The answer did not come from Todoist as expected, so nothing was read."
        }
    }
}

struct TodoistAPIClient: TodoistAccountReading {
    static let host = "api.todoist.com"
    static let syncURL = URL(string: "https://api.todoist.com/api/v1/sync")!
    static let archivedURL = URL(string: "https://api.todoist.com/api/v1/projects/archived")!
    /// What the import reads (sync/overview.md's list); both reminder lists, as the docs ask; a workspace's filters too.
    static let resourceTypes = ["user", "projects", "sections", "items", "labels", "filters", "workspace_filters", "reminders",
                                "reminders_location", "notes", "collaborators", "completed_info"]
    /// The archived listing is read at most this many pages of 200.
    static let archivedPages = 20

    private static let logger = Logger(subsystem: "com.trammells.hitlist", category: "storage")

    let session: URLSession
    /// Where the client's lines go: the unified log in the app, a list in the tests (which check none holds the token).
    let log: @Sendable (String) -> Void

    init(session: URLSession = TodoistAPIClient.makeSession(),
         log: @escaping @Sendable (String) -> Void = { TodoistAPIClient.logger.notice("\($0, privacy: .public)") }) {
        self.session = session
        self.log = log
    }

    /// An ephemeral session: no URL cache, no cookies, nothing of the token or the answer on disk.
    static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 180
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    /// The token as pasted: spaces and line breaks around it go; one with a character a header cannot carry is no token.
    static func cleaned(_ token: String) -> String? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 32 && $0.value < 127 }) else { return nil }
        return trimmed
    }

    func readAccount(token: String) async throws -> TodoistAccount {
        guard let token = Self.cleaned(token) else {
            throw token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? TodoistAPIError.noToken : TodoistAPIError.wrongToken
        }
        var request = URLRequest(url: Self.syncURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formBody(["sync_token": "*", "resource_types": Self.jsonArray(Self.resourceTypes)])
        let data = try await send(request, token: token, what: "sync")
        var account: TodoistAccount
        do { account = try TodoistAccount.read(sync: data) } catch {
            log("Todoist read: the answer was not Todoist's (\(data.count) bytes)")
            throw TodoistAPIError.notTodoist
        }
        // One more read, at once: what changed since the full one, merged by id (a newer entry replaces, a deleted or
        // completed one drops out). Its failing is said in the preview ("read again before importing"), not a stop.
        if let syncToken = account.syncToken {
            var again = URLRequest(url: Self.syncURL)
            again.httpMethod = "POST"
            again.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            again.httpBody = Self.formBody(["sync_token": syncToken, "resource_types": Self.jsonArray(Self.resourceTypes)])
            do {
                let newer = try TodoistAccount.read(sync: try await send(again, token: token, what: "sync, caught up"), incremental: true)
                account.merge(newer: newer)
                account.caughtUp = true
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                account.caughtUp = false
                log("Todoist read: the read to catch up did not answer")
            }
        }
        // Archived projects stay in Todoist; the listing only counts them. Its failing is no reason to stop.
        do {
            var cursor: String?
            for _ in 0..<Self.archivedPages {
                var parts = URLComponents(url: Self.archivedURL, resolvingAgainstBaseURL: false)!
                parts.queryItems = [URLQueryItem(name: "limit", value: "200")] + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
                var page = URLRequest(url: parts.url!)
                page.httpMethod = "GET"
                cursor = try account.addArchived(page: try await send(page, token: token, what: "archived projects"))
                if cursor == nil { break }
            }
            // Pages left after the last one read: the preview says only the first were counted.
            if cursor != nil { account.archivedTruncated = true }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            account.archivedCounted = false
            log("Todoist read: archived projects not counted")
        }
        log("Todoist read: \(account.items.count) tasks, \(account.projects.count) projects, \(account.filters.count) filters, "
            + "\(account.reminders.count) reminders, \(account.comments.count) comments, \(account.unread.values.reduce(0, +)) not read")
        return account
    }

    // MARK: Completed tasks (brief 188)

    static let completedURL = URL(string: "https://api.todoist.com/api/v1/tasks/completed/by_completion_date")!

    /// Brief 188, rules 2 and 3: `GET /api/v1/tasks/completed/by_completion_date` (tasks.md), window by window from now
    /// back to the account's first day (`TodoistCompleted.windows`), page by page (`limit=200`, the answer's
    /// `next_cursor`), first the person's own listing, then each team workspace its active projects name
    /// (`workspace_id`), whether or not the first listing held them (a completion served twice is read once). Told to
    /// wait (429) for `TodoistCompleted.longestWait` seconds or fewer, it waits, at most `TodoistCompleted.mostWaits`
    /// times; otherwise, or on any failure, a cancel, or the ceiling, it stops and returns what it read. The token goes
    /// only where `send` sends it: in the header, to api.todoist.com, over HTTPS.
    func readCompleted(token: String, account: TodoistAccount, now: Date,
                       progress: @escaping @MainActor @Sendable (Int) -> Void) async -> TodoistCompletedListing {
        var listing = TodoistCompletedListing()
        guard let token = Self.cleaned(token) else {
            listing.stop = .failed(Self.reason(.wrongToken))
            return listing
        }
        let windows = TodoistCompleted.windows(now: now, joinedAt: account.user?.joinedAt)
        var workspaces: [String?] = [nil]
        for project in account.projects where !project.isDeleted {
            guard let id = project.workspaceID?.trimmingCharacters(in: .whitespaces), !id.isEmpty, !workspaces.contains(id) else { continue }
            workspaces.append(id)
        }
        var waits = 0
        var requests = 0
        walks: for workspace in workspaces {
            for window in windows {
                var cursor: String?
                var cursors = Set<String>()
                repeat {
                    if Task.isCancelled {
                        listing.stop = .cancelled
                        break walks
                    }
                    var parts = URLComponents(url: Self.completedURL, resolvingAgainstBaseURL: false)!
                    var query = [URLQueryItem(name: "since", value: TodoistCompleted.queryText(window.since)),
                                 URLQueryItem(name: "until", value: TodoistCompleted.queryText(window.until)),
                                 URLQueryItem(name: "limit", value: String(TodoistCompleted.pageSize))]
                    if let workspace { query.append(URLQueryItem(name: "workspace_id", value: workspace)) }
                    if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
                    parts.queryItems = query
                    var request = URLRequest(url: parts.url!)
                    request.httpMethod = "GET"
                    let data: Data
                    do {
                        data = try await sendWaiting(request, token: token, waits: &waits)
                        requests += 1
                    } catch is CancellationError {
                        listing.stop = .cancelled
                        break walks
                    } catch let error as TodoistAPIError {
                        listing.stop = error == .tooManyRequests ? .toldToWait : .failed(Self.reason(error))
                        break walks
                    } catch {
                        listing.stop = .failed(Self.reason(.noNetwork))
                        break walks
                    }
                    do {
                        cursor = try listing.add(page: data)
                    } catch {
                        log("Todoist read (completed): a page was not the listing's (\(data.count) bytes)")
                        listing.stop = .failed(Self.reason(.notTodoist))
                        break walks
                    }
                    await progress(listing.count)
                    if listing.reachedCeiling {
                        listing.stop = .ceiling
                        break walks
                    }
                    // A cursor served twice would loop: that window ends there.
                    if let next = cursor, !cursors.insert(next).inserted { cursor = nil }
                } while cursor != nil
            }
        }
        log("Todoist read (completed): \(listing.count) read in \(requests) requests, \(listing.unread) not read, "
            + "\(listing.servedTwice) served twice, \(waits) waits, " + (listing.stop.map { "stopped: \($0)" } ?? "to the first day"))
        return listing
    }

    /// A read of the completed listing that waits when Todoist asks for a short wait (429), else throws as `send` does.
    private func sendWaiting(_ request: URLRequest, token: String, waits: inout Int) async throws -> Data {
        while true {
            let (data, http) = try await exchange(request, token: token, what: "completed")
            guard http.statusCode == 429 else { return try Self.answer(data, http) }
            let wait = TodoistCompleted.retryAfter(header: http.value(forHTTPHeaderField: "Retry-After"), body: data, now: Date())
            guard let wait, wait <= TodoistCompleted.longestWait, waits < TodoistCompleted.mostWaits else {
                log("Todoist read (completed): told to wait \(wait.map { "\(Int($0)) s" } ?? "without saying how long"); stopped")
                throw TodoistAPIError.tooManyRequests
            }
            waits += 1
            log("Todoist read (completed): told to wait \(Int(wait.rounded(.up))) s")
            try await Task.sleep(for: .seconds(max(1, wait)))
        }
    }

    /// Why a read of completed tasks stopped, in a few words for the preview (never Todoist's own words).
    static func reason(_ error: TodoistAPIError) -> String {
        switch error {
        case .noToken, .wrongToken: "Todoist did not accept the token"
        case .forbidden: "Todoist refused the read"
        case .noNetwork: "HITList could not reach Todoist"
        case .tooManyRequests: "Todoist asked HITList to wait"
        case .serverError: "Todoist had a problem answering"
        case .notTodoist: "an answer did not come from Todoist as expected"
        }
    }

    /// One read. The token is set here and nowhere else; what is logged is the status and the size.
    private func send(_ request: URLRequest, token: String, what: String) async throws -> Data {
        let (data, http) = try await exchange(request, token: token, what: what)
        return try Self.answer(data, http)
    }

    /// An answer's body, or its status in one plain error.
    private static func answer(_ data: Data, _ http: HTTPURLResponse) throws -> Data {
        switch http.statusCode {
        case 200..<300: return data
        case 401: throw TodoistAPIError.wrongToken
        case 403: throw TodoistAPIError.forbidden
        case 429: throw TodoistAPIError.tooManyRequests
        case 500..<600: throw TodoistAPIError.serverError
        default: throw TodoistAPIError.notTodoist
        }
    }

    /// One request and its answer, whatever its status.
    private func exchange(_ request: URLRequest, token: String, what: String) async throws -> (Data, HTTPURLResponse) {
        var request = request
        guard request.url?.scheme == "https", request.url?.host == Self.host else { throw TodoistAPIError.notTodoist }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpShouldHandleCookies = false
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            log("Todoist read (\(what)): no answer (\(error.code.rawValue))")
            switch error.code {
            case .cancelled: throw CancellationError()
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                 .serverCertificateHasUnknownRoot, .clientCertificateRejected, .secureConnectionFailed:
                throw TodoistAPIError.notTodoist
            default: throw TodoistAPIError.noNetwork
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            log("Todoist read (\(what)): no answer")
            throw TodoistAPIError.noNetwork
        }
        guard let http = response as? HTTPURLResponse, http.url?.host == Self.host else { throw TodoistAPIError.notTodoist }
        log("Todoist read (\(what)): HTTP \(http.statusCode), \(data.count) bytes")
        return (data, http)
    }

    static func jsonArray(_ strings: [String]) -> String {
        "[" + strings.map { "\"\($0)\"" }.joined(separator: ",") + "]"
    }

    /// `application/x-www-form-urlencoded`, each value escaped.
    static func formBody(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields.sorted { $0.key < $1.key }.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")
        return Data(body.utf8)
    }
}

/// Refuses every redirect: the Authorization header never follows one to another address.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
