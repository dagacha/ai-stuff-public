#!/bin/bash
# Put a tested candidate checkpoint (from pipeline.sh) at the production path and promote it,
# with a way back. All checks run before production stops. The old checkpoint goes to a dated
# path and stays there. If the move or promote.sh fails, the script puts the old checkpoint back
# and starts the service again (if it was active before).
#   bash install-candidate.sh [CANDIDATE_DIR]
# Like promote.sh, it runs from the checkout and uses the promote.sh of the checkout ($ROOT).
# Tests: bash ../test-lib-prod.sh (stubs).
set -euo pipefail
ROOT=${PROMOTE_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)}
ARM=$ROOT/configs/msi/qwen38-exl3-canary/pi-55-mtp-262k-vision.env
PROMOTE=${INSTALL_PROMOTE:-$ROOT/configs/msi/pi-adapted-exl3/promote.sh}
UNIT=qwen38-exl3.service
LIVE=$(. "$ARM"; echo "$MODEL_DIR")
CAND=${1:-$LIVE-candidate}
OLD=$LIVE.old-$(date +%Y%m%d-%H%M%S)

# ---- checks before production stops ----
case "$LIVE" in /*) ;; *) echo "MODEL_DIR of the arm is not an absolute path: $LIVE"; exit 1 ;; esac
[ -f "$CAND/config.json" ] || { echo "no candidate checkpoint at $CAND"; exit 1; }
[ -f "$LIVE/config.json" ] || { echo "no production checkpoint at $LIVE"; exit 1; }
[ "$(readlink -f "$CAND")" != "$(readlink -f "$LIVE")" ] || { echo "the candidate is the production checkpoint"; exit 1; }
[ ! -e "$OLD" ] || { echo "$OLD exists"; exit 1; }
[ "$(stat -c %d "$CAND")" = "$(stat -c %d "$LIVE")" ] || { echo "candidate and production path are on different filesystems (a move would be a copy)"; exit 1; }
[ -f "$PROMOTE" ] || { echo "missing $PROMOTE"; exit 1; }
was_active=$(systemctl --user is-active "$UNIT" || true)

back() {  # old checkpoint to the production path, new one to the candidate path, service as before
  systemctl --user stop "$UNIT" || true
  if [ -e "$LIVE" ]; then mv "$LIVE" "$CAND"; fi
  mv "$OLD" "$LIVE"
  echo "old checkpoint is at $LIVE again; the candidate is at $CAND"
  if [ "$was_active" = active ]; then systemctl --user start "$UNIT"; fi
}

systemctl --user stop "$UNIT"
mv "$LIVE" "$OLD"
if ! mv "$CAND" "$LIVE"; then echo "the move of the candidate FAILED"; back; exit 1; fi
if bash "$PROMOTE"; then
  echo "candidate installed and promoted; the old checkpoint is kept at $OLD"
else
  echo "promote.sh FAILED; putting the old checkpoint back"
  back; exit 1
fi
