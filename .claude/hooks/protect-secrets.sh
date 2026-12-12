#!/bin/sh
# PreToolUse (Edit/Write/MultiEdit/NotebookEdit): Geheimnis-Dateien nie von Claude ändern lassen.
# API-Schlüssel und App-Token trägt nur Henning selbst ein (siehe CLAUDE.md).
path=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty')

case "$path" in
  *.env.example) exit 0 ;;
  */Config/Secrets.xcconfig|*/.env|*/.env.*)
    echo "Gesperrt: $path enthält Geheimnisse und wird nur von Henning selbst bearbeitet. Sag ihm, was dort eingetragen werden muss." >&2
    exit 2 ;;
esac
exit 0
