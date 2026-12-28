import SwiftData

extension ModelContext {
    /// Takes back everything since the last save, as after a save that failed: new rows go, changed and deleted ones are what the
    /// store has, and what is read next is that. Use it on the main context in place of `rollback()`.
    ///
    /// `rollback()` by itself is not enough, on two counts:
    /// - A new row stays on the Group it was put in, and the next save writes it as a blank task (`TodoistImporter`): the new rows
    ///   are deleted by hand first.
    /// - Before iOS and macOS 27 it is over only with the next fetch, and that fetch still brings what was taken back: a task that
    ///   could not be added or renamed was still there, and reading a Group that had been made with it ended the app (round 43,
    ///   GitHub's macOS 26: "This model instance was invalidated"). So each kind of row is fetched once here, and a new row that
    ///   still comes is deleted again.
    ///
    /// Ten kinds of change were tried both ways, each in a process of its own: on macOS 26 a `rollback()` with no fetch after it
    /// was right for none of them, this for all ten, and on macOS 27 both were (`TakeBackTests` has the same ten).
    func takeBack() {
        let new = insertedModelsArray
        for model in new { delete(model) }
        rollback()
        let gone = Set(new.map(\.persistentModelID))
        func settle<Model: PersistentModel>(_ type: Model.Type) {
            for model in (try? fetch(FetchDescriptor<Model>())) ?? [] where gone.contains(model.persistentModelID) { delete(model) }
        }
        for type in HITListSchema.models { settle(type) }
    }
}
