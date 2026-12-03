import Foundation
import HITListCore

/// Brief 188, rule 22: the bundled account's completed tasks (`TodoistCompletedFixture.json`), served by the fixture's
/// stand-in for `api.todoist.com` (`FixtureURLProtocol`) as Todoist's completed listing serves them
/// (`GET /api/v1/tasks/completed/by_completion_date`): by window (`since` inclusive, `until` exclusive), newest first, in
/// pages with a `next_cursor`, each page after the first starting with the last entry of the page before (a page
/// boundary served twice, as pagination.md warns), a team workspace's entries only to that workspace's read. It holds a
/// repeating task's five completions (that task is also open), a task the open import brings and completed since, a
/// completed sub-task of an open parent and one of a completed parent, entries in an archived and in a deleted project,
/// a label that is gone, a time fixed to Tokyo, an entry that will not decode, a Flipboard switch's completions. No real
/// person's tasks.
///
/// `-todoistAPIFixtureManyCompleted` (Debug) adds 5,000 generated completed tasks over three years, for the measurement
/// and the pictures of a long read and a long import; none of them is bundled.
enum TodoistCompletedFixture {
    static let manyArgument = "-todoistAPIFixtureManyCompleted"
    /// `-todoistAPIFixtureSlowCompleted` (Debug): each page answers after a quarter of a second, so the read's progress
    /// and its Cancel are on screen long enough for a picture and a tap.
    static let slowArgument = "-todoistAPIFixtureSlowCompleted"
    static var isSlow: Bool { CommandLine.arguments.contains(slowArgument) }
    /// The stand-in's pages: small, so the bundled account's read takes several.
    static let pageSize = 3

    struct Entry: Sendable {
        var moment: Date
        var workspace: String?
        /// The entry as the listing writes it.
        var json: Data
    }

    /// The bundled entries, their dates filled in for `now`, newest first; with `many`, 5,000 more.
    static func entries(now: Date = .now, calendar: Calendar = .current, many: Int = 0) -> [Entry] {
        var out: [Entry] = []
        if let url = Bundle.main.url(forResource: "TodoistCompletedFixture", withExtension: "json"),
           let text = try? String(contentsOf: url, encoding: .utf8),
           let object = (try? JSONSerialization.jsonObject(with: Data(TodoistAccountFixture.fill(text, now: now, calendar: calendar).utf8))) as? [String: Any],
           let list = object["entries"] as? [[String: Any]] {
            for var entry in list {
                let workspace = entry.removeValue(forKey: "_workspace") as? String
                guard let at = (entry["completed_at"] as? String).flatMap(TodoistCompleted.moment),
                      let json = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { continue }
                out.append(Entry(moment: at, workspace: workspace, json: json))
            }
        }
        out += generated(many, now: now)
        return out.sorted { $0.moment > $1.moment }
    }

    /// `count` plain completed tasks, one every few hours back from `now`, in the account's own projects.
    static func generated(_ count: Int, now: Date) -> [Entry] {
        guard count > 0 else { return [] }
        let projects = ["p-inbox", "p-home", "p-kitchen", "p-work", "p-errands", "p-reading", "p-old", "p-2019"]
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (0..<count).compactMap { n in
            // Every 5.2 hours: 5,000 reach back 1,083 days, inside the account's 1,100 (none before it began).
            let at = now.addingTimeInterval(-Double(n + 1) * 5.2 * 3600)
            var entry: [String: Any] = ["id": "many-done-\(n)", "project_id": projects[n % projects.count],
                                        "content": "Finished thing \(n)", "priority": 1 + n % 4, "checked": true,
                                        "labels": n % 7 == 0 ? ["Focus"] : [], "completed_at": iso.string(from: at),
                                        "added_at": iso.string(from: at.addingTimeInterval(-86_400 * Double(1 + n % 20)))]
            if n % 5 == 0 { entry["description"] = "Notes for thing \(n)" }
            if n % 9 == 0 { entry["due"] = ["date": String(iso.string(from: at).prefix(10)), "string": "that day", "lang": "en", "is_recurring": false] }
            guard let json = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return nil }
            return Entry(moment: at, workspace: nil, json: json)
        }
    }

    /// What the launch serves: read once, at the first request.
    static let served: [Entry] = entries(many: CommandLine.arguments.contains(manyArgument) ? 5_000 : 0)

    /// One page of the listing for `url`'s window, workspace and cursor.
    static func page(for url: URL, from all: [Entry] = served, pageSize: Int = pageSize) -> Data {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let since = value("since").flatMap(TodoistCompleted.moment),
              let until = value("until").flatMap(TodoistCompleted.moment) else {
            return Data(#"{"error":"since and until are required"}"#.utf8)
        }
        let workspace = value("workspace_id")
        let limit = min(200, Int(value("limit") ?? "") ?? 50)
        let size = max(1, min(limit, all.count > 1_000 ? limit : pageSize))
        let window = all.filter { $0.workspace == workspace && $0.moment >= since && $0.moment < until }
        let offset = value("cursor").flatMap { $0.split(separator: ".").last.flatMap { Int($0) } } ?? 0
        guard offset < window.count || window.isEmpty else { return Data(#"{"items":[],"next_cursor":null}"#.utf8) }
        var page = Array(window[min(offset, window.count)..<min(offset + size, window.count)])
        if offset > 0, offset <= window.count { page.insert(window[offset - 1], at: 0) }
        let next = offset + size < window.count ? "\"p.\(offset + size)\"" : "null"
        let body = page.map { String(decoding: $0.json, as: UTF8.self) }.joined(separator: ",")
        return Data("{\"items\":[\(body)],\"next_cursor\":\(next)}".utf8)
    }
}
