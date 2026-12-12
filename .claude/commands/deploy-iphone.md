---
description: HausPlaner bauen und über WLAN auf Hennings iPhone installieren und starten
allowed-tools: Bash(xcodegen:*), Bash(xcodebuild:*), Bash(xcrun devicectl:*), Bash(git:*), Bash(grep:*)
---

Baue den aktuellen Stand von HausPlaner und installiere ihn auf dem iPhone. Zusätzliche Wünsche des Nutzers: $ARGUMENTS

Regeln:
- Immer im Ordner `~/Developer/Hausgestaltung-App` arbeiten, nie im Desktop-Ordner (Xcode scheitert am „ – “ im Pfad).
- Gebaut wird der Arbeitsbaum, wie er ist. Nur wenn der Nutzer „neueste Version“ oder „pull“ sagt, vorher `git pull --ff-only`.
- `<dd>` ist ein Ordner im Scratchpad, nicht im Repo.

Schritte:

1. `cd ~/Developer/Hausgestaltung-App && xcodegen generate`
2. Bauen, Ausgabe in eine Log-Datei im Scratchpad:
   ```sh
   xcodebuild -scheme HausPlaner -destination 'platform=iOS,name=iPhone von Henning' \
     -allowProvisioningUpdates DEVELOPMENT_TEAM=3BTXJM84NR CODE_SIGN_STYLE=Automatic \
     -derivedDataPath <dd> build > <log> 2>&1
   grep -E "error:|BUILD (SUCCEEDED|FAILED)" <log> | sort -u | head
   ```
   Bei `BUILD FAILED`: Fehler zeigen und aufhören.
3. Installieren:
   ```sh
   xcrun devicectl device install app --device 6EAFC5C9-5D09-5F63-ADB7-E8A0098CBC84 <dd>/Build/Products/Debug-iphoneos/HausPlaner.app
   ```
4. Starten:
   ```sh
   xcrun devicectl device process launch --device 6EAFC5C9-5D09-5F63-ADB7-E8A0098CBC84 --terminate-existing de.henning.hausplaner
   ```

Wenn das iPhone nicht gefunden wird oder „unavailable“ ist: den Nutzer bitten, das iPhone zu entsperren und ins selbe WLAN wie den Mac zu bringen, dann Schritt 3 wiederholen. Nicht in einer Schleife neu versuchen.

Zum Schluss in zwei, drei Zeilen melden: installierte Version (`MARKETING_VERSION` und `CURRENT_PROJECT_VERSION` aus `project.yml`), Commit (`git log --oneline -1`) und ob es nicht committete Änderungen im Build gab (`git status --short`).
