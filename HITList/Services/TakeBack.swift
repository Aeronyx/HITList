import Foundation
import SwiftData

/// After a save that failed (a full disk, for one). Before iOS and macOS 27 SwiftData needs more than its own `rollback()` then.
extension ModelContext {
    /// Posted by a context, on its own thread, before it takes back what was refused: nobody is to hold on to those rows any longer.
    static let takesBack = Notification.Name("HITList.ModelContext.takesBack")

    /// Takes back everything since the last save: new rows go, changed and deleted ones are what the store has, and what is read next is
    /// that. Use it on the main context in place of `rollback()`, which is not enough by itself, on two counts:
    /// - A new row stays on the Group it was put in, and the next save writes it as a blank task (`TodoistImporter`): the new rows
    ///   are deleted by hand first.
    /// - Before 27 what was taken back is still read once more (`readAfterAFailedSave`): a task that could not be added or renamed was
    ///   there all the same, and reading a Group that had been made with it ended the app (round 43, GitHub's macOS 26: "This model
    ///   instance was invalidated").
    /// - And a row somebody holds says what was refused until the read after that one: the editor's task had its new description already, so
    ///   Confirm, pressed again with room on the disk, found nothing to save and closed the card (round 45, GitHub's macOS 26). So it is
    ///   read twice.
    ///
    /// Ten kinds of change were tried both ways, each in a process of its own: on macOS 26 a `rollback()` with nothing read after it
    /// was right for none of them, this for all ten, and on macOS 27 both were (`TakeBackTests` has the same ten).
    func takeBack() {
        NotificationCenter.default.post(name: Self.takesBack, object: self)
        let new = insertedModelsArray
        for model in new { delete(model) }
        rollback()
        let gone = Set(new.map(\.persistentModelID))
        readAfterAFailedSave { if gone.contains($0.persistentModelID) { delete($0) } }
        if #unavailable(iOS 27, macOS 27) { readAfterAFailedSave() }
    }

    /// The same for the rows made since `before` (`insertedModelsArray`, then) and for nothing else: what the person changed earlier and no
    /// save has taken yet stays for the next one that can.
    func takeBackNew(since before: Set<PersistentIdentifier>) {
        NotificationCenter.default.post(name: Self.takesBack, object: self)
        let new = insertedModelsArray.filter { !before.contains($0.persistentModelID) }, gone = Set(new.map(\.persistentModelID))
        for model in new { delete(model) }
        readAfterAFailedSave { if gone.contains($0.persistentModelID) { delete($0) } }
    }

    /// Reads each kind of row once. Before iOS and macOS 27 the first fetch after a save that failed is not of what there is: a new row
    /// that still waits to be saved comes twice, and what was rolled back comes again; the fetch after it is right (macOS 26.7.3).
    /// `each` is given every row that came.
    func readAfterAFailedSave(_ each: (any PersistentModel) -> Void = { _ in }) {
        func read<Model: PersistentModel>(_ type: Model.Type) {
            for model in (try? fetch(FetchDescriptor<Model>())) ?? [] { each(model) }
        }
        for type in HITListSchema.models { read(type) }
    }
}
