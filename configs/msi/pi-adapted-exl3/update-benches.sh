#!/bin/bash
# Side-by-side installs of the current benchmark releases. The pinned ones stay untouched so old numbers
# remain reproducible:  ~/VulcanBench (bc85af6 + local patch, .venv)   ~/teb-venv (teb 2.5.1.dev14)
# New:                  ~/VulcanBench-main (origin/main worktree, .venv)   ~/teb3-venv (tool-eval-bench 3.0.0, pinned)
#   systemd-run --user --unit bench-update --collect bash <checkout>/configs/msi/pi-adapted-exl3/update-benches.sh
set -uo pipefail
exec >"$HOME/runs/bench-update.log" 2>&1
echo "=== $(date -Is) start"
cd ~/VulcanBench-main || exit 1
# A failed step stops the job: an old binary in the venv must not look like a new install.
[ -x .venv/bin/python ] || python3 -m venv .venv || { echo "venv FAILED"; exit 1; }
.venv/bin/pip install -q -U pip || { echo "pip upgrade FAILED"; exit 1; }
.venv/bin/pip install -q -e . || { echo "vulcanbench install FAILED"; exit 1; }
.venv/bin/vulcanbench --version 2>&1 | tail -1
.venv/bin/vulcanbench --help 2>&1 | head -40
[ -x ~/teb3-venv/bin/python ] || python3 -m venv ~/teb3-venv || { echo "venv FAILED"; exit 1; }
~/teb3-venv/bin/pip install -q -U pip || { echo "pip upgrade FAILED"; exit 1; }
~/teb3-venv/bin/pip install -q tool-eval-bench==3.0.0 || { echo "teb install FAILED"; exit 1; }
~/teb3-venv/bin/tool-eval-bench --version 2>&1 | tail -1
~/teb3-venv/bin/pip show tool-eval-bench | grep -i "^version\|^home-page\|^project-url"
echo "=== $(date -Is) done"
