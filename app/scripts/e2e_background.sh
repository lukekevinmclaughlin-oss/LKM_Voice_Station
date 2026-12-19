#!/bin/sh
# Build the app and its test fixture with make app before running.
# This test uses private capture, an isolated service and the scripted model.
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PYTHONPATH="$ROOT/src" exec "${PYTHON:-$ROOT/.venv/bin/python}" "$ROOT/app/scripts/e2e_fixture.py" background
