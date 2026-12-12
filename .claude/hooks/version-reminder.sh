#!/bin/sh
# Stop: Wenn App-Code geändert wurde, die Version in project.yml aber nicht, einmal erinnern.
input=$(cat)
# Nur einmal pro Antwort erinnern, sonst entsteht eine Schleife.
[ "$(printf '%s' "$input" | jq -r '.stop_hook_active // false')" = "true" ] && exit 0

cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0
changed=$( { git diff --name-only HEAD; git ls-files --others --exclude-standard; } 2>/dev/null)

printf '%s\n' "$changed" | grep -q '^HausPlaner/' || exit 0
git diff HEAD -- project.yml 2>/dev/null | grep -q '^[-+] *MARKETING_VERSION' && exit 0

jq -n '{decision: "block", reason: "App-Code unter HausPlaner/ ist geändert, die Version in project.yml aber nicht. Wenn die Änderung für Nutzer sichtbar und fertig ist: MARKETING_VERSION und CURRENT_PROJECT_VERSION erhöhen und den Abschnitt „Stand“ im README ergänzen. Ist die Arbeit noch nicht fertig oder nicht sichtbar, kurz sagen, warum die Version bleibt."}'
exit 0
