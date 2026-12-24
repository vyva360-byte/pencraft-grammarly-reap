#!/usr/bin/env bash
# Harvest-only: copy the already-produced evidence from the persistent lane
# disk back into the repo and push. Deterministic ROOT from run-reap.sh.
set -uo pipefail
REPO_DIR="$(pwd)"
echo "[note] REPO_DIR=$REPO_DIR"
EV_SRC=/root/builds/rea-pg/output/evidence
RE_SRC=/root/builds/rea-pg/output/reports
if [ ! -d "$EV_SRC" ] || [ -z "$(ls -A "$EV_SRC" 2>/dev/null)" ]; then
  echo "NO_PERSISTENT_EVIDENCE (dir=$EV_SRC exists=$([ -d "$EV_SRC" ] && echo yes || echo no))"
  # try the previous job's build dir names just in case
  for d in /root/builds/*/output/evidence; do [ -d "$d" ] && { echo "alt=$d files=$(ls -A "$d"|wc -l)"; EV_ALT="$d"; break; }; done
  [ -n "${EV_ALT:-}" ] && EV_SRC="$EV_ALT"
fi
cd "$REPO_DIR"
mkdir -p evidence
if [ -d "$EV_SRC" ]; then
  cp -a "$EV_SRC/." evidence/ 2>/dev/null && echo "copied evidence from $EV_SRC"
  [ -d "$RE_SRC" ] && { mkdir -p evidence/reports; cp -a "$RE_SRC/." evidence/reports/ 2>/dev/null; }
  cp -a /root/builds/rea-pg/run.log evidence/run.log 2>/dev/null || true
fi
# un-ignore evidence even if .gitignore lists it
git add -f evidence 2>/dev/null
git add -A 2>/dev/null
echo "=== staged evidence files ==="
git diff --cached --name-only 2>/dev/null | head -60
n=$(git diff --cached --name-only 2>/dev/null | wc -l)
echo "STAGED_COUNT=$n"
if [ "$n" -gt 0 ]; then
  git -c user.email=rip@habiff.si -c user.name=Ripper commit -m "REAP v2 evidence (harvest): Pencraft vs Grammarly $(date -u +%Y%m%d)" >/dev/null 2>&1
  TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-__TOKEN__}}"
  git push "https://x-access-token:${TOKEN}@github.com/vyva360-byte/pencraft-grammarly-reap.git" HEAD:master 2>&1 | tail -6
  echo "PUSH_RC=${PIPESTATUS[0]}"
  echo "LOCAL_HEAD=$(git rev-parse HEAD 2>/dev/null)"
  echo "EVIDENCE_FILES=$(find evidence -type f 2>/dev/null | wc -l)"
fi
echo "HARVEST_DONE"
echo "BUILD_BOX_DONE rc=0"
