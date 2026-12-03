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
    /// many have been read after each page, and when Todoist asked it to wait, for how long.
    func readCompleted(token: String, account: TodoistAccount, now: Date,
                       progress: @escaping @MainActor @Sendable (TodoistCompletedProgress) -> Void) async -> TodoistCompletedListing
}

extension TodoistAccountReading {
    /// A reader that cannot list completed tasks says so as a stopped read.
    func readCompleted(token: String, account: TodoistAccount, now: Date,
                       progress: @escaping @MainActor @Sendable (TodoistCompletedProgress) -> Void) async -> TodoistCompletedListing {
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
    /// Brief 188 (API review 6, 8): the workspaces he is in, whose completed tasks are listed apart, and the plan's limits.
    static let resourceTypes = ["user", "projects", "sections", "items", "labels", "filters", "workspace_filters", "reminders",
                                "reminders_location", "notes", "collaborators", "completed_info", "workspaces", "user_plan_limits"]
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

    /// Brief 188, rules 2 and 3: `GET /api/v1/tasks/completed/by_completion_date` (tasks.md), window by window from a day
    /// ahead back to the account's first day (`TodoistCompleted.windows`), page by page (`limit=200`, the answer's
    /// `next_cursor`), first the person's own listing, then each team workspace he is in (`workspace_id`), whether or not
    /// the first listing held them (a completion served twice is read once). Told to wait (429, or any error carrying
    /// `retry_after`) for `TodoistCompleted.longestWait` seconds or fewer, it waits, at most `TodoistCompleted.mostWaits`
    /// times, and says so on the card. API review 3: a request Todoist refuses (400) on the window is tried again on its
    /// halves, twice at most, and a width that worked is kept for the windows after it; on a `until` in the future, first
    /// once more with `until` now; on the cursor the window starts again without one, once (pagination.md's remedy); on
    /// the limit, at the default of 50, from the first page again. A team workspace that is refused is skipped and counted.
    /// API review 4, 5: no read makes more requests than an account can need at the width and page size in use, and a
    /// window whose cursor comes back, or whose pages come empty three times running with a cursor, ends there; it is
    /// counted when it had brought something new. Otherwise, on a failure, a cancel or the ceiling it stops and returns
    /// what it read. The token goes only where `exchange` sends it: in the header, to api.todoist.com, over HTTPS.
    func readCompleted(token: String, account: TodoistAccount, now: Date,
                       progress: @escaping @MainActor @Sendable (TodoistCompletedProgress) -> Void) async -> TodoistCompletedListing {
        var listing = TodoistCompletedListing()
        guard let token = Self.cleaned(token) else {
            listing.stop = .refused(Self.reason(.wrongToken))
            return listing
        }
        let windows = TodoistCompleted.windows(now: now, joinedAt: account.user?.joinedAt)
        var workspaces: [String?] = [nil]
        for id in account.workspaceIDs + account.projects.filter({ !$0.isDeleted }).compactMap(\.workspaceID) {
            let id = id.trimmingCharacters(in: .whitespaces)
            if !id.isEmpty, !workspaces.contains(id) { workspaces.append(id) }
        }
        let span = windows.reduce(0) { $0 + $1.until.timeIntervalSince($1.since) }
        var width = TimeInterval(TodoistCompleted.windowDays) * 86_400
        /// How many halvings made `width`: a piece cut to it may be halved only the rest of the two times.
        var widthDepth = 0
        var limit = TodoistCompleted.pageSize
        // A request a window and a walk at the width in use, twice that for halves and restarts, the pages the ceiling
        // holds at the page size in use, and a margin (API review 2, B).
        func budget() -> Int {
            Int((span / width).rounded(.up)) * workspaces.count * 2 + TodoistCompleted.ceiling / limit + 100
        }
        var waits = 0
        var requests = 0
        var untilCapped = false
        // Where a span ends once Todoist has refused an end in its future (API review 3): ten minutes before this
        // device's now, so a clock a little ahead of Todoist's is still in Todoist's past. Ending "now", one second ahead
        // was refused again, halved twice, and stopped the read at its fourth request with nothing read, at every
        // connection. What it costs: a completion made in Todoist in the last ten minutes comes at the next connection
        // (the record skips what is already here).
        let pastEnd = now.addingTimeInterval(-600)
        let onWait: @Sendable (Int, Int) async -> Void = { seconds, read in await progress(.waiting(seconds: seconds, read: read)) }
        walks: for workspace in workspaces {
            // The windows, newest first, and the pieces of one Todoist refused in its place.
            // `half`: a half of a window Todoist refused, whose answer sets the width kept.
            var queue: [(since: Date, until: Date, depth: Int, half: Bool)] = windows.map { ($0.since, $0.until, 0, false) }
            spans: while !queue.isEmpty {
                var window = queue.removeFirst()
                // A width that worked is kept: a wider window is cut to it before it is asked (API review 2, B).
                if window.until.timeIntervalSince(window.since) > width + 1 {
                    var pieces: [(since: Date, until: Date, depth: Int, half: Bool)] = []
                    var top = window.until
                    while top > window.since {
                        let bottom = max(top.addingTimeInterval(-width), window.since)
                        pieces.append((bottom, top, widthDepth, false))
                        top = bottom
                    }
                    queue.insert(contentsOf: pieces, at: 0)
                    continue spans
                }
                // A `until` Todoist refused in the future ends ten minutes ago from here on (API review 2, A; 3).
                if untilCapped, window.until > pastEnd { window.until = max(pastEnd, window.since.addingTimeInterval(1)) }
                var cursor: String?
                var cursors = Set<String>()
                var restarted = false
                var idle = 0
                var broughtNew = false
                while true {
                    if Task.isCancelled {
                        listing.stop = .cancelled
                        break walks
                    }
                    if requests >= budget() {
                        listing.stop = .requestCeiling
                        break walks
                    }
                    var parts = URLComponents(url: Self.completedURL, resolvingAgainstBaseURL: false)!
                    var query = [URLQueryItem(name: "since", value: TodoistCompleted.queryText(window.since)),
                                 URLQueryItem(name: "until", value: TodoistCompleted.queryText(window.until)),
                                 URLQueryItem(name: "limit", value: String(limit))]
                    if let workspace { query.append(URLQueryItem(name: "workspace_id", value: workspace)) }
                    if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
                    parts.queryItems = query
                    var request = URLRequest(url: parts.url!)
                    request.httpMethod = "GET"
                    requests += 1
                    let data: Data
                    do {
                        data = try await sendWaiting(request, token: token, waits: &waits, read: listing.count, onWait: onWait)
                    } catch is CancellationError {
                        listing.stop = .cancelled
                        break walks
                    } catch let refused as Refused {
                        if refused.status == 400, refused.argument == "cursor", cursor != nil, !restarted {
                            restarted = true
                            cursor = nil
                            cursors = []
                            log("Todoist read (completed): the cursor was refused; the span starts again without one")
                            continue
                        }
                        if refused.status == 400, refused.argument == "limit", limit != TodoistCompleted.defaultPageSize {
                            // A cursor belongs to its parameters (pagination.md): the span starts again at the new size.
                            limit = TodoistCompleted.defaultPageSize
                            cursor = nil
                            cursors = []
                            log("Todoist read (completed): the page size was refused; pages of \(limit) from here")
                            continue
                        }
                        if refused.status == 400, refused.argument?.contains("until") == true, window.until > now, !untilCapped {
                            // A `until` in the future refused (API review 2, A): halving keeps a future end, so first
                            // ten minutes ago (`pastEnd`, API review 3: a clock ahead of Todoist's).
                            untilCapped = true
                            window.until = max(pastEnd, window.since.addingTimeInterval(1))
                            cursor = nil
                            cursors = []
                            log("Todoist read (completed): a future end was refused; the span ends ten minutes ago")
                            continue
                        }
                        if refused.status == 400, window.depth < 2, refused.argument != "cursor" {
                            let middle = window.since.addingTimeInterval(window.until.timeIntervalSince(window.since) / 2)
                            queue.insert(contentsOf: [(middle, window.until, window.depth + 1, true), (window.since, middle, window.depth + 1, true)], at: 0)
                            log("Todoist read (completed): a span was refused; read again in halves")
                            continue spans
                        }
                        if workspace != nil {
                            listing.workspacesSkipped += 1
                            log("Todoist read (completed): a team workspace's listing was refused (HTTP \(refused.status)); skipped")
                            continue walks
                        }
                        listing.stop = .refused(Self.refusedWords(refused.status))
                        break walks
                    } catch let error as TodoistAPIError {
                        switch error {
                        case .tooManyRequests: listing.stop = .toldToWait
                        case .notTodoist: listing.stop = .refused(Self.reason(error))
                        default: listing.stop = .failed(Self.reason(error))
                        }
                        break walks
                    } catch {
                        listing.stop = .failed(Self.reason(.noNetwork))
                        break walks
                    }
                    let page: (cursor: String?, new: Int, served: Int)
                    do {
                        page = try listing.add(page: data)
                    } catch {
                        log("Todoist read (completed): a page was not the listing's (\(data.count) bytes)")
                        listing.stop = .refused(Self.reason(.notTodoist))
                        break walks
                    }
                    // A piece of a refused window answered: its width is the one kept for the windows after it.
                    if window.half, window.until.timeIntervalSince(window.since) < width {
                        width = window.until.timeIntervalSince(window.since)
                        widthDepth = window.depth
                    }
                    if page.new > 0 { broughtNew = true }
                    await progress(.read(listing.count))
                    if listing.reachedCeiling {
                        listing.stop = .ceiling
                        break walks
                    }
                    guard let next = page.cursor else { break }
                    // A cursor served again, or empty pages three times running with a cursor, would loop: the span ends
                    // there. Pages of what was read already are no loop (a workspace re-serving the personal listing,
                    // API review 2, C), and a span that brought nothing new is not said to be missing anything.
                    idle = page.served == 0 ? idle + 1 : 0
                    if !cursors.insert(next).inserted || idle >= 3 {
                        if broughtNew { listing.windowsCut += 1 }
                        log("Todoist read (completed): a span's listing repeated itself; cut there")
                        break
                    }
                    cursor = next
                }
            }
        }
        log("Todoist read (completed): \(listing.count) read in \(requests) requests, \(listing.unread) not read, "
            + "\(listing.servedTwice) served twice, \(waits) waits, \(listing.windowsCut) spans cut, "
            + "\(listing.workspacesSkipped) workspaces skipped, " + (listing.stop.map { "stopped: \($0)" } ?? "to the first day"))
        return listing
    }

    /// A request of the completed listing Todoist refused (400, 403, 404), and the argument it named
    /// (`error_extra.argument`, pagination.md), if any.
    private struct Refused: Error {
        var status: Int
        var argument: String?
    }

    /// A read of the completed listing that waits when Todoist asks for a short wait (429, or any error carrying
    /// `retry_after`, API review 9), says a refusal for what it is, and otherwise throws as `send` does.
    private func sendWaiting(_ request: URLRequest, token: String, waits: inout Int, read: Int,
                             onWait: @Sendable (Int, Int) async -> Void) async throws -> Data {
        while true {
            let (data, http) = try await exchange(request, token: token, what: "completed")
            switch http.statusCode {
            case 200..<300:
                return data
            case 400, 403, 404:
                throw Refused(status: http.statusCode, argument: Self.argument(of: data))
            case 429, 500..<600:
                let wait = TodoistCompleted.retryAfter(header: http.value(forHTTPHeaderField: "Retry-After"), body: data, now: Date())
                guard let wait, wait <= TodoistCompleted.longestWait, waits < TodoistCompleted.mostWaits else {
                    log("Todoist read (completed): HTTP \(http.statusCode), " + (wait.map { "told to wait \(Int($0)) s" } ?? "no wait said") + "; stopped")
                    throw http.statusCode == 429 ? TodoistAPIError.tooManyRequests : TodoistAPIError.serverError
                }
                waits += 1
                let seconds = max(1, Int(wait.rounded(.up)))
                log("Todoist read (completed): told to wait \(seconds) s")
                // The card says it is waiting, and for how long (API review 2, E); Cancel still stops it at once.
                await onWait(seconds, read)
                try await Task.sleep(for: .seconds(seconds))
            default:
                return try Self.answer(data, http)
            }
        }
    }

    /// `error_extra.argument` of an error's body: which parameter Todoist refused.
    static func argument(of body: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let extra = object["error_extra"] as? [String: Any] else { return nil }
        return extra["argument"] as? String
    }

    /// A refusal in a few words for the preview.
    static func refusedWords(_ status: Int) -> String {
        switch status {
        case 403: "Todoist refused the read"
        case 404: "Todoist did not find the listing"
        default: "Todoist refused the request for completed tasks"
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
