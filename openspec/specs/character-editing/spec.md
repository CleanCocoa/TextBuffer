# character-editing Specification

## Purpose
Give headless editors predictable whole-character actions while retaining scalar-level programmatic editing and exact history.

## Requirements

### Requirement: Editing boundaries
Throwing buffer mutations SHALL reject endpoints inside surrogate pairs before changing text, selection or history. In-memory character commands SHALL move and edit whole Swift Characters, reject partial selections for editing and restore exact text and selection through undo and redo.

#### Scenario: Skin tone picker
- **WHEN** replacing 👍🏽 at offset zero with 👍🏻
- **THEN** the complete emoji is replaced and the caret is at UTF-16 offset four

#### Scenario: Explicit expansion
- **WHEN** only the skin tone is selected
- **THEN** deletion fails and explicit expansion returns the entire emoji

#### Scenario: Invalid insertion
- **WHEN** an insertion point splits a surrogate pair
- **THEN** a BufferAccessFailure precedes any callback, mutation or undo capture

#### Scenario: Joining characters
- **WHEN** backward deletion joins CR and LF
- **THEN** the caret precedes the resulting CRLF and undo restores the exact former text and selection
