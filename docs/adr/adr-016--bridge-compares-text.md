---
status: accepted
date: 2026-12-29
title: "ADR-016: The AppKit history bridge follows the text storage"
---

# ADR-016: The AppKit history bridge follows the text storage

## Context

`NSTextViewOperationLogBridge` mirrors edits of an `NSTextView` into an `OperationLog`. A delegate announces an edit in `shouldChangeText` and confirms it in `textDidChange`. AppKit does not report that a delegate refused an edit. Delegates may also start edits inside these callbacks. The order of callbacks therefore does not tell which edit happened. Two repairs that added rules for certain orders (DEF-030, DEF-037) left others open and introduced a new one (DEF-040).

## Decision

The bridge observes the `willProcessEditing` and `didProcessEditing` notifications of the view's `NSTextStorage`. It folds all character changes since the last recorded edit into one replaced range. A forwarded edit is recorded when that range lies inside the forwarded one and the text there now equals the forwarded replacement. Nothing outside changed and the inside is as announced, so the edit is proven, in one step or several. Everything else discards the history.

Forwarding stays necessary. The storage reports a change after it happened, when the replaced text and the old selection are gone.

## Consequences

- Refused edits need no handling. They change no characters.
- Hosts that change characters without forwarding lose the history at once. Before, it stayed and no longer fitted the text.
- Several forwarded edits, an undo or a redo inside an open `beginEditing()` group arrive as one late change and discard the history.
- The mutating methods of `NSTextViewBuffer` forward nothing, so they discard the history unless the caller announces the edit.
- When attributes change in the same group, the reported range is wider than the edit and characters around it could have changed too. The bridge then trusts a single fitting forward and discards the history when several fit.
- A storage delegate that adds or removes characters discards the history. One that exchanges characters for equally many others goes unnoticed, as before. Detecting it would need a copy of the text.
- Two views on one storage with a bridge each: an edit in one view discards the history of the other.
- Undo and redo do nothing during a composition.

## Alternatives

- **Compare the whole text after each edit.** Detects every mismatch, but costs time and memory in proportion to the document for each keystroke.
- **Keep a stack of forwards and match callbacks.** Still guesses, because a refusal and a pending outer edit look the same.
