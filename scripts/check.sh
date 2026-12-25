#!/bin/sh
# The checks a change has to pass that need no Docker and no Git history. CI runs these too, plus the version policy and arm64 image.
# It prints little when things are fine, and only the failing part when they aren't.
# The test runners start one worker for each processor of the whole machine, even in a container that may only use two. That runs out
# of memory and makes slow tests time out, so the number is set here.
set -u
# Colors are only noise in a log.
export NO_COLOR=1
cd "$(dirname "$0")/.." || exit 1
workers=${CHECK_WORKERS:-2}
logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT

for part in backend frontend; do
  if [ ! -d "$part/node_modules" ] || [ "$part/package-lock.json" -nt "$part/node_modules/.package-lock.json" ]; then
    (cd "$part" && npm ci --no-audit --no-fund --fetch-timeout=30000) >"$logs/install" 2>&1 || { tail -n 40 "$logs/install"; echo "FAILED: installing $part"; exit 1; }
  fi
done

failed=0
summary='failing tests:|(Failed Tests|Failed Suites|Unhandled Errors) '
check() {
  name=$1
  folder=$2
  shift 2
  if (cd "$folder" && "$@") >"$logs/$name" 2>&1; then
    echo "ok: $name"
    return
  fi
  failed=1
  echo "FAILED: $name"
  # Node's and Vitest's own headings for what failed. Everything before them is about tests that passed.
  if grep -qE "$summary" "$logs/$name"; then
    sed -nE "/$summary/,\$p" "$logs/$name" | head -n 150
  else
    tail -n 80 "$logs/$name"
  fi
}
check repo-scripts . sh -c "node --test --test-concurrency=$workers scripts/*.test.mjs"
check preview-archive . python3 -B -m unittest discover -s scripts -p test_preview_archive.py
check unraid-template . node scripts/validate-template.mjs
check dockerhub-page . node scripts/validate-dockerhub-readme.mjs
check backend-types backend npm run --silent typecheck
check backend-tests backend sh -c "npx tsx --test --test-concurrency=$workers test/*.test.ts"
check frontend-types frontend npm run --silent typecheck
check frontend-tests frontend env VITEST_MIN_FORKS=1 VITEST_MAX_FORKS="$workers" npm test --silent
check frontend-build frontend npm run --silent build
exit $failed
