import Foundation

/// What HITList and the person's own relay say to each other for the connector of their Claude account (round 42; the
/// relay's side is `relay/stream-inbox/connector.js`, the contract `dev/briefs/ROUND-42.md`). Claude, in Duet, on the web, on a
/// phone or on a Mac, asks the relay; the relay hands each request to HITList on one device, over a socket that device
/// keeps open; HITList does it with its own code and answers. The relay knows nothing about tasks.
///
/// Pure: the requests are built here, the messages read and written here, and `ConnectorSession` says what each asks for.
/// Every request carries the inbox key the Stream ring's pages keep (`InboxLink`), as every other to the relay does.
public enum ConnectorAPI {
    public static let version = 1
    /// How long a request may take (the socket aside).
    public static let timeout: TimeInterval = 15
    /// The most of a tool's answer that goes back: Claude takes about 150,000 characters, and the relay may add a few
    /// thousand of its own (how changes that waited have ended).
    public static let maxAnswer = 140_000
    /// The most the relay keeps as the copy it answers from while every device sleeps.
    public static let maxCopy = 400_000

    public enum Endpoint: String, CaseIterable, Sendable {
        case status = "/connector/status"
        case code = "/connector/code"
        case disconnect = "/connector/disconnect"
        case socket = "/connector/socket"

        public var method: String { self == .code || self == .disconnect ? "POST" : "GET" }
    }

    public static func request(_ endpoint: Endpoint, link: InboxLink) -> URLRequest {
        var request = URLRequest(url: link.url(endpoint.rawValue), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = endpoint.method
        request.setValue("Bearer \(link.key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if endpoint.method == "POST" {
            request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// The socket this device keeps open: the relay's address as a WebSocket's, the key in the header, never in the address.
    public static func socket(device: String, platform: String, link: InboxLink) -> URLRequest {
        var parts = URLComponents(url: link.url(Endpoint.socket.rawValue), resolvingAgainstBaseURL: false)!
        parts.scheme = parts.scheme == "http" ? "ws" : "wss"
        parts.queryItems = [URLQueryItem(name: "device", value: device), URLQueryItem(name: "platform", value: platform)]
        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("Bearer \(link.key)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Answered `pong` by the relay without waking anything there.
    public static let ping = "ping"
    public static let pong = "pong"
}

/// The relay's word on the connector, for Settings.
public struct ConnectorStatus: Decodable, Equatable, Sendable {
    /// An app that signed in: "Claude".
    public struct App: Decodable, Equatable, Sendable {
        public var name: String
        public var since: Date?
        public var lastUsedAt: Date?

        public init(name: String, since: Date? = nil, lastUsedAt: Date? = nil) {
            self.name = name; self.since = since; self.lastUsedAt = lastUsedAt
        }
    }

    public struct Device: Decodable, Equatable, Sendable {
        public var device: String
        public var platform: String?
        public var connected: Bool
        public var lastSeenAt: Date?
        /// What that device lets Claude see, in its own words.
        public var sees: String?

        public init(device: String, platform: String? = nil, connected: Bool = false, lastSeenAt: Date? = nil, sees: String? = nil) {
            self.device = device; self.platform = platform; self.connected = connected; self.lastSeenAt = lastSeenAt; self.sees = sees
        }
    }

    public struct Copy: Decodable, Equatable, Sendable {
        public var asOf: Date?
        public var characters: Int?

        public init(asOf: Date?, characters: Int? = nil) { self.asOf = asOf; self.characters = characters }
    }

    /// What the person gives Claude: `https://…/mcp`.
    public var address: URL
    public var apps: [App]
    public var devices: [Device]
    public var copy: Copy?
    /// Changes Claude asked for that wait for a device.
    public var waiting: Int

    public init(address: URL, apps: [App] = [], devices: [Device] = [], copy: Copy? = nil, waiting: Int = 0) {
        self.address = address; self.apps = apps; self.devices = devices; self.copy = copy; self.waiting = waiting
    }

    private enum Keys: String, CodingKey { case address, apps, devices, copy, waiting }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        address = try c.decode(URL.self, forKey: .address)
        apps = try c.decodeIfPresent([App].self, forKey: .apps) ?? []
        devices = try c.decodeIfPresent([Device].self, forKey: .devices) ?? []
        copy = try c.decodeIfPresent(Copy.self, forKey: .copy)
        waiting = try c.decodeIfPresent(Int.self, forKey: .waiting) ?? 0
    }

    /// Whether `address` is this relay's own connector and nothing else: what Settings offers to copy.
    public func isAddress(of link: InboxLink) -> Bool { address == link.url("/mcp") }

    /// The other devices that let Claude see something else than this one (`sees`) and still answer for it.
    public func differing(from sees: String, on device: String?) -> [Device] {
        devices.filter { $0.device != device && $0.sees != nil && $0.sees != sees }
    }
}

/// The code a person types on the page Claude opens: ten minutes, one use.
public struct ConnectorCode: Decodable, Equatable, Sendable {
    public var code: String
    public var expiresAt: Date

    public init(code: String, expiresAt: Date) { self.code = code; self.expiresAt = expiresAt }
}

/// One request of Claude's.
public struct ConnectorCall: Equatable, Sendable {
    public var id: String
    public var tool: String
    public var arguments: [String: JSONValue]
    /// When Claude asked: "tomorrow" in a change that waited overnight is the day after it was asked for.
    public var askedAt: Date
    /// The relay's word; nothing here leans on it.
    public var readOnly: Bool

    public init(id: String, tool: String, arguments: [String: JSONValue] = [:], askedAt: Date, readOnly: Bool = false) {
        self.id = id; self.tool = tool; self.arguments = arguments; self.askedAt = askedAt; self.readOnly = readOnly
    }

    /// The relay keeps a change three days at the most, so a moment outside that, or one yet to come, is no moment it can
    /// have been asked at.
    public static let keptAtMost: TimeInterval = 4 * 86_400

    /// The moment the call is read and done as of.
    public func moment(now: Date) -> Date {
        askedAt <= now && now.timeIntervalSince(askedAt) <= Self.keptAtMost ? askedAt : now
    }
}

/// A message from the relay.
public enum ConnectorMessage: Equatable, Sendable {
    /// The socket is open for business; `wantsDefinitions`: the relay lacks this app's tools.
    case welcome(wantsDefinitions: Bool)
    case offer(ConnectorCall)
    /// The call is this device's: do it.
    case go(id: String)
    /// Not any more.
    case gone(id: String)
    /// The answer to a `ping`.
    case pong
    /// A word of a later relay's, or nothing that can be read: left alone.
    case unknown

    public init(_ text: String) {
        guard text != ConnectorAPI.pong else { self = .pong; return }
        guard let fields = (try? JSONValue.decode(Data(text.utf8)))?.objectValue, let type = fields["type"]?.stringValue else {
            self = .unknown
            return
        }
        let id = fields["id"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        switch (type, id) {
        case ("welcome", _):
            self = .welcome(wantsDefinitions: fields["want"]?.arrayValue?.contains("definitions") ?? false)
        case ("offer", let id?):
            guard let tool = fields["tool"]?.stringValue, let asked = fields["askedAt"]?.stringValue.flatMap(InboxAPI.parseDate) else {
                self = .unknown
                return
            }
            self = .offer(ConnectorCall(id: id, tool: tool, arguments: fields["arguments"]?.objectValue ?? [:], askedAt: asked,
                                        readOnly: fields["readOnly"]?.boolValue ?? false))
        case ("go", let id?): self = .go(id: id)
        case ("gone", let id?): self = .gone(id: id)
        default: self = .unknown
        }
    }
}

/// A message to the relay.
public enum ConnectorReply: Equatable, Sendable {
    case hello(app: String, definitions: String, sees: String)
    case definitions(ConnectorDefinitions)
    /// This device will do the call it was offered.
    case take(id: String)
    case result(id: String, text: String, isError: Bool)
    /// What the relay may answer from while no device does; nil takes it away.
    case copy(asOf: Date, text: String?)
    /// Nothing more for this socket.
    case bye

    public var text: String {
        let value: JSONValue = switch self {
        case .hello(let app, let definitions, let sees):
            ["type": "hello", "protocol": .int(ConnectorAPI.version), "app": .string(app), "definitions": .string(definitions), "sees": .string(sees)]
        case .definitions(let definitions):
            ["type": "definitions", "hash": .string(definitions.hash), "instructions": .string(definitions.instructions), "tools": .array(definitions.tools)]
        case .take(let id): ["type": "take", "id": .string(id)]
        case .result(let id, let text, let isError): ["type": "result", "id": .string(id), "text": .string(text), "isError": .bool(isError)]
        case .copy(let asOf, let text): ["type": "copy", "asOf": .string(asOf.formatted(.iso8601)), "text": text.map(JSONValue.string) ?? .null]
        case .bye: ["type": "bye"]
        }
        return (try? value.compactData()).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

/// The tools as Claude is told of them, and a name for them that changes when they do.
public struct ConnectorDefinitions: Equatable, Sendable {
    public let instructions: String
    public let tools: [JSONValue]
    public let hash: String

    public init(instructions: String, tools: [MCPTool]) {
        self.instructions = instructions
        self.tools = tools.map(\.json)
        // Not a secret and not a seal: a short name two sides compare (FNV-1a, 64 bits).
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        let whole = (try? JSONValue.array([.string(instructions)] + self.tools).compactData()) ?? Data()
        for byte in whole { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        self.hash = String(hash, radix: 16)
    }

    /// This app's own.
    public static let current = ConnectorDefinitions(instructions: ClaudeTools.instructions, tools: ClaudeTools.all)
}

/// This device's side of the talk: what each message asks for. A call is done after `go` and never before, and once: a call
/// whose number was done here is not done again, whatever is said, also over a socket opened since.
public struct ConnectorSession: Sendable {
    public enum Step: Equatable, Sendable {
        case send(ConnectorReply)
        case run(ConnectorCall)
        /// The relay is there and listens: the copy may follow.
        case welcomed
    }

    private struct Offer: Sendable { var call: ConnectorCall, takenAt: Date }
    private var offered: [String: Offer] = [:]
    private var done: [String] = []
    /// How many numbers are remembered; a call lives a minute, one that waited three days.
    private static let remembered = 500

    /// How the last changes ended, said again over the next socket: one that broke may have swallowed the answer, and Claude
    /// would hear that nobody knows. The relay hears it once: it knows the number, or that it needs it no more.
    private struct Answer: Sendable { var at: Date, reply: ConnectorReply }
    private var answers: [Answer] = []
    private var isNew = false
    static let saidAgainFor: TimeInterval = 600
    static let saidAgainAtMost = 20

    /// `go` follows `take` in a moment. One heard later than this comes out of a sleep: an iPhone suspended in between hears it when
    /// it is opened next, long after Claude was told that nobody knows and may have asked anew. Then it is not done, and said not to be.
    static let goesWithin: TimeInterval = 30
    static let tooLate = "HITList was asleep on this device when its turn came, so this was not done. Ask again if it is still wanted."

    public init() {}

    /// A socket opened anew: what was offered over the last one is not this device's.
    public mutating func reopened() {
        offered = [:]
        isNew = true
    }

    /// The call was done and `reply` is its answer. A question's is not kept: the relay asks again.
    public mutating func answered(_ call: ConnectorCall, with reply: ConnectorReply, now: Date) {
        guard !call.readOnly else { return }
        answers = answers.filter { abs(now.timeIntervalSince($0.at)) < Self.saidAgainFor }.suffix(Self.saidAgainAtMost - 1) + [Answer(at: now, reply: reply)]
    }

    /// Whether a call was taken that no `go` or `gone` has answered yet.
    public var waitsForWord: Bool { !offered.isEmpty }

    public mutating func hear(_ message: ConnectorMessage, definitions: ConnectorDefinitions = .current, now: Date = Date()) -> [Step] {
        switch message {
        case .welcome(let wantsDefinitions):
            let again = isNew ? answers.filter { abs(now.timeIntervalSince($0.at)) < Self.saidAgainFor }.map { Step.send($0.reply) } : []
            isNew = false
            return again + (wantsDefinitions ? [.send(.definitions(definitions))] : []) + [.welcomed]
        case .offer(let call):
            guard !done.contains(call.id) else { return [] }
            offered[call.id] = Offer(call: call, takenAt: now)
            return [.send(.take(id: call.id))]
        case .go(let id):
            guard let offer = offered.removeValue(forKey: id), !done.contains(id) else { return [] }
            done.append(id)
            if done.count > Self.remembered { done.removeFirst(done.count - Self.remembered) }
            guard abs(now.timeIntervalSince(offer.takenAt)) <= Self.goesWithin else {
                let reply = ConnectorReply.result(id: id, text: Self.tooLate, isError: true)
                answered(offer.call, with: reply, now: now)
                return [.send(reply)]
            }
            return [.run(offer.call)]
        case .gone(let id):
            offered[id] = nil
            return []
        case .pong, .unknown:
            return []
        }
    }
}
