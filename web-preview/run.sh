#!/bin/zsh
# Starts the local web-editor test page and opens it in the browser.
W="$HOME/Library/Mobile Documents/com~apple~CloudDocs/One-Auth.net - Webseite/One-Auth.net---Website"
cd "$(dirname "$0")"
lsof -ti tcp:8795 >/dev/null 2>&1 && { echo "Already running on 8795"; open http://127.0.0.1:8795; exit 0; }
( sleep 1.5; open http://127.0.0.1:8795 ) &
exec "$W/.venv/bin/python" server.py
