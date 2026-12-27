import Foundation
import HITListCore

/// Brief 187, item 16: a whole Todoist account written to the documented shapes (no real person's tasks), bundled as
/// `TodoistAccountFixture.json`, for the hosted tests, the UI test and the pictures, which need no network. Its dates are
/// written relative to the day it is opened (`{{day:+1}}` is tomorrow), so its reminders are still to come and its
/// overdue tasks still overdue whenever it is run. With the launch argument `-todoistAPIFixture` (Debug builds),
/// Settings → iCloud & data opens the token's card, and the read goes through the real client to a stand-in for
/// `api.todoist.com` inside the app (`FixtureURLProtocol`): any token reads the account, "wrong" is refused as
/// Todoist refuses a token, "offline" finds no network.
///
/// It has 60 items in twelve projects three levels deep (one a team workspace's, ordered by `order_key`) (with two nested projects of one name), sections, every kind
/// of due date (a day, a floating time, a time fixed to Madrid and to Lisbon, repeats Todoist's words give and a
/// postponed one, words HITList cannot read, German, a date that is no date, overdue), every kind of reminder (relative,
/// absolute to come and past, location on arriving and leaving, one deleted and one that cannot be read), labels worn
/// and not (Todoist's "flipboard" among them), filters that translate and filters that do not, comments with an
/// attachment, a project comment, a completed, a deleted and an unreadable task, an archived project, a task whose
/// project was not sent, and the user's token and e-mail address, which nothing may keep.
enum TodoistAccountFixture {
    static let launchArgument = "-todoistAPIFixture"
    static let tokenMarker = "fixture-token-0123456789abcdef-never-kept"
    /// The archived listing's page: one archived project more than the read itself names.
    static let archivedPage = #"{"results":[{"id":"p-2019","name":"2019 Taxes","is_archived":true}],"next_cursor":null}"#
    /// The read to catch up (sync/overview.md: an incremental sync): nothing changed since the full one.
    static let caughtUp = #"{"sync_token":"fixture-caught-up","full_sync":false,"items":[],"projects":[]}"#

    static var isRequested: Bool {
        #if DEBUG
        CommandLine.arguments.contains(launchArgument)
        #else
        false
        #endif
    }

    /// `-todoistAPIFixtureRead` beside it: the card reads the fixture as soon as it opens.
    static var readsAtOnce: Bool { isRequested && CommandLine.arguments.contains("-todoistAPIFixtureRead") }

    /// `-todoistAPIFixtureGrows` beside it (round 2, two runs and two undos on screen): the launch's first read has no
    /// Reading list tasks, as if they were added in Todoist after it; every later read has them.
    static var grows: Bool { isRequested && CommandLine.arguments.contains("-todoistAPIFixtureGrows") }

    /// `-todoistAPIFixtureMovesOn` beside it (brief 218, the earlier import's line on screen): every read of the launch after
    /// its first lacks three tasks, as if they were completed in Todoist after it (`completedSince`), and the item that
    /// cannot be read (with one, the line claims nothing of what is no longer open).
    static var movesOn: Bool { isRequested && CommandLine.arguments.contains("-todoistAPIFixtureMovesOn") }
    static let completedSince: Set<String> = ["w-02", "h-07", "e-03"]
    static let unreadableItem = "i-10"

    /// `-todoistAPIFixtureUnheard` beside it (brief 218, Undo's second question on screen): iCloud is checked before Undo as
    /// on the app's own engine, for four seconds, and cannot be reached.
    static var unheard: Bool { isRequested && CommandLine.arguments.contains("-todoistAPIFixtureUnheard") }

    /// `-todoistAPIFixtureOtherDevice` beside it (round 2, the second device's line on screen): this launch keeps its
    /// receipts and its record of Todoist ids in temporary files of its own, none yet, as a device that never imported.
    static var isOtherDevice: Bool { isRequested && CommandLine.arguments.contains("-todoistAPIFixtureOtherDevice") }

    /// The bundled JSON with its dates filled in for `now`.
    static func data(now: Date = .now, calendar: Calendar = .current) throws -> Data {
        guard let url = Bundle.main.url(forResource: "TodoistAccountFixture", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return Data(fill(try String(contentsOf: url, encoding: .utf8), now: now, calendar: calendar).utf8)
    }

    static func account(now: Date = .now, calendar: Calendar = .current) throws -> TodoistAccount {
        var account = try TodoistAccount.read(sync: data(now: now, calendar: calendar))
        _ = try account.addArchived(page: Data(archivedPage.utf8))
        return account
    }

    /// `{{day:+N}}` a day here, `{{floating:+N HH:MM}}` a wall-clock time here, `{{utc:+N HH:MM}}` a moment in UTC,
    /// `{{long}}` a title longer than HITList keeps.
    static func fill(_ text: String, now: Date, calendar: Calendar) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let pattern = #"\{\{(day|floating|utc):([+-]\d+)(?: (\d{2}):(\d{2}))?\}\}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var out = text.replacingOccurrences(of: "{{long}}", with: String(repeating: "and so on ", count: 60))
        let ns = out as NSString
        var pieces: [String] = []
        var last = 0
        for match in regex.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
            pieces.append(ns.substring(with: NSRange(location: last, length: match.range.location - last)))
            let kind = ns.substring(with: match.range(at: 1))
            let days = Int(ns.substring(with: match.range(at: 2))) ?? 0
            let hour = match.range(at: 3).location == NSNotFound ? 0 : Int(ns.substring(with: match.range(at: 3))) ?? 0
            let minute = match.range(at: 4).location == NSNotFound ? 0 : Int(ns.substring(with: match.range(at: 4))) ?? 0
            let cal = kind == "utc" ? utc : calendar
            let day = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: now)) ?? now
            let parts = cal.dateComponents([.year, .month, .day], from: day)
            let date = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            switch kind {
            case "day": pieces.append(date)
            case "floating": pieces.append(date + String(format: "T%02d:%02d:00.000000", hour, minute))
            default: pieces.append(date + String(format: "T%02d:%02d:00.000000Z", hour, minute))
            }
            last = match.range.location + match.range.length
        }
        pieces.append(ns.substring(from: last))
        out = pieces.joined()
        return out
    }
}

/// The fixture's stand-in for `api.todoist.com`, registered only on the fixture's own session: the request never leaves
/// the app. It answers as the documented endpoints do.
final class FixtureURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == TodoistAPIClient.host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let token = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
        if token == "offline" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let status: Int
        let body: Data
        if token == "wrong" {
            status = 401
            body = Data(#"{"error":"Unauthorized"}"#.utf8)
        } else if request.url?.path == "/api/v1/projects/archived" {
            status = 200
            body = Data(TodoistAccountFixture.archivedPage.utf8)
        } else if let url = request.url, url.path == "/api/v1/tasks/completed/by_completion_date" {
            // Brief 188: the completed listing, by window and page.
            if TodoistCompletedFixture.isSlow { Thread.sleep(forTimeInterval: 0.25) }
            status = 200
            body = TodoistCompletedFixture.page(for: url)
        } else if !Self.bodyText(of: request).contains("sync_token=%2A") {
            // The read to catch up, with the token the full read returned: nothing changed since.
            status = 200
            body = Data(TodoistAccountFixture.caughtUp.utf8)
        } else {
            status = 200
            body = Self.withMany(Self.grown((try? TodoistAccountFixture.data()) ?? Data()))
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// A request's form body: URLSession hands a protocol the body as a stream.
    static func bodyText(of request: URLRequest) -> String {
        if let body = request.httpBody { return String(decoding: body, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// How many full reads this launch made (`-todoistAPIFixtureGrows`, `-todoistAPIFixtureMovesOn`).
    nonisolated(unsafe) private static var fullReads = 0

    /// The first full read of a launch without the Reading list's tasks, with `-todoistAPIFixtureGrows`; every later one
    /// without the three completed since, with `-todoistAPIFixtureMovesOn`.
    static func grown(_ data: Data) -> Data {
        guard TodoistAccountFixture.grows || TodoistAccountFixture.movesOn else { return data }
        fullReads += 1
        let first = fullReads == 1
        guard first ? TodoistAccountFixture.grows : TodoistAccountFixture.movesOn,
              var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = json["items"] as? [[String: Any]] else { return data }
        json["items"] = items.filter { item in
            if first { return (item["project_id"] as? String) != "p-reading" }
            let id = item["id"] as? String ?? ""
            return id != TodoistAccountFixture.unreadableItem && !TodoistAccountFixture.completedSince.contains(id)
        }
        return (try? JSONSerialization.data(withJSONObject: json)) ?? data
    }

    /// `-todoistAPIFixtureMany` (Debug): 3,000 plain tasks more in the Reading list, so the import's progress is on screen
    /// long enough for its picture.
    static let manyArgument = "-todoistAPIFixtureMany"

    static func withMany(_ data: Data) -> Data {
        guard CommandLine.arguments.contains(manyArgument),
              var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var items = json["items"] as? [[String: Any]] else { return data }
        // Added "tomorrow", as the Reading list's own are: after any first import this launch made.
        let added = ISO8601DateFormatter().string(from: Date().addingTimeInterval(86_400))
        for n in 1...3000 {
            items.append(["id": "many-\(n)", "added_at": added, "project_id": "p-reading", "content": "Article \(n) to read", "priority": 1,
                          "child_order": 100 + n, "checked": false, "is_deleted": false, "labels": [String]()])
        }
        json["items"] = items
        return (try? JSONSerialization.data(withJSONObject: json)) ?? data
    }

    /// The real client on a session that reaches only this stand-in.
    static var client: TodoistAPIClient {
        TodoistAPIClient(session: TodoistAPIClient.makeSession(protocolClasses: [FixtureURLProtocol.self]))
    }
}
