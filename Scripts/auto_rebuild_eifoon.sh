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
REBUILD_AFTER_DAYS="${JOETOEP_REBUILD_DAYS:-3}"      # V27.1: profiel geldt 7 dagen; na 3 dagen vernieuwen = 4 dagen speling
BASE="$HOME/Library/Application Support/JoeToep-AutoBuild"
SRC="$BASE/src"
DERIVED="$BASE/DerivedData"
STATE="$BASE/state"
LOG="$HOME/Library/Logs/JoeToep-AutoBuild.log"
LOCK="$BASE/lock"

mkdir -p "$BASE" "$STATE" "$(dirname "$LOG")"
[[ -f "$LOG" && $(stat -f%z "$LOG") -gt 5000000 ]] && mv -f "$LOG" "$LOG.old"   # V27.1: log klein houden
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
age_pre=$(( ( $(date +%s) - $(cat "$STATE/last_install_epoch" 2>/dev/null || print 0) ) / 86400 ))
# V27.1: bij een bijna verlopen profiel (≥ 5 dagen) toch bouwen, ook op batterij.
if pmset -g batt | grep -q "Battery Power" && [[ -n "$batt" && "$batt" -lt 40 && $FORCE -eq 0 && $age_pre -lt 5 ]]; then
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
# V27.1: dit script werkt zichzelf bij vanuit main (geldt vanaf de volgende run).
if [[ -f "$SRC/Scripts/auto_rebuild_eifoon.sh" && "${0:A}" == "$BASE/auto_rebuild_eifoon.sh" ]] \
   && ! cmp -s "$SRC/Scripts/auto_rebuild_eifoon.sh" "$BASE/auto_rebuild_eifoon.sh"; then
  cp "$SRC/Scripts/auto_rebuild_eifoon.sh" "$BASE/auto_rebuild_eifoon.sh.new" && mv "$BASE/auto_rebuild_eifoon.sh.new" "$BASE/auto_rebuild_eifoon.sh"
  log "script bijgewerkt vanuit main"
fi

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
  (( age_days >= 5 )) && notify "eiFoon niet gevonden" "Profiel verloopt bijna: sluit de eiFoon aan of zet hem op hetzelfde wifi."
  exit 0
fi

# 4. Bouwen. V27.1: lukt de nieuwste code niet, dan de laatst gelukte commit opnieuw ondertekenen,
#    zodat de app op de iPhone nooit verloopt door een kapotte commit.
# V29: met tijdslimiet. Een xcodebuild die tegelijk met een andere build liep, bleef ooit 3 uur stilstaan
# (0 % CPU) en hield zo elke volgende controle tegen. Na 40 minuten stoppen en één keer opnieuw proberen.
build_once() {
  xcodebuild build -project "$SRC/JoeToep.xcodeproj" -scheme JoeToep -configuration Release \
    -destination "id=$device_id" -derivedDataPath "$DERIVED" -allowProvisioningUpdates >> "$LOG" 2>&1 &
  local pid=$!
  ( sleep 2400; kill -TERM $pid 2>/dev/null; sleep 20; kill -KILL $pid 2>/dev/null ) &
  local guard=$!
  wait $pid; local rc=$?
  kill $guard 2>/dev/null
  return $rc
}
build() {
  build_once && return 0
  log "build stopte of mislukte — nog één poging"
  pkill -f "SWBBuildService" 2>/dev/null
  build_once
}
log "bouwen $commit voor $DEVICE_NAME ($device_id), profiel $age_days dagen oud"
if ! build; then
  good=$(cat "$STATE/last_good_commit" 2>/dev/null)
  if [[ -n "$good" && "$good" != "$commit" ]] && git -C "$SRC" checkout -q --detach "$good" >> "$LOG" 2>&1 && build; then
    log "nieuwste code ($commit) bouwde niet — laatst gelukte versie $good opnieuw ondertekend"
    commit="$good-fallback"
  else
    print -r -- "build mislukt $(date '+%F %R') ($commit)" > "$STATE/last_result"
    log "BUILD MISLUKT — zie hierboven"
    (( age_days >= 5 )) && notify "Build mislukt" "JoeToep verloopt over $((7 - age_days)) dag(en). Zie ~/Library/Logs/JoeToep-AutoBuild.log"
    exit 1
  fi
fi
app="$DERIVED/Build/Products/Release-iphoneos/JoeToep.app"

# 5. Installeren (de app-data blijft bewaard).
if ! xcrun devicectl device install app --device "$device_id" "$app" >> "$LOG" 2>&1; then
  print -r -- "installatie mislukt $(date '+%F %R') ($commit)" > "$STATE/last_result"
  log "INSTALLATIE MISLUKT"; (( age_days >= 5 )) && notify "Installatie mislukt" "Ontgrendel de eiFoon en houd hem bij de Mac."; exit 1
fi
date +%s > "$STATE/last_install_epoch"
date '+%F %R' > "$STATE/last_install"
print -r -- "${commit%-fallback}" > "$STATE/last_commit"
[[ "$commit" != *-fallback ]] && print -r -- "$commit" > "$STATE/last_good_commit"
print -r -- "ok $(date '+%F %R') ($commit)" > "$STATE/last_result"
log "OK — geïnstalleerd op $DEVICE_NAME ($commit); geldig tot ongeveer $(date -v+7d '+%a %d %b')"
# V27.1: geen melding bij succes (stil op de achtergrond).
# Oude builds opruimen (scheelt GB's).
find "$DERIVED/Build/Intermediates.noindex" -maxdepth 0 -mtime +14 -exec rm -rf {} + 2>/dev/null
exit 0
