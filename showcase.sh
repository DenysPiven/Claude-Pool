#!/bin/zsh
# Claude-Pool showcase for screen recordings (~90 s). Only demo crabs are shown while it runs.
H="$(cd "$(dirname "$0")/../MacOS" && pwd)/Claude-Pool"
ev()     { echo "{\"session_id\":\"$1\",\"hook_event_name\":\"$2\",\"cwd\":\"/demo/$1\"$3}" | "$H" hook; }
prompt() { ev "$1" UserPromptSubmit ",\"prompt\":\"$2\""; }
cmd()    { echo "$1 $2" > ~/.claudepool/demo-command; sleep 1.2; }
step()   { echo "▸ $1"; }
clean()  {
  rm -f ~/.claudepool/sessions/demo-* ~/.claudepool/demo-command
  python3 - <<'PY'
import json, os
for f in ['kept.json', 'acks.json', 'removed.json']:
    p = os.path.expanduser('~/.claudepool/' + f)
    if os.path.exists(p):
        d = json.load(open(p))
        json.dump({k: v for k, v in d.items() if 'demo-' not in k}, open(p, 'w'))
PY
}

pkill -x Claude-Pool; sleep 0.6
clean
touch ~/.claudepool/showcase

prompt demo-1-work   "Refactor the payment service"
prompt demo-2-agents "Audit every API endpoint"
for i in 1 2 3 4 5; do ev demo-2-agents SubagentStart ",\"agent_id\":\"sa$i\""; done
prompt demo-3-q      "Migrate the database"
ev demo-3-q PreToolUse ',"tool_name":"AskUserQuestion"'
prompt demo-4-done   "Write the release notes";   ev demo-4-done Stop
prompt demo-5-bg     "Render the launch video";   ev demo-5-bg SubagentStart ',"agent_id":"bg1"'; ev demo-5-bg Stop
prompt demo-6-sleep  "Fix the login bug";         ev demo-6-sleep Stop
python3 -c "
import json,os,time
p=os.path.expanduser('~/.claudepool/acks.json'); a=json.load(open(p)) if os.path.exists(p) else {}
a['demo-6-sleep']=time.time()+2; json.dump(a,open(p,'w'))"

open "$(dirname "$H")/../.."
step "6 chats pop in: working · 5 subagents · question · done · background · sleeping"; sleep 8

step "two new chats walk in to the next floor"
prompt demo-7-new "Design the landing page"; sleep 2.5
prompt demo-8-new "Translate the docs";      sleep 7

step "throw: short flight, parachute back to its floor"; cmd throw demo-1-work; sleep 9
step "drop without parachute: bounce, dizzy, walk home";  cmd drop demo-4-done;  sleep 8

step "question answered -> back to work"; ev demo-3-q PostToolUse ',"tool_name":"AskUserQuestion"'; sleep 4
step "subagents finish one by one"
for i in 1 2 3 4 5; do ev demo-2-agents SubagentStop ",\"agent_id\":\"sa$i\""; sleep 1.3; done; sleep 1.5
step "chats finish: done!"
ev demo-2-agents Stop; sleep 2
ev demo-5-bg SubagentStop ',"agent_id":"bg1"'; sleep 2
ev demo-1-work Stop; sleep 4
step "a new chat asks something"; ev demo-7-new PreToolUse ',"tool_name":"AskUserQuestion"'; sleep 5
step "opened chats fall asleep"; cmd seen demo-4-done; cmd seen demo-2-agents; cmd seen demo-1-work; sleep 5
step "everyone leaves"; cmd remove-demo all; sleep 7

clean
rm -f ~/.claudepool/showcase
step "done"
