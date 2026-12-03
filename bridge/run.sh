#!/bin/zsh
set -euo pipefail
HERE="${0:A:h}"
VENV="$HERE/.venv"
if [[ ! -x "$VENV/bin/python" ]]; then
  /usr/bin/python3 -m venv "$VENV"
  "$VENV/bin/pip" install --upgrade pip
  "$VENV/bin/pip" install -r "$HERE/requirements.txt"
fi
exec "$VENV/bin/python" "$HERE/server.py" "$@"
