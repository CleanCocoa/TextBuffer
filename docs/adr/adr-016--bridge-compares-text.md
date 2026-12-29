---
status: accepted
date: 2026-12-29
title: "ADR-016: The AppKit history bridge compares the view with a copy of its text"
---

# ADR-016: The AppKit history bridge compares the view with a copy of its text

## Context

`NSTextViewOperationLogBridge` mirrors edits of an `NSTextView` into an `OperationLog`. A delegate announces an edit in `shouldChangeText` and confirms it in `textDidChange`. AppKit does not report that a delegate refused an edit, and delegates may start edits inside these callbacks. The order of callbacks therefore does not tell which edit happened. Repairs that added rules for certain orders (DEF-030, DEF-037) left others open (DEF-040).

`NSTextStorage` reports each character change with a range. That range alone does not tell either. Highlighting in the same editing pass widens it to a paragraph, and a refused edit can then fit as well as the real one.

## Decision

The bridge keeps the text its log fits as a `TextRope`. The text storage's `didProcessEditing` notification tells which part to compare. A forwarded edit is recorded when it turns the copy into the view's text there. When no forwarded edit does, the history is discarded.

Marked text is compared once, when the composition ends. Everything that changed since it began becomes one undo step.

Forwarding stays necessary. It separates edits the user can undo from changes by the host, and supplies the selection before the edit.

## Consequences

- What is recorded always fits the text, whichever order callbacks take and however an edit is applied: in steps, inside an editing group, or beside highlighting.
- The bridge needs memory for a second copy of the text as UTF-8 and time to create it. An edit costs a comparison of the reported range, usually one paragraph. In a debug build with 10 MB of text that was 0.07 ms per keystroke. `sendableSnapshot()` shares the copy instead of reading the view.
- Hosts that change characters without forwarding lose the history at once. Before, it stayed and no longer fitted the text. This includes the mutating methods of `NSTextViewBuffer`, a second view on the same storage, and a storage delegate that changes characters.
- An edit made inside the callback of another accepted edit is recorded like any other. Both can be undone.
- Undo and redo do nothing during a composition.
- An exchanged text storage keeps the history only if its text is equal.
- `TextRope` holds U+FFFD for half a surrogate pair. Deleting such a half from the view and undoing puts U+FFFD there. Joining two halves to a pair and editing directly before a lone second half discard the history.
- `log` is empty when the text changed in a way no forwarded edit explains. During a composition or an open `beginEditing()` group it still fits the text from before.
- An unannounced change that happens to equal an edit refused earlier becomes an undo step.

## Alternatives

- **Match the reported range against forwards without a copy.** Implemented first. Fails when highlighting widens the range.
- **Keep a stack of forwards and match callbacks.** A refusal and a pending outer edit look the same.
- **Record changes that were not forwarded as well.** Possible with the copy. Loading another document into the view would then become an undo step.
