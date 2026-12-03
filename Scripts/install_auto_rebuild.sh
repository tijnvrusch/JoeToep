#!/bin/zsh
# V27: zet de automatische herbouw voor de eiFoon aan (launchd-taak voor deze gebruiker).
#   zsh Scripts/install_auto_rebuild.sh            → installeren/bijwerken en meteen één keer controleren
#   zsh Scripts/install_auto_rebuild.sh --remove   → taak weer weghalen
set -eu
LABEL="nl.tijn.joetoep.autorebuild"
BASE="$HOME/Library/Application Support/JoeToep-AutoBuild"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SCRIPT="$BASE/auto_rebuild_eifoon.sh"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [[ "${1:-}" == "--remove" ]]; then rm -f "$PLIST"; print "Automatische herbouw uitgezet."; exit 0; fi

mkdir -p "$BASE" "$HOME/Library/LaunchAgents"
# Het script zelf buiten ~/Documents zetten (launchd mag daar niet zomaar in).
cp "${0:A:h}/auto_rebuild_eifoon.sh" "$SCRIPT"; chmod +x "$SCRIPT"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>/bin/zsh</string><string>$SCRIPT</string></array>
  <key>StartInterval</key><integer>3600</integer>
  <key>RunAtLoad</key><true/>
  <key>LowPriorityIO</key><true/>
  <key>Nice</key><integer>10</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/JoeToep-AutoBuild.launchd.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/JoeToep-AutoBuild.launchd.log</string>
</dict></plist>
EOF
launchctl bootstrap "gui/$(id -u)" "$PLIST"
print "Automatische herbouw staat aan: elk uur een snelle controle (en na het ontwaken), bouwen alleen als het profiel ≥ 3 dagen oud is of er nieuwe code op main staat."
print "Status:  zsh \"$SCRIPT\" --status"
print "Nu meteen bouwen:  zsh \"$SCRIPT\" --force"
