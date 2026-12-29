# 015 Whole-character editor commands

Accepted 2026-12-29. A headless editor lacks AppKit's command handling.
Provide opt-in commands on memory buffers and their undo owners. Compute
Swift Character ranges in UTF-16 coordinates and use the same primitive
mutations as programmatic clients. Reject partial selections unless a caller
explicitly expands a scalar-aligned range. Keep exact inverse payloads even
when an edit joins adjacent characters. Resolve the visible caret toward
the command direction after the edit. AppKit retains native composition
and movement. Raw TextRope retains its nonthrowing contract.
