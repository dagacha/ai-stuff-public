#!/bin/bash
# Resolve and validate the Windows deployment directory, the Windows home seen
# from WSL (e.g. /mnt/c/Users/<username>). Sourced by the WSL-side scripts that
# deploy files into the Windows home (sync-to-runtime.sh, promote.sh, ...).
#
# This file is a library, not a script: it exports WIN_DEPLOY (absolute,
# normalized) or exits the caller with a message on stderr and a non-zero code.
#
#   source configs/msi/win-deploy.sh
#   ... $WIN_DEPLOY/...
#
# Required: WIN_DEPLOY must be set in the caller's environment. It must be an
# absolute WSL path and an existing directory. A relative path is rejected: it
# would resolve against the caller's cwd and silently point at the wrong place.

_resolve_win_deploy() {
  local value="${WIN_DEPLOY:-}"
  if [ -z "$value" ]; then
    echo "ERROR: set WIN_DEPLOY to the Windows home path (absolute, as seen from WSL, e.g. /mnt/c/Users/<username>)" >&2
    exit 2
  fi
  case "$value" in
    /*) ;;
    *)
      echo "ERROR: WIN_DEPLOY must be an absolute WSL path (e.g. /mnt/c/Users/<username>), got: $value" >&2
      exit 2
      ;;
  esac
  local resolved
  resolved="$(cd -- "$value" 2>/dev/null && pwd)" || {
    echo "ERROR: WIN_DEPLOY is not an existing directory: $value" >&2
    exit 2
  }
  WIN_DEPLOY="$resolved"
  export WIN_DEPLOY
}
_resolve_win_deploy
