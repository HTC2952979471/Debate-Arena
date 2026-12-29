#!/bin/sh
cd "$(dirname "$0")" || exit 1
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if ! python3 -c 'import sys; assert sys.version_info >= (3,9)' 2>/dev/null; then
  echo "Install Python 3.9+ from https://www.python.org/downloads/macos/ then retry."
  read -r answer
  exit 1
fi
exec python3 arena.py
