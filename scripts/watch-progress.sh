#!/usr/bin/env bash
# watch-progress.sh — read-only live view of what Ralph is doing. Ctrl-C to quit.
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INTERVAL="${1:-5}"
PROJECT="$(basename "$(pwd)")"
while true; do
  clear
  echo "================ ${PROJECT} — autonomous progress ================"
  date '+%Y-%m-%d %H:%M:%S'
  echo ""
  done=$(grep -cE '^\- \[x\]' tasks.md 2>/dev/null || echo 0)
  todo=$(grep -cE '^\- \[ \]' tasks.md 2>/dev/null || echo 0)
  echo "Tasks:  done=$done   remaining=$todo"
  echo "Next:   $(grep -m1 -E '^\- \[ \]' tasks.md 2>/dev/null | sed 's/^- \[ \] //' || echo '(none)')"
  last=$(awk 'NF{l=$0} END{print l}' verification.md 2>/dev/null)
  echo "Verify: last line = '${last:-?}'  $( [ "$last" = "DONE" ] && echo '  <-- COMPLETE' )"
  echo ""
  if [ -f docs/escalations.md ] && grep -qE '^## ' docs/escalations.md; then
    echo ">>> ESCALATION raised — needs your attention (docs/escalations.md):"
    tail -n 8 docs/escalations.md | sed 's/^/    /'
    echo ""
  fi
  echo "---- recent commits -------------------------------------------"
  git log --oneline -8 2>/dev/null || echo "(no commits yet)"
  echo ""
  echo "---- latest log tail ------------------------------------------"
  newest=$(ls -t logs/*.log 2>/dev/null | head -1)
  if [ -n "$newest" ]; then echo "($newest)"; tail -n 12 "$newest"; else echo "(no log yet)"; fi
  echo ""
  echo "[refresh ${INTERVAL}s — Ctrl-C to exit]"
  sleep "$INTERVAL"
done
