## ADDED Requirements
### Requirement: Editing boundaries
Throwing buffer mutations SHALL reject endpoints inside surrogate pairs before changing text, selection or history. In-memory character commands SHALL move and edit whole Swift Characters, reject partial selections for editing and restore exact text and selection through undo and redo.

#### Scenario: Skin tone picker
- **WHEN** replacing 👍🏽 at offset zero with 👍🏻
- **THEN** the complete emoji is replaced and the caret is at UTF-16 offset four
