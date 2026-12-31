import Foundation
import CloudKit

/// CloudKit's errors in plain words (round 45, brief 240). George's iPhone, 2026-12-30: "Sync paused: networkFailure (4): The
/// operation couldn't be completed. (CKErrorDomain error 4.)". Nobody reads a domain, a code or a name of CloudKit's again:
/// every code has its words here, for the bolt, Settings, Shared Tasks and any line that says why, and a test goes through
/// all of them. What the code was, and what lay under it, is for the sync log (`causes`).
enum CloudErrorWords {
    /// A few words that stand after "Sync paused: " or "Nothing was synced: ".
    static func plain(_ code: CKError.Code) -> String {
        switch code {
        case .networkUnavailable, .networkFailure: "network unavailable"
        case .serverResponseLost: "the connection to iCloud dropped"
        case .notAuthenticated: "not signed in to iCloud"
        case .accountTemporarilyUnavailable: "iCloud needs you to sign in again"
        case .managedAccountRestricted: "this iCloud account isn't allowed to sync"
        case .quotaExceeded: "iCloud storage is full"
        case .serviceUnavailable, .requestRateLimited, .zoneBusy: "iCloud is busy, will retry"
        case .userDeletedZone: "iCloud data was deleted"
        case .zoneNotFound: "HITList's data isn't in iCloud"
        case .badContainer, .missingEntitlement, .permissionFailure, .badDatabase: "app can't use iCloud"
        case .incompatibleVersion: "update HITList"
        case .serverRejectedRequest, .invalidArguments, .constraintViolation, .referenceViolation: "iCloud rejected a change"
        case .limitExceeded: "too many changes at once"
        case .partialFailure, .batchRequestFailed: "some changes didn't sync"
        case .serverRecordChanged: "another device changed the same item"
        case .unknownItem: "iCloud no longer has an item"
        case .changeTokenExpired: "everything has to be fetched again"
        case .resultsTruncated: "iCloud sent only a part"
        case .operationCancelled: "sync was interrupted"
        case .assetFileNotFound, .assetFileModified, .assetNotAvailable: "a picture couldn't be synced"
        case .tooManyParticipants: "too many people share these tasks"
        case .alreadyShared: "these tasks are already shared"
        case .participantMayNeedVerification: "open the invitation again to confirm it's you"
        case .participantAlreadyInvited: "an invitation is already waiting"
        case .internalError: fallback
        @unknown default: fallback
        }
    }

    static let fallback = "iCloud had a problem of its own"

    /// For an error of any kind; nil when it is none of CloudKit's.
    static func plain(_ error: any Error) -> String? {
        code(of: error).map(plain)
    }

    /// CloudKit's code of an error, bridged or not.
    static func code(of error: any Error) -> CKError.Code? {
        let error = error as NSError
        return error.domain == CKErrorDomain ? CKError.Code(rawValue: error.code) : nil
    }

    /// Whether a sentence is the system's own way of saying nothing: "The operation couldn’t be completed. (CKErrorDomain
    /// error 4.)".
    static func namesACode(_ text: String) -> Bool {
        text.contains("Domain") || text.contains("operation couldn") || text.range(of: #"error -?\d"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Whether a sentence of the system's is one a person can read: short, and none that says only that there was an error ("A
    /// Core Data error occurred.").
    static func isReadable(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 60 && !namesACode(text) && !text.localizedCaseInsensitiveContains("error")
    }

    // MARK: - For the sync log

    /// "networkFailure ← NSURLErrorDomain -1001 ← kCFErrorDomainCFNetwork -1001": an error and what lies under it, by name,
    /// domain and number. Never its words: they may name an address.
    static func causes(of error: any Error) -> String {
        var names: [String] = []
        var next: NSError? = error as NSError
        while let one = next, names.count < 5 {
            let name = SyncLogFormat.ckErrorName(one) ?? "\(one.domain) \(one.code)"
            if names.last != name { names.append(name) }
            next = one.userInfo[NSUnderlyingErrorKey] as? NSError
                ?? (one.userInfo[NSMultipleUnderlyingErrorsKey] as? [any Error])?.first.map { $0 as NSError }
        }
        return names.joined(separator: " ← ")
    }

    /// `CKErrorRetryAfterKey`, of the error or of one under it.
    static func retryAfter(_ error: any Error) -> TimeInterval? {
        var next: NSError? = error as NSError
        for _ in 0..<5 {
            guard let one = next else { return nil }
            if let seconds = (one.userInfo[CKErrorRetryAfterKey] as? NSNumber)?.doubleValue, seconds > 0 { return seconds }
            next = one.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return nil
    }
}
