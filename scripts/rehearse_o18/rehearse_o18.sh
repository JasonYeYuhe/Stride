#!/usr/bin/env bash
# O18 rehearsal (RELEASE-1.5.1.md O18, Q6): scripts/rehearse_o18/rehearse_o18.sh
# server/ (working tree) + an online .backup of production's stride.db into
# /root/rehearsal-o18-<stamp> on the host; demo-add-group.js dry run, real run, second run on
# THAT COPY; a row diff (names of tables/ids/columns only); the copy booted on 127.0.0.1:3199
# for a demo pull; then the directory is deleted. Live process and live DB untouched.
# Rerun it right before the production run if the demo account changed since (a re-seed).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; WT="$(cd "$HERE/../.." && pwd)"
HOST=azureuser@172.207.80.109
SSH_OPTS=(-o IdentityAgent=none -o ConnectTimeout=20 -i "$HOME/.ssh/id_ed25519")
R="/root/rehearsal-o18-$(date +%Y%m%d-%H%M%S)"
echo "==> copying server/ and the helpers to $HOST:$R"
rsync -az --exclude node_modules --exclude '*.db' --exclude '*.db-shm' --exclude '*.db-wal' \
  --exclude .env --exclude test --exclude SYNC_PAUSED --exclude .DS_Store \
  -e "ssh ${SSH_OPTS[*]}" --rsync-path="sudo mkdir -p $R && sudo rsync" "$WT/server/" "$HOST:$R/"
rsync -az -e "ssh ${SSH_OPTS[*]}" --rsync-path="sudo rsync" "$HERE/o18-diff.js" "$HERE/o18-pull.js" "$HOST:$R/"
set +e
ssh "${SSH_OPTS[@]}" "$HOST" "sudo bash -s" <<REMOTE
set -uo pipefail
cd "$R"
ln -s /root/stride-server/node_modules node_modules
diff -q /root/stride-server/routes/sync.js routes/sync.js && diff -q /root/stride-server/db.js db.js && echo "server code: sync.js and db.js identical to production"
sqlite3 /root/stride-server/stride.db ".backup '$R/stride.db'"
echo "==> copy: integrity \$(sqlite3 stride.db 'PRAGMA integrity_check')"
/usr/bin/node o18-diff.js snap "$R/before.json"
BEFORE=\$(date -u +%Y-%m-%dT%H:%M:%SZ); sleep 2
echo "==> 1. --dry-run";  /usr/bin/node ops/demo-add-group.js --dry-run; echo "   exit \$?"
/usr/bin/node o18-diff.js diff "$R/before.json"
echo "==> 2. run";        /usr/bin/node ops/demo-add-group.js; echo "   exit \$?"
/usr/bin/node o18-diff.js diff "$R/before.json"
/usr/bin/node o18-diff.js snap "$R/after1.json"
echo "==> 3. run again";  /usr/bin/node ops/demo-add-group.js; echo "   exit \$?"
/usr/bin/node o18-diff.js diff "$R/after1.json"
echo "==> copy: integrity \$(sqlite3 stride.db 'PRAGMA integrity_check')"
echo "==> 4. the copy on 127.0.0.1:3199, a demo pull"
env -i PATH=/usr/bin:/bin HOME=/root NODE_ENV=production PORT=3199 DD_TRACE_ENABLED=false \
  /usr/bin/node index.js > "$R/server.log" 2>&1 &
PID=\$!
for i in \$(seq 1 120); do curl -sf http://127.0.0.1:3199/health >/dev/null && break; sleep 1; done
/usr/bin/node o18-pull.js "\$BEFORE"; RC=\$?
kill -TERM \$PID; wait \$PID 2>/dev/null
echo "---- server log (tail) ----"; tail -15 "$R/server.log"
cd / && rm -rf "$R" && echo "removed $R"
exit \$RC
REMOTE
RC=$?
[[ $RC -eq 0 ]] && echo "✓ O18 rehearsal passed" || echo "✗ O18 rehearsal FAILED (exit $RC)"
exit $RC
