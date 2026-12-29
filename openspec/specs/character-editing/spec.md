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

### Requirement: Explicit UTF-16 positions
Character queries and `replaceCharacter` SHALL take positions as `UTF16Offset` and SHALL NOT accept a bare integer or a `String.Index`. The receiving buffer SHALL check each position against its current text. A position converted from a `String.Index` SHALL be relative to the start of the given String or Substring.

#### Scenario: Position from a source index
- **WHEN** converting the index of the second Character in 👍🏽👍🏻 with that string as source
- **THEN** the position is UTF-16 offset four and addresses the second emoji in a buffer with the same contents

#### Scenario: Position from a Substring
- **WHEN** converting the start index of a Substring with that Substring as source
- **THEN** the position is zero

#### Scenario: Unit is not spelled out
- **WHEN** a client passes an integer literal, an `Int` or a `String.Index` as a character position
- **THEN** the call does not compile

#### Scenario: Position inside a Character
- **WHEN** replacing the character at an offset inside 👍🏽
- **THEN** a BufferAccessFailure leaves the text unchanged
