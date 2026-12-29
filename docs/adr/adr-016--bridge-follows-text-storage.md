---
status: accepted
date: 2026-12-29
title: "ADR-016: The AppKit history bridge follows the text storage"
---

# ADR-016: The AppKit history bridge follows the text storage

## Context

`NSTextViewOperationLogBridge` mirrors edits of an `NSTextView` into an `OperationLog`. A delegate announces an edit in `shouldChangeText` and confirms it in `textDidChange`. AppKit does not report that a delegate refused an edit. Delegates may also start edits inside these callbacks. The order of callbacks therefore does not tell which edit happened. Two repairs that added rules for certain orders (DEF-030, DEF-037) left others open and introduced a new one (DEF-040).

## Decision

The bridge observes `NSTextStorage.willProcessEditingNotification` of its view. A character change is recorded when it matches an edit forwarded since the previous change. A change that matches none discards the history.

Forwarding stays necessary. The storage reports a change after it happened, when the replaced text and the old selection are gone.

## Consequences

- Refused edits need no handling. They change no characters.
- Hosts that change characters without forwarding lose the history at once. Before, it stayed and no longer fitted the text.
- Several forwarded edits inside one `beginEditing()` group arrive as one change and discard the history.
- When attributes change in the same group, the reported range is wider than the edit. If several forwards then fit, the history is discarded instead of guessing.
- Undo and redo do nothing during a composition.

## Alternatives

- **Compare the whole text after each edit.** Detects every mismatch, but costs time and memory in proportion to the document for each keystroke.
- **Keep a stack of forwards and match callbacks.** Still guesses, because a refusal and a pending outer edit look the same.
