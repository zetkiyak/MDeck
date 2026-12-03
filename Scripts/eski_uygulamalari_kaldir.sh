#!/bin/bash
# Yerini MDeck'in aldığı Macs Fan Control ve AlDente'yi kaldırır.
# Uygulamalar Çöp Sepeti'ne gider; kök yetkili yardımcıları silinir (şifre sorulur).
set -euo pipefail

LABEL="games.redzet.uyanik.yardimci"
if ! launchctl print "system/$LABEL" 2>/dev/null | grep -q 'state = running'; then
  echo "MDeck'in fan ve şarj yardımcısı çalışmıyor. Önce pencereden Kur." >&2
  exit 1
fi

pkill -x "Macs Fan Control" || true
pkill -x "AlDente" || true
sleep 2

ROOT=""
for old in com.crystalidea.macsfancontrol.smcwrite com.apphousekitchen.aldente-pro.helper; do
  ROOT+="/bin/launchctl bootout system/$old 2>/dev/null; "
  ROOT+="/bin/rm -f /Library/LaunchDaemons/$old.plist /Library/PrivilegedHelperTools/$old; "
done
# Eski yardımcılar giderken fanı ya da şarjı değiştirmiş olabilir; MDeck baştan uygulasın.
ROOT+="/bin/launchctl kickstart -k system/$LABEL"
osascript -e "do shell script \"$ROOT\" with prompt \"Macs Fan Control ve AlDente yardımcıları kaldırılacak.\" with administrator privileges"

for app in "Macs Fan Control" "AlDente"; do
  [[ -d "/Applications/$app.app" ]] || continue
  osascript -e "tell application \"Finder\" to delete POSIX file \"/Applications/$app.app\"" >/dev/null
  echo "Çöp Sepeti'ne taşındı: $app"
done
