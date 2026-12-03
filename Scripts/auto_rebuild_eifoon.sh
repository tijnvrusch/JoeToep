#!/bin/zsh
# V27: JoeToep automatisch opnieuw bouwen en op de eiFoon zetten (gratis Apple-account → profiel verloopt na 7 dagen).
#
# Draait via launchd (zie Scripts/install_auto_rebuild.sh), zonder Claude en zonder Xcode-venster:
#   1. haalt de nieuwste `main` van GitHub op in ~/Library/Application Support/JoeToep-AutoBuild/src
#      (buiten ~/Documents, want macOS blokkeert achtergrondtaken daar),
#   2. bouwt alleen als het nodig is: laatste installatie ouder dan REBUILD_AFTER_DAYS dagen, nieuwe code op main,
#      of met --force,
#   3. bouwt een Release voor de iPhone met je eigen (gratis) team en installeert hem met devicectl
#      (kabel of hetzelfde wifi-netwerk; de iPhone mag vergrendeld zijn maar moet ooit "Vertrouw deze computer" hebben gehad),
#   4. schrijft alles naar ~/Library/Logs/JoeToep-AutoBuild.log en geeft een macOS-melding bij succes of fout.
#
# Handmatig:  zsh Scripts/auto_rebuild_eifoon.sh --force     (nu bouwen en installeren)
#             zsh Scripts/auto_rebuild_eifoon.sh --status    (laatste resultaat en profielleeftijd tonen)

set -u
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

DEVICE_NAME="${JOETOEP_DEVICE:-eiFoon}"
REPO_URL="https://github.com/tijnvrusch/JoeToep.git"
BRANCH="${JOETOEP_BRANCH:-main}"
REBUILD_AFTER_DAYS="${JOETOEP_REBUILD_DAYS:-4}"      # profiel geldt 7 dagen; ruim op tijd vernieuwen
BASE="$HOME/Library/Application Support/JoeToep-AutoBuild"
SRC="$BASE/src"
DERIVED="$BASE/DerivedData"
STATE="$BASE/state"
LOG="$HOME/Library/Logs/JoeToep-AutoBuild.log"
LOCK="$BASE/lock"

mkdir -p "$BASE" "$STATE" "$(dirname "$LOG")"
log() { print -r -- "$(date '+%Y-%m-%d %H:%M:%S')  $*" >> "$LOG"; }
notify() { /usr/bin/osascript -e "display notification \"$2\" with title \"JoeToep auto-build\" subtitle \"$1\"" >/dev/null 2>&1 || true; }

if [[ "${1:-}" == "--status" ]]; then
  print "Laatste installatie : $(cat "$STATE/last_install" 2>/dev/null || print nooit)"
  print "Laatste commit      : $(cat "$STATE/last_commit" 2>/dev/null || print -)"
  print "Laatste resultaat   : $(cat "$STATE/last_result" 2>/dev/null || print -)"
  print "Log                 : $LOG"
  tail -n 8 "$LOG" 2>/dev/null
  exit 0
fi
FORCE=0; [[ "${1:-}" == "--force" ]] && FORCE=1

# Eén tegelijk (launchd + handmatig).
if ! mkdir "$LOCK" 2>/dev/null; then
  if [[ -n "$(find "$LOCK" -mmin +120 2>/dev/null)" ]]; then rm -rf "$LOCK"; mkdir "$LOCK"; else log "al bezig — overgeslagen"; exit 0; fi
fi
trap 'rm -rf "$LOCK"' EXIT

# Alleen op netstroom of met genoeg batterij bouwen (een build kost een paar minuten volle CPU).
batt=$(pmset -g batt | grep -Eo '[0-9]+%' | head -1 | tr -d '%')
if pmset -g batt | grep -q "Battery Power" && [[ -n "$batt" && "$batt" -lt 40 && $FORCE -eq 0 ]]; then
  log "op batterij ($batt%) — later opnieuw"; exit 0
fi

# 1. Broncode bijwerken.
if [[ ! -d "$SRC/.git" ]]; then
  log "eerste keer: clone $REPO_URL"
  git clone -q --branch "$BRANCH" "$REPO_URL" "$SRC" >> "$LOG" 2>&1 || { log "clone mislukt"; notify "Mislukt" "GitHub niet bereikbaar"; exit 1; }
else
  git -C "$SRC" fetch -q origin "$BRANCH" >> "$LOG" 2>&1 && git -C "$SRC" reset -q --hard "origin/$BRANCH" >> "$LOG" 2>&1 \
    || log "fetch mislukt — bouw met de laatste bekende code"
fi
commit=$(git -C "$SRC" rev-parse --short HEAD)

# 2. Nodig?
last_install=$(cat "$STATE/last_install_epoch" 2>/dev/null || print 0)
age_days=$(( ( $(date +%s) - last_install ) / 86400 ))
if [[ $FORCE -eq 0 && $age_days -lt $REBUILD_AFTER_DAYS && "$commit" == "$(cat "$STATE/last_commit" 2>/dev/null)" ]]; then
  exit 0   # stil: niets te doen
fi

# 3. Toestel bereikbaar?
device_line=$(xcrun devicectl list devices 2>/dev/null | grep -F "$DEVICE_NAME" | head -1)
device_id=$(print -r -- "$device_line" | grep -Eo '[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}' | head -1)
if [[ -z "$device_id" ]] || print -r -- "$device_line" | grep -q "unavailable"; then
  log "$DEVICE_NAME niet bereikbaar (profiel $age_days dagen oud) — later opnieuw"
  # Waarschuwen als het profiel bijna verloopt en de iPhone al een tijd niet te zien was.
  (( age_days >= 6 )) && notify "eiFoon niet gevonden" "Profiel verloopt bijna: sluit de eiFoon aan of zet hem op hetzelfde wifi."
  exit 0
fi

# 4. Bouwen.
log "bouwen $commit voor $DEVICE_NAME ($device_id), profiel $age_days dagen oud"
if ! xcodebuild build -project "$SRC/JoeToep.xcodeproj" -scheme JoeToep -configuration Release \
      -destination "id=$device_id" -derivedDataPath "$DERIVED" -allowProvisioningUpdates \
      >> "$LOG" 2>&1; then
  print -r -- "build mislukt $(date '+%F %R') ($commit)" > "$STATE/last_result"
  log "BUILD MISLUKT — zie hierboven"; notify "Build mislukt" "Zie ~/Library/Logs/JoeToep-AutoBuild.log"; exit 1
fi
app="$DERIVED/Build/Products/Release-iphoneos/JoeToep.app"

# 5. Installeren (de app-data blijft bewaard).
if ! xcrun devicectl device install app --device "$device_id" "$app" >> "$LOG" 2>&1; then
  print -r -- "installatie mislukt $(date '+%F %R') ($commit)" > "$STATE/last_result"
  log "INSTALLATIE MISLUKT"; notify "Installatie mislukt" "Is de eiFoon ontgrendeld en vertrouwd?"; exit 1
fi
date +%s > "$STATE/last_install_epoch"
date '+%F %R' > "$STATE/last_install"
print -r -- "$commit" > "$STATE/last_commit"
print -r -- "ok $(date '+%F %R') ($commit)" > "$STATE/last_result"
log "OK — geïnstalleerd op $DEVICE_NAME ($commit); geldig tot ongeveer $(date -v+7d '+%a %d %b')"
notify "Bijgewerkt" "JoeToep ($commit) staat op de $DEVICE_NAME, geldig tot $(date -v+7d '+%d %b')."
# Oude builds opruimen (scheelt GB's).
find "$DERIVED/Build/Intermediates.noindex" -maxdepth 0 -mtime +14 -exec rm -rf {} + 2>/dev/null
exit 0
