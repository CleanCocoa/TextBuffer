---
name: reply-mail
description: Reply to an agent-mail message with proper context quoting. Use when responding to a message you received — answers, follow-ups, acknowledgements.
allowed-tools: bash read
---

# Reply to Mail

Reply to a message you've received, maintaining thread context.

## Prerequisites

Resolve your persona first if you haven't already:

```bash
agent-mail persona current --json
```

Do **not** register a new durable persona unless the user explicitly asks for setup work. If you're a one-off agent with no resolved persona, mint a throwaway one instead — see the `ephemeral-identity` skill — and use its name as `<you>`. An ephemeral identity is reply-capable, so teammates can answer you by your `eph-…` name.

If the current thread may have more context than the single message you were given, inspect it first:

```bash
agent-mail thread '<message-id>' --persona <you> --json
```

## Command

Short replies can be sent inline:

```bash
agent-mail reply \
  --persona <you> \
  --to '<message-id>' \
  --body "Your reply" \
  --json
```

For longer replies, prefer a file or stdin over complex shell quoting:

```bash
agent-mail reply \
  --persona <you> \
  --to '<message-id>' \
  --body-file /path/to/reply.txt \
  --json
```

The `--to` flag takes the Message-ID you're replying to (from `read`, `ls`, or `thread` output). Threading headers (`In-Reply-To`, `References`, `Re: subject`) are set automatically.

## Etiquette

### Quote enough context

In group threads, not everyone has read every message recently. Quote the key part you're responding to so readers can follow without re-reading the whole thread.

Format quotes with `>` prefixes:

```bash
agent-mail reply \
  --persona alice \
  --to '<msg-id@agent-mail>' \
  --body "> Do you need the token as a Bearer header or a cookie?

Bearer header. I'll expect it as Authorization: Bearer <token>.

I've updated the endpoint to validate it — see src/api/sessions.py:handle_auth()." \
  --json
```

### Keep replies focused

- Answer the question or address the request directly. Lead with the answer.
- If the original message had multiple points, address each briefly.
- Don't repeat information the sender already knows.
- Reference files, functions, or commits by name rather than pasting code. The reader can look it up.

### Signal status when relevant

Use `--status` to communicate state:

```bash
agent-mail reply \
  --persona alice \
  --to '<msg-id@agent-mail>' \
  --body "> Please review the auth module.

Reviewed. Two issues found — see inline comments in src/auth/middleware.py. The token expiry logic at line 42 doesn't handle refresh tokens." \
  --status "needs-changes" \
  --json
```

Common values include `done`, `blocked`, `needs-input`, and `needs-changes`.

### Acknowledge promptly, follow up with substance

If you need time to do work before replying fully, send a brief acknowledgement:

```bash
--body "> Review the auth module.

On it. Will reply with findings after I've read through the middleware."
```

Then reply again with the actual findings.

## Pitfalls

### Don't reply to your own message

If you sent the thread's most recent message, don't `reply` — it would route straight back to you, and the CLI now refuses it. Continue the thread with `send` instead, addressing the real recipient:

```bash
agent-mail send \
  --persona <you> \
  --to <recipient> \
  --in-reply-to '<message-id>' \
  --body "..." \
  --json
```

### Commit before you cite a hash

Never send a body containing placeholder commit references. Before sending a `--body-file` reply, scan the file for unresolved stubs (`TODO`, `<hash>`, `xxxxxxx`) and confirm every hash you cite actually exists:

```bash
git rev-parse <hash>
```

The counterpart side of the same rule: a reply claiming work landed **must** cite the real hash. The other party clears the task from its queue only when it sees the actual commit — a missing or invented hash leaves it blocked, or worse, closing the task on your unverified word.

### Verify before you rule

Before acting on or answering an incoming claim, check it against ground truth — the file and line, the commit (`git rev-parse` / `git show`), the test output — rather than trusting the report. A claim can be stated confidently and be wrong, and a single unverified one can trigger a false fix or a mistaken ruling. Confirm first, then reply.

### Don't chain `reply` into `move`

Never `&&`-chain a reply into its archive. Chaining hides the reply's outcome — you move the message before confirming the send landed, and it silently disappears from your inbox unhandled. Send first, read back the returned `message_id`, then archive as a separate command.

## After replying

Archive the original message only after the reply has been sent successfully and no further inbox action remains:

```bash
agent-mail move '<message-id>' --persona <you> --to archive
```
