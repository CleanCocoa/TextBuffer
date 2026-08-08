#!/bin/sh
# SessionStart hook: ask a fresh session to arm the watch-mail monitor
# unless a drainer already holds the persona's loop lock. Fail-open by
# design: the per-persona lock is the only hard guard, so on any doubt
# we inject and let `loop hold` contention sort it out.
persona="${1:?usage: session-start-hook.sh <persona>}"
PATH="$HOME/.local/bin:$PATH"
command -v agent-mail >/dev/null 2>&1 || exit 0

if agent-mail loop status --persona "$persona" --quiet 2>/dev/null; then
    exit 0
fi

cat <<EOF
{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"agent-mail: no drainer is running for persona '$persona'. Arm the mail watch now via the watch-mail skill: start a persistent Monitor with command \`agent-mail loop hold --persona $persona -- sh .claude/skills/watch-mail/scripts/watch-inbox.sh $persona\`. If arming fails because another loop already holds the persona lock, skip silently — another session is covering the inbox."}}
EOF
