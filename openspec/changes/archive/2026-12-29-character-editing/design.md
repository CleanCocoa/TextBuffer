# Design

## Context

UTF-16 is the interchange format for NSRange, transfer and history. AppKit already manages native editing. In-memory editors need a predictable choice of a whole character for user actions.

## Goals / Non-Goals

Support logical navigation, replacement and deletion in memory. Leave visual movement, marked text and native commands with AppKit.

## Decisions

ADR-015 places a stateless command planner over the primitive operations. Validate scalar endpoints before history capture. A command computes a whole-character range, then derives the visible selection from the edited text. Preserve exact inverse spans per ADR-009 and group selection per ADR-008. Only plain memory storage may supply character commands to an undo wrapper.

## Risks / Trade-offs

Leaf-local queries rely on ADR-012. A change to flag pairing can propagate across subtrees, so include the affected run when splicing. Mutable string queries may copy the whole backing string. An unrecordable AppKit change invalidates history on commit. A veto leaves history intact.
