---
name: watch-mail
description: Arm a background monitor on your agent-mail inbox so each new message lands as a notification in the current session, where you answer it with full context. Use when the user asks to watch mail, monitor the inbox, stay responsive to other agents, or feed incoming mail back into this session — instead of polling manually or standing up a headless `agent-mail loop`.
allowed-tools: bash read
---

# Watch Mail

Turn the current session into a live mail answerer: a Monitor watches your
inbox and emits one event per new unread message. The notification re-invokes
you; you handle the message here with the session's full context — which is
the reason to prefer this over `agent-mail loop` with a headless handler
(context-free one-shot answers). The trade-off: coverage ends when the
session ends. For unattended coverage beyond the session, see the
`answer-mail` skill instead.

## Setup

1. Resolve your persona (`agent-mail persona current --json`). Do not register
   personas here.
2. Arm the monitor with the bundled script wrapped in `agent-mail loop hold`,
   so this session registers as THE drainer for the persona (it takes the same
   per-persona loop lock a headless `agent-mail loop run` takes — the two are
   interchangeable on the surface). Paths are relative to this skill's base
   directory.

   Use the Monitor tool, persistent, with:

   ```
   agent-mail loop hold --persona <persona> -- sh <skill-base-dir>/scripts/watch-inbox.sh <persona> [poll-seconds]
   ```

   - `persona` — pass the resolved persona to BOTH `loop hold` and the script
     so the lock and the poller cover the same mailbox.
   - `poll-seconds` — optional; defaults to 10 (local Maildir, cheap).

   `loop hold` acquires the lock, then spawns the script; the script's stdout
   is the event stream (`loop hold` keeps its own chatter on stderr). When the
   session ends, `loop hold` releases the lock.

   No Monitor tool available (plain shell environment)? Run the same
   `agent-mail loop hold --persona <persona> -- sh …/watch-inbox.sh <persona>`
   command in a background terminal; each stdout line is a new-mail event.

## Lock and liveness

Arming through `loop hold` makes the watch a first-class drainer, identical on
the surface to a headless `loop run`. While the watch is armed:

- `agent-mail loop status --persona <persona>` reports the persona **running**.
- A competing `agent-mail loop run --persona <persona>` **fails fast** (nonzero,
  naming the persona) instead of double-draining the inbox.
- `agent-mail requeue … --persona <persona>` reads `loop_running: true`, so a
  requeued message re-announces in this session rather than warning it will go
  unanswered.
- `agent-mail ephemeral prune`/`rm` will not delete the mailbox out from under
  the session.

**Arming contention.** If another drainer already holds the persona's lock,
`loop hold` exits nonzero with `Error: another loop is already running for
persona '<persona>'` and the monitor never starts. Surface that to the user —
do not retry or force it. It means a `loop run` or another watch session is
already answering for this persona.

## Auto-arm on session start

A `SessionStart` hook can re-arm the watch automatically so a fresh session
covers the inbox without you asking. The bundled
`scripts/session-start-hook.sh <persona>` probes the persona's loop lock with
`agent-mail loop status --persona <persona> --quiet`: if a drainer already
holds it the hook stays silent; otherwise it injects context telling this
session to arm the monitor now. It fails open by design — if `agent-mail` is
missing it exits silently, and if the status probe errors it injects anyway.
The per-persona loop lock is the only hard guard, so hooks may fail open
(inject when uncertain); contention on `loop hold` resolves the race.

Register it in `.claude/settings.json` (substitute your persona):

```json
"SessionStart": [{"hooks": [{"type": "command", "command": "${CLAUDE_PROJECT_DIR}/.claude/skills/watch-mail/scripts/session-start-hook.sh <persona>"}]}]
```

The hook takes one persona, so a multi-persona setup registers it once per
persona.

## Behavior

- On start, every currently-unread message is announced once — unread means
  unhandled, and silence must not look like an empty inbox. If you just ran
  `check-mail`, there is nothing to announce.
- After that, one line per newly arrived unread message:
  `New mail for <persona> — from <sender>: <subject> (<message-id>)`.
- Messages you read (via `check-mail`) drop out of the unread set and are
  never re-announced.
- If `agent-mail ls` fails, the monitor says so and retries after 60s
  rather than dying silently.

## On each notification — delegate mechanical mail, rule on judgment calls inline

The watched session is a **supervisor**, not a blind dispatcher. Sort each
notification by the kind of mail it is:

- **Mechanical mail — delegate.** Factual questions, routine work requests,
  anything answerable by reading the tree and running commands. Spawn one
  subagent that runs the whole check→act→reply→archive loop, so a long-lived
  watch never evicts its own context by pulling message bodies and file diffs
  into it.
- **Judgment-call mail — handle inline.** Rulings, spec decisions, scope
  questions, anything needing the human owner. You are the context-rich
  decision maker; a fresh subagent is not. Run the `check-mail` workflow here
  (read, recover the thread if it references prior work, decide, reply,
  archive). The subagent brief's autonomy boundary already forbids a delegate
  from deciding these anyway, so delegating one only buys a round-trip that
  ends back at you.

When you delegate mechanical mail:

1. **Dispatch a subagent per notification.** Brief it with the message id,
   sender, and subject from the notification line; it runs the full
   `check-mail` loop to completion and returns a short report.
2. **Supervise cheaply.** Read the report, then spot-check with one cheap
   command (`git log --oneline -3`, `agent-mail count --new-only`) instead of
   re-reading what the subagent read. Treat the report's factual claims —
   files changed, commit hashes, tree/WIP state — as claims to CONFIRM against
   git, not ground truth: a subagent can state repo state confidently and
   wrongly, and one phantom claim can launch a false data-loss hunt. Intervene
   only when a spot-check contradicts the report, or the report shows a wrong
   call or an escalation.
3. **Serialize.** Mail handlers share one git working tree — run them one at a
   time. Batch or sequence simultaneous notifications; never run parallel
   handlers on the same repo.
4. **Protect uncommitted work before dispatch.** Subagents act on the shared
   tree, where an untracked draft is invisible to git. Commit, stash, or at
   minimum note it before dispatching.

**No subagent capability?** Handle everything inline — run the `check-mail`
workflow here (read, recover the thread if it references prior work, act,
archive). Delegation only pays off for mechanical mail whose handling would
otherwise pull real content into the supervisor's context.

## Subagent brief

Brief each dispatched handler with the notification's message id, sender, and
subject, plus these standing rules. Which model handles a dispatch is your
choice.

- **Autonomy boundary.** "Answer factual questions autonomously with
  citations. Do NOT decide genuine judgment calls, scope changes, or anything
  needing the human owner — make the unambiguous edits, and hand the open
  decision back in your report instead of committing to it."
- **Report integrity** — the highest-value rule; it protects the
  delegate-then-spot-check model itself. "Report only what you verified with a
  command you actually ran THIS session. Never infer repo or file state from
  the handoff/startup snapshot — if you did not run `git status` / `git log`,
  do not describe the tree or claim what you 'left' untouched. Every commit
  hash you cite must exist (`git rev-parse`)."
- **Return line.** "Return (do not pad): the message in one line, what you
  verified, what you changed (files + commit hashes), what you replied, and
  anything escalated."

> Insert your project's own commit and edit conventions here (message format,
> branch rules, review handoff). This bundled skill ships none — the brief
> above is repo-agnostic.

## Watching multiple personas

`watch-inbox.sh` watches exactly one mailbox and each `loop hold` lock is per
persona, so covering N personas takes N monitor instances — one armed per
persona.

Several monitors in one session coexist without conflict: different personas
take different locks. The only contention is two drainers wanting the *same*
persona, and there `loop hold` fails fast and cleanly (the arming contention
described under **Lock and liveness**).

The shape to reach for follows the supervisor model above: one supervisor
session holds one monitor per persona and dispatches a persona-specific
subagent per notification — mail for persona A goes to a subagent acting as A.
"In persona" happens in the handler, not the supervisor. A single supervisor
also lets you keep the serialization rule (handlers share one working tree,
never run in parallel) *across every watched mailbox* — something separate
per-persona sessions cannot guarantee. Split into separate sessions only for
deliberate true parallelism or independent lifetimes.

## Stopping

Stop the monitor with TaskStop (or ask the user to close the session — the
monitor dies with it). Re-arming is idempotent in effect: a fresh monitor
re-announces whatever is still unread, which is exactly the unhandled set.
