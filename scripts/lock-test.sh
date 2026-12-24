#!/usr/bin/env bash
# Locks a real Mac, kills the lock, and checks that Apple's lock takes over.
# Only for GitHub's throwaway Macs: it grants itself the Accessibility permission
# by editing a system database.
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "This only runs on GitHub's Macs."; exit 1; }

F="$HOME/Library/Application Support/letitcook"; fail=0
ok(){ if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1 (wanted '$3', got '$2')"; fail=1; fi; }
pid(){ python3 -c "import json;print(json.load(open('$F/session.json'))['pid'])" 2>/dev/null; }
st(){ letitcook status | grep "^$1" | sed -E 's/^[^:]*: *//; s/since [^,]*, //'; }
echo "macOS $(sw_vers -productVersion) $(uname -m), $(csrutil status)"
ok "no permission is reported" "$(st Permission)" "missing, run \`letitcook setup\`"
ok "won't lock without a PIN" "$(letitcook --yes | cut -c1-10)" "No PIN yet"
sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier_type,indirect_object_identifier,flags,last_modified) VALUES('kTCCServiceAccessibility','io.github.chandansgowda.letitcook',0,2,3,1,0,'UNUSED',0,strftime('%s','now'));"
ok "permission is noticed" "$(st Permission)" "granted"
expect -c 'set timeout 40; spawn letitcook setup; expect "PIN:"; send "2580\r"; expect "Again:"; send "2580\r"; expect "Allowed"; expect "seconds?"; send "n\r"; expect "All set"; expect eof' | tail -8
ok "PIN is saved" "$(st PIN)" "set"
letitcook --yes; sleep 2
ok "PIN lock is on" "$(st Status)" "on PIN lock"; ok "Mac is kept awake" "$(pmset -g assertions | grep -c 'named: "letitcook"' | awk '{print ($1>0)?"yes":"no"}')" yes
ok "a second lock is refused" "$(letitcook --yes | cut -c1-10)" "Already on"
P=$(pid); kill -9 "$P"; sleep 3
ok "after a crash, Apple's lock is on" "$(st "Apple's lock")" on; ok "still running after a crash" "$(st Status)" "on Apple's lock"
ok "another process took over" "$([ "$(pid)" != "$P" ] && echo yes)" yes
letitcook stop; ok "stop ends it" "$(st Status)" off; ok "stop leaves Apple's lock on" "$(st "Apple's lock")" on
ok "nothing left behind" "$([ -e "$F/session.json" ] && echo file || echo clean)" clean
echo "--- log"; cat "$F/letitcook.log"; ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -i letitcook && fail=1; exit $fail
