import Foundation
import HITListCore

/// What the relay may answer from while no device does (round 42, "Answer while my devices sleep"): the overview and the open
/// tasks, exactly as `get_overview` and `find_tasks` give them to Claude on this device, so nothing is in it that Claude could
/// not have read here. Nil when they can't be read.
enum ClaudeAccountCopy {
    static let page = 200

    @MainActor
    static func text(_ handler: ClaudeToolHandler, limit: Int = ConnectorAPI.maxCopy) -> String? {
        guard let overview = value(handler.call("get_overview", [:])) else { return nil }
        var tasks: [JSONValue] = []
        var size = 2_000
        var leftOut = 0
        while true {
            guard let fields = value(handler.call("find_tasks", ["limit": .int(page), "offset": .int(tasks.count)]))?.objectValue,
                  let rows = fields["tasks"]?.arrayValue else { return nil }
            for row in rows {
                size += (try? row.compactData().count) ?? 0
                guard size <= limit else { break }
                tasks.append(row)
            }
            let total = fields["total"]?.intValue ?? tasks.count
            if rows.isEmpty || tasks.count >= total || size > limit {
                leftOut = max(0, total - tasks.count)
                break
            }
        }
        var copy: [String: JSONValue] = ["overview": overview, "open_tasks": .array(tasks)]
        if leftOut > 0 { copy["left_out"] = .int(leftOut) }
        return (try? JSONValue.object(copy).compactData()).map { String(decoding: $0, as: UTF8.self) }
    }

    @MainActor
    private static func value(_ result: MCPToolResult) -> JSONValue? {
        result.isError ? nil : try? JSONValue.decode(Data(result.text.utf8))
    }
}
