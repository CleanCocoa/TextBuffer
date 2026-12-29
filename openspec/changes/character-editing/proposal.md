## Why
Headless editors need predictable Unicode commands.

## What Changes
Add CharacterEditing and reject malformed UTF-16 edits.

## Impact
Throwing edits splitting surrogate pairs now fail. See ADR-015.
