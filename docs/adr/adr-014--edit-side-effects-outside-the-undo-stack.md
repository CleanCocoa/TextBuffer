---
status: accepted
date: 2026-08-08
title: "ADR-014: Edit side effects live outside the undo stack"
---

# ADR-014: Edit side effects live outside the undo stack

## Context

Some edits carry effects outside the buffer. The motivating case: pasting an image into a Markdown editor writes a file into an attachments folder *and* inserts an `![](path)` reference. One user gesture, two effects, only one of which the buffer records.

Undoing that edit removes the reference and leaves the file orphaned. Worse, the same text operation covers two distinct user intents — "drop the link, keep the imported file" and "I never wanted this image at all" — with nothing in the operation log to tell them apart.

The question is whether `OperationLog` should learn about external effects: an app-supplied payload on `UndoGroup`, a compensating-action hook, or a delegate that runs alongside `applyInverse`.

## Decision

The undo stack carries text and selection only. `OperationLog`, `UndoGroup`, and `BufferOperation` gain no knowledge of external resources, no side-effect payload, and no compensating-action hook.

Applications that attach external resources to edits are expected to:

1. Treat undo as text-only — undoing an insertion never deletes a file.
2. **Derive** the set of live references by scanning buffer content, rather than tracking references as edits apply and revert.
3. Reclaim unreferenced resources through a separate, explicit sweep, not from inside an undo.

The library already exposes everything this requires: per-operation ranges on `BufferOperation`, group boundaries, and `actionName` on `UndoGroup`.

## Rationale

Undo must be redoable. If undo deletes the file, redo has to recreate it, so the bytes must be retained either way — "delete on undo" is only ever "move to a holding area owned by the undo stack." It relocates the storage instead of avoiding it, and makes the resource's lifetime depend on stack state that does not survive a crash or a document reopen.

Deriving references from content is correct in cases tracked bookkeeping is not: external edits, file sync, hand-edited documents, and recovery after a crash. Tracking is a cache of something the text already says.

## Alternatives considered

**Side-effect payload on `UndoGroup`.** Let the app hang an opaque token on the group and key its own ledger to it. `UndoGroup` is `Sendable, Equatable`; an arbitrary payload puts pressure on both conformances, and the synthesized `Equatable` would have to decide whether two groups differing only in payload are the same undo step. It buys nothing a content scan does not already provide.

**Compensating actions registered with the group.** Run an app closure when a group is undone. This makes undo effectful and asymmetric — the redo path would need the mirror closure, and a partially-applied group after a thrown error has no defined state. It also puts app I/O on the undo path, which must stay cheap.

**Disambiguate the two intents at undo time.** Prompt the user, or record intent as group metadata. The prompt interrupts a reflexive ⌘Z; the metadata is guessed at edit time, long before the user knows which they meant. Both resolve at the wrong moment. The intent is better served by a separate affordance after the undo lands.

**Embed attachment bytes in the document** (RTFD-style). Removes the problem entirely, since there is no external file to orphan. Not available to a plain-text buffer, and incompatible with the portability that motivates Markdown references.

## Consequences

- **Undo stays total and cheap.** No I/O on the undo path, no failure mode mid-group, no ordering constraint between text restoration and resource cleanup.
- **Orphaned resources are expected, not exceptional.** Applications need a reclamation story — a sweep on save or close, ideally into a trash folder with a grace period, so the destructive step is recoverable and never triggered by ⌘Z.
- **Content-addressed resource storage composes well with this.** Naming a file by the hash of its bytes makes duplicate pastes a single file with two references, so undoing one leaves the other intact and reference counts fall out of the content scan without ordering rules.
- **The "I never wanted this" intent needs a separate affordance.** A prompt offered after the undo, or a standing cleanup command. Out of scope for this library.
- **AppKit hosts still group the paste as one user step.** `beginUndoGrouping`/`endUndoGrouping` around the edit keeps it a single ⌘Z. Nothing about the file is registered with the undo manager.
- **Applications that ignore this take on a correctness burden the library will not carry.** Tracking references through applied and reverted groups is defensible only if the document is never touched from outside the editor.

## Prior art

The convention across editors that store attachments as sibling files is undo-removes-the-link, file-stays, sweep-separately: org-mode's `org-attach` leaves files on link removal and reconciles via `org-attach-sync`; Joplin, Zettlr, and Logseq each pair link removal with an orphan scan rather than an undo-time delete. Git generalizes the same shape — content-addressed store, `gc` for unreachable objects, reflog as the grace period.
