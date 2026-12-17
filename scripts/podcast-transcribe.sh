#!/usr/bin/env bash
# One command: URL -> /Users/<you>/podcasts/<title>/ with a transcript.
# See docs/podcast-transcribe-plan.md. Logic lives in podcast_transcribe.py.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
python="${PODCAST_PYTHON:-python3}"

if "$python" -c 'import numpy' >/dev/null 2>&1; then
  exec "$python" "$here/podcast_transcribe.py" "$@"
fi

# A clean interpreter has no NumPy. Provision it through uv when available.
# --no-project keeps the caller's project and lockfile out of this command.
if command -v uv >/dev/null 2>&1; then
  exec uv run --quiet --no-project --with numpy -- python "$here/podcast_transcribe.py" "$@"
fi

echo "error: $python has no NumPy and uv is not installed." >&2
echo "Install NumPy (e.g. \"$python\" -m pip install numpy) or set PODCAST_PYTHON." >&2
exit 1
