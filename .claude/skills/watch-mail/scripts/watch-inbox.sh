#!/bin/sh
# watch-inbox.sh [persona] [poll-seconds]
# Emits one line per unread agent-mail message; intended as a Monitor event
# stream. Announces currently-unread messages once on start, then new
# arrivals as they land. Messages leave the stream when read elsewhere.
#
# A dumb poller: it does NOT take the per-persona loop lock. Arm it under
# `agent-mail loop hold --persona <persona> -- sh watch-inbox.sh <persona>`
# (see SKILL.md) so the session registers as THE drainer for the persona.

persona="${1:-$(agent-mail persona current --json 2>/dev/null | python3 -c 'import json,sys; print((json.load(sys.stdin).get("persona") or ""))')}"
interval="${2:-10}"

if [ -z "$persona" ]; then
  echo "watch-inbox: no persona given and none resolvable via 'agent-mail persona current'"
  exit 1
fi

seen=$(mktemp) || exit 1
trap 'rm -f "$seen"' EXIT
trap 'rm -f "$seen"; exit 143' TERM
trap 'rm -f "$seen"; exit 130' INT
: > "$seen"

while true; do
  if ! cur=$(agent-mail ls --persona "$persona" --new-only --json 2>/dev/null); then
    echo "watch-inbox: 'agent-mail ls' failed for $persona — retrying in 60s"
    sleep 60
    continue
  fi

  printf '%s' "$cur" | python3 -c 'import json,sys
for msg in json.load(sys.stdin):
    print("\t".join([msg.get("message_id", ""), msg.get("from", ""), msg.get("subject", "")]))
' |
  while IFS="$(printf '\t')" read -r id from subj; do
    [ -n "$id" ] || continue
    grep -qxF "$id" "$seen" || echo "New mail for $persona — from $from: $subj ($id)"
  done

  printf '%s' "$cur" | python3 -c 'import json,sys
for msg in json.load(sys.stdin):
    mid = msg.get("message_id")
    if mid:
        print(mid)
' > "$seen"

  sleep "$interval"
done
