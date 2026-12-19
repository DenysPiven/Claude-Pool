#!/bin/zsh
# Live demo: fake chats walk through every state, one crab is thrown, one is dropped.
# Usage: ./demo.sh [screenshot-dir]
H=~/Applications/Claude-Pool.app/Contents/MacOS/Claude-Pool
SHOTS=$1
ev() { echo "{\"session_id\":\"$1\",\"hook_event_name\":\"$2\",\"cwd\":\"/demo/$1\"$3}" | $H hook; }
prompt() { ev $1 UserPromptSubmit ",\"prompt\":\"$2\""; }
cmd() { echo "$1 $2" > ~/.claudepool/demo-command; }
shot() { [[ -n $SHOTS ]] && screencapture -x -R 0,560,1512,422 "$SHOTS/$1.png"; }
say() { echo "[$(date +%S)s] $1"; }

pkill -x Claude-Pool; sleep 0.5
prompt demo-work   "Demo · working at the laptop"
prompt demo-agents "Demo · working with 4 subagents"
for i in 1 2 3 4; do ev demo-agents SubagentStart ",\"agent_id\":\"sa$i\""; done
prompt demo-q      "Demo · asks you a question"
ev demo-q PreToolUse ',"tool_name":"AskUserQuestion"'
prompt demo-done   "Demo · finished"
ev demo-done Stop
prompt demo-bg     "Demo · background agent still running"
ev demo-bg SubagentStart ',"agent_id":"bg1"'
ev demo-bg Stop
prompt demo-sleep  "Demo · seen, now sleeping"
ev demo-sleep Stop
python3 - <<'EOF'
import json, os, time
p = os.path.expanduser('~/.claudepool/acks.json')
a = json.load(open(p)) if os.path.exists(p) else {}
a['demo-sleep'] = time.time() + 2
json.dump(a, open(p, 'w'))
EOF
open ~/Applications/Claude-Pool.app
say "crabs pop in: laptop, subagents, question, done, background, sleeping"; sleep 5; shot 1-states

prompt demo-new "Demo · new chat walks in"
say "a new chat walks in from the right"; sleep 6; shot 2-walk-in

cmd throw demo-work
say "throw: flight, then parachute back home"; sleep 1.2; shot 3-flight; sleep 2.5; shot 4-parachute; sleep 6

cmd drop demo-done
say "drop without parachute: bounce, dizzy, walk home"; sleep 1.4; shot 5-dizzy; sleep 6

ev demo-q PostToolUse ',"tool_name":"AskUserQuestion"'
ev demo-work Stop
say "question answered -> working; laptop crab finished -> done"; sleep 5; shot 6-transitions

for i in 1 2 3 4; do ev demo-agents SubagentStop ",\"agent_id\":\"sa$i\""; sleep 1.2; done
say "subagents finish one by one"; sleep 2
ev demo-bg SubagentStop ',"agent_id":"bg1"'
say "background agent finished -> done"; sleep 6; shot 7-end

say "cleaning up demo crabs"
pkill -x Claude-Pool; sleep 0.5
rm -f ~/.claudepool/sessions/demo-*
python3 - <<'EOF'
import json, os
for f in ['kept.json', 'acks.json']:
    p = os.path.expanduser('~/.claudepool/' + f)
    if os.path.exists(p):
        d = json.load(open(p)); d = {k: v for k, v in d.items() if not k.startswith('demo-')}
        json.dump(d, open(p, 'w'))
EOF
open ~/Applications/Claude-Pool.app
say "done"
