#!/usr/bin/env bash
# Human-like E2E keyboard & UI test suite for Quibbit (Bar Popup + Fullscreen Workspace).
# Uses deterministic IPC state checks so wtype never leaks keystrokes outside Quibbit.
set -u
Q="${Q:-quibbit-bridge}"
ID="io.github.cl-ali.quibbit"
PASS=0; FAIL=0; FAILED=()

say() { printf '%s\n' "$*"; }
ok()  { PASS=$((PASS+1)); say "PASS  $1"; }
bad() { FAIL=$((FAIL+1)); FAILED+=("$1"); say "FAIL  $1 ($2)"; }

state_field() {
  omarchy-shell "$ID" debugState 2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin).get('$1',''))" 2>/dev/null || echo ""
}

reset_all() {
  omarchy-shell -q "$ID" close || true
  omarchy-shell -q "$ID" closeWorkspace || true
  sleep 0.25
}

wait_opened() {
  for _ in $(seq 1 20); do
    [ "$(state_field "$1")" = "True" ] && return 0
    sleep 0.15
  done
  return 1
}

TS=$(date +%H%M%S)
CREATED_TASKS=()
CREATED_NOTES=()
CREATED_HABITS=()
CREATED_GOALS=()

cleanup() {
  reset_all
  for id in "${CREATED_TASKS[@]:-}"; do [ -n "$id" ] && $Q tasks rm "$id" >/dev/null 2>&1 || true; done
  for id in "${CREATED_NOTES[@]:-}"; do [ -n "$id" ] && $Q notes rm "$id" >/dev/null 2>&1 || true; done
  for id in "${CREATED_HABITS[@]:-}"; do [ -n "$id" ] && $Q habits rm "$id" >/dev/null 2>&1 || true; done
  for id in "${CREATED_GOALS[@]:-}"; do [ -n "$id" ] && $Q goals rm "$id" >/dev/null 2>&1 || true; done
  rm -f /tmp/kt-img.png
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# 1. Exact user-reported bug in Bar Popup: search -> 3 matches -> Down -> Space toggles 2nd!
# ---------------------------------------------------------------------------
T1=$($Q tasks add "KTBar $TS A" --priority 1 --json | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])")
T2=$($Q tasks add "KTBar $TS B" --priority 2 --json | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])")
T3=$($Q tasks add "KTBar $TS C" --priority 3 --json | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])")
CREATED_TASKS+=("$T1" "$T2" "$T3")

reset_all
omarchy-shell "$ID" toggle tasks >/dev/null
if wait_opened opened; then
  sleep 0.4
  wtype "/"; sleep 0.2
  wtype "KTBar $TS"; sleep 0.5
  wtype -k Down; sleep 0.3
  idx=$(state_field rowIndex)
  cnt=$(state_field visibleRowsCount)
  wtype -k space; sleep 0.7
  done_ids=$($Q tasks list --filter done --json | python3 -c "import sys,json; print([x['id'] for x in json.load(sys.stdin)])")
  if [ "$cnt" = "3" ] && [ "$idx" = "1" ] && echo "$done_ids" | grep -q "$T2" && ! echo "$done_ids" | grep -q "$T1"; then
    ok "bar popup: search -> Down -> Space toggles 2nd matching task (cnt=$cnt idx=$idx)"
  else
    bad "bar popup search+2nd toggle" "cnt=$cnt idx=$idx done=$done_ids"
  fi
else
  bad "bar popup open" "panel did not open"
fi

# ---------------------------------------------------------------------------
# 2. Exact user-reported bug in Fullscreen Workspace: search -> 3 matches -> Down -> Space toggles 2nd!
# ---------------------------------------------------------------------------
W1=$($Q tasks add "KTWS $TS A" --priority 1 --json | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])")
W2=$($Q tasks add "KTWS $TS B" --priority 2 --json | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])")
W3=$($Q tasks add "KTWS $TS C" --priority 3 --json | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])")
CREATED_TASKS+=("$W1" "$W2" "$W3")

reset_all
omarchy-shell "$ID" workspace tasks >/dev/null
if wait_opened workspaceOpen; then
  sleep 0.5
  wtype "/"; sleep 0.2
  wtype "KTWS $TS"; sleep 0.5
  wtype -k Down; sleep 0.3
  widx=$(state_field wsTaskIndex)
  wcnt=$(state_field tasksCount)
  wtype -k space; sleep 0.8
  done_ids=$($Q tasks list --filter done --json | python3 -c "import sys,json; print([x['id'] for x in json.load(sys.stdin)])")
  if [ "$wcnt" = "3" ] && [ "$widx" = "1" ] && echo "$done_ids" | grep -q "$W2" && ! echo "$done_ids" | grep -q "$W1"; then
    ok "fullscreen workspace: search -> Down -> Space toggles 2nd matching task (cnt=$wcnt idx=$widx)"
  else
    bad "fullscreen workspace search+2nd toggle" "cnt=$wcnt idx=$widx done=$done_ids"
  fi
else
  bad "fullscreen workspace tasks open" "workspace did not open"
fi

# ---------------------------------------------------------------------------
# 3. Omawrite-style Fullscreen New Note Page + Ctrl+S save + Ctrl+V image paste
# ---------------------------------------------------------------------------
reset_all
omarchy-shell "$ID" workspace newnote >/dev/null
if wait_opened workspaceOpen; then
  sleep 0.4
  np=$(state_field notePageOpen)
  NT="KTPage $TS"
  wtype "$NT"; sleep 0.2
  wtype -k Tab; sleep 0.2
  wtype "Omawrite style body $TS"; sleep 0.2
  if command -v wl-copy >/dev/null && command -v magick >/dev/null; then
    magick -size 64x64 xc:'#4F46E5' /tmp/kt-img.png 2>/dev/null
    wl-copy --type image/png < /tmp/kt-img.png 2>/dev/null; sleep 0.2
    wtype -M ctrl -k v -m ctrl; sleep 1.0
  fi
  wtype -M ctrl -k s -m ctrl; sleep 0.8
  nid=$($Q notes list --json | python3 -c "import sys,json; print(next((n['id'] for n in json.load(sys.stdin) if n['title']=='$NT'),''))")
  CREATED_NOTES+=("$nid")
  has_media=$($Q notes list --json | python3 -c "import sys,json; print(any('file://' in n.get('content','') and n['title']=='$NT' for n in json.load(sys.stdin)))")
  if [ "$np" = "True" ] && [ -n "$nid" ] && [ "$has_media" = "True" ]; then
    ok "fullscreen new note page + image paste + Ctrl+S save"
  else
    bad "fullscreen new note page" "np=$np nid=$nid has_media=$has_media"
  fi
else
  bad "fullscreen newnote open" "workspace did not open"
fi

# ---------------------------------------------------------------------------
# 4. Fullscreen Habits: Space toggles today's habit & updates heatmap
# ---------------------------------------------------------------------------
HID=$($Q habits add "KTHabit $TS" --score 3 --json | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])")
CREATED_HABITS+=("$HID")

reset_all
omarchy-shell "$ID" workspace habits >/dev/null
if wait_opened workspaceOpen; then
  sleep 0.5
  wtype "/"; sleep 0.2
  wtype "KTHabit $TS"; sleep 0.3
  wtype -k Return; sleep 0.2
  wtype -k space; sleep 0.8
  checked=$($Q habits list --json | python3 -c "import sys,json; print(next((h['checkedToday'] for h in json.load(sys.stdin) if str(h['id'])=='$HID'), False))")
  if [ "$checked" = "True" ]; then
    ok "fullscreen habits: search + Space check-in"
  else
    bad "fullscreen habits check-in" "checked=$checked"
  fi
else
  bad "fullscreen habits open" "workspace did not open"
fi

# ---------------------------------------------------------------------------
# 5. Fullscreen Goals: + / Right adjusts goal progress via keyboard
# ---------------------------------------------------------------------------
GID=$($Q goals add "KTGoal $TS" --progress 0.20 --json | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])")
CREATED_GOALS+=("$GID")

reset_all
omarchy-shell "$ID" workspace goals >/dev/null
if wait_opened workspaceOpen; then
  sleep 0.5
  wtype "/"; sleep 0.2
  wtype "KTGoal $TS"; sleep 0.3
  wtype -k Return; sleep 0.2
  wtype -k Right; sleep 0.8
  prog=$($Q goals list --json | python3 -c "import sys,json; print(next((g['progress'] for g in json.load(sys.stdin) if g['id']=='$GID'), 0))")
  if python3 -c "import sys; sys.exit(0 if float('$prog') >= 0.24 else 1)"; then
    ok "fullscreen goals: keyboard Right adjusts progress ($prog)"
  else
    bad "fullscreen goals progress" "prog=$prog"
  fi
else
  bad "fullscreen goals open" "workspace did not open"
fi

say ""
say "=================================="
say "PASS: $PASS   FAIL: $FAIL"
if [ "$FAIL" -gt 0 ]; then printf 'FAILED: %s\n' "${FAILED[*]}"; fi
[ "$FAIL" -eq 0 ]
