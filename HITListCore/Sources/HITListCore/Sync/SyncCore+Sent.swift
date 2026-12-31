import Foundation

// What this device last sent for a record and has had no answer for (`dev/SYNC-ENGINE.md` M5 and M7, amended
// 2026-11-15). A save iCloud accepted whose answer was lost (the network dropped on the way back, the app died before
// `sent`) leaves this device's base where it was, or leaves none when the record was new here. Then:
//
// - with no base, the next meeting was M5, the record changed last kept whole, so an edit made here after the send and
//   one made elsewhere could not both survive (brief 145: zone seed 270, memory seed 259). Now what was sent is the
//   base, and the two are settled as M7;
// - with a base, a field the person changed back after the send read as never changed, and iCloud's copy of this
//   device's own earlier value won over it (seed 284: a task un-completed that completed itself again). Now, field by
//   field, the value that was sent and that iCloud holds is what the two agreed on (`agreedThroughSends`).
//
// Written to the ledger before `recordToSend` answers (a crash after the save and before its answer finds it on disk),
// one fact per key, what was sent since the last answer; forgotten when a send is answered or a base lands for the key, and
// worth nothing once the memory is forgotten (`sentEpoch` moves on: a lost zone, a lost transport state). Read whole at a
// start. Never used for a deletion, never by the compare (a send without an answer is not an agreement).
//
// **Every one of them, not the last alone** (round 45, the review of brief 240): a send is made again without a fetch between
// (`PatientTransport`, `goesWithoutAFetch`), so the first may have arrived and the second, with what the person changed
// meanwhile in it, not. Against the second alone iCloud's older record read as another device's change, and the person's was
// lost everywhere.

extension SyncCore {
    /// What is kept per key: the memory it belongs to, and the record sent last (as a base keeps it).
    struct RememberedSend: Codable {
        var epoch: Int
        var record: SyncRecord
        /// Those sent before it that had no answer either, the oldest first (nil: none, and in a fact an earlier build wrote).
        var earlier: [SyncRecord]?
    }

    /// How many sends of one record are remembered: the first, and the newest.
    static let sendsRemembered = 8

    static let sentPrefix = "sent|"
    static func sentFact(_ key: SyncKey) -> String { sentPrefix + key.description }

    /// Writes down what is about to be sent for `key`. False when the ledger could not take it: then nothing is sent
    /// (the brain is held, as for every write that fails).
    func rememberSend(_ record: SyncRecord, for key: SyncKey) async -> Bool {
        let kept = Self.base(record)
        var sends = remembered[key] ?? []
        let isAgain = sends.contains(kept)
        if isAgain { sentAgain.insert(key) } else { sentAgain.remove(key) }
        if sends.last == kept { return true }
        sends.removeAll { $0 == kept }
        // Once iCloud holds one it refuses those after it (T6): the first is the likeliest to be the one it took.
        if sends.count >= Self.sendsRemembered { sends.remove(at: 1) }
        var write = LedgerWrite()
        write.facts[Self.sentFact(key)] = rememberedFact(sends + [kept])
        do {
            try await commit(write)
        } catch {
            await fail(SyncFailureWords.recordsNotSaved, error)
            return false
        }
        remembered[key] = sends + [kept]
        return true
    }

    func rememberedFact(_ sends: [SyncRecord]) -> Data? {
        guard let last = sends.last else { return nil }
        return try? JSONEncoder().encode(RememberedSend(epoch: sentEpoch, record: last, earlier: sends.count > 1 ? Array(sends.dropLast()) : nil))
    }

    /// The sends of `key` nobody answered before the last, which iCloud has just refused; nil: there were none, and the record
    /// it holds is no work of this device's (two devices made the item, or send it again after a lost zone: M5).
    func sendsBefore(_ key: SyncKey) -> [SyncRecord]? {
        guard let sends = remembered[key] else { return nil }
        let before = sentAgain.contains(key) ? sends : Array(sends.dropLast())
        return before.isEmpty ? nil : before
    }

    /// Which of the `sends` nobody answered iCloud took, by what it holds now (another device may have changed it since): the
    /// one most like it. As like as each other: the earlier, so that what differs between them counts as changed here since,
    /// and is settled by time where another device changed it too.
    static func taken(_ sends: [SyncRecord], server: SyncRecord) -> SyncRecord? {
        guard sends.count > 1, let type = SyncSchema.type(server.key.type),
              let there = RecordMerge.normal(server)?.comparable else { return sends.first }
        var best: (send: SyncRecord, alike: Int)?
        for send in sends {
            guard let sent = RecordMerge.normal(send)?.comparable else { continue }
            let alike = type.fields.filter { sent.fields[$0.key] == there.fields[$0.key] }.count
            if best.map({ alike > $0.alike }) ?? true { best = (send, alike) }
        }
        return best?.send
    }

    /// What the ledger remembers of sends without an answer, read whole at a start. One written in an earlier memory
    /// (another epoch) is not used.
    func loadRememberedSends() async throws {
        remembered = [:]
        for (name, data) in try await ledger.facts(prefix: Self.sentPrefix) {
            guard let kept = try? JSONDecoder().decode(RememberedSend.self, from: data), kept.epoch == sentEpoch else { continue }
            _ = name
            remembered[kept.record.key] = (kept.earlier ?? []) + [kept.record]
        }
    }

    /// The sends of `key` this device has had no answer for, the newest last: those written down, an earlier run's among them (the
    /// app ended between two sends, and the second went without a fetch), and those of this run.
    func sendsWithoutAnswer(_ key: SyncKey) -> [SyncRecord] {
        let kept = remembered[key] ?? []
        let now: [SyncRecord] = unanswered[key] ?? []
        return kept + now.filter { !kept.contains($0) }
    }

    /// Adds to `write` the forgetting of what was remembered for `keys` (answered, or a base landed for them).
    func forgetSends(_ keys: [SyncKey], in write: inout LedgerWrite) {
        for key in keys where remembered[key] != nil {
            write.facts.updateValue(nil, forKey: Self.sentFact(key))
        }
    }
}
