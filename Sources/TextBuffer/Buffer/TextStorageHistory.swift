#if os(macOS)
import AppKit

/// Capture the range AppKit actually processed, including writes through
/// the original wrapper and attributes fixed at the end of a storage edit.
@MainActor
final class TextStorageHistory: NSObject {
    private let storage: NSTextStorage
    private let previous: NSMutableAttributedString
    private let record: (NSRange, NSAttributedString) -> Void

    init(storage: NSTextStorage, record: @escaping (NSRange, NSAttributedString) -> Void) {
        self.storage = storage
        self.previous = NSMutableAttributedString(attributedString: storage)
        self.record = record
    }

    func capture<T>(_ body: () throws -> T) rethrows -> T {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(didProcess),
                           name: NSTextStorage.didProcessEditingNotification, object: storage)
        defer {
            center.removeObserver(self)
            // A surrounding edit may delay notifications, or a later observer
            // may change attributes after didProcess. AppKit clears editedMask
            // before returning, so compare the final storage to our snapshot.
            if !previous.isEqual(to: storage) {
                record(NSRange(location: 0, length: storage.length), previous)
            }
        }
        return try body()
    }

    @objc private func didProcess() {
        let new = storage.editedRange
        let old = NSRange(location: new.location, length: new.length - storage.changeInLength)
        let removed = previous.attributedSubstring(from: old)
        let inserted = storage.attributedSubstring(from: new)
        record(new, removed)
        previous.replaceCharacters(in: old, with: inserted)
    }
}
#endif
