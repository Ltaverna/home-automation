#!/usr/bin/env bash
# Prefiere la WiFi del hogar (IPLAN) sobre el fallback (Huawei) en la R2130. systemd timer.
# Detecta por SSID, no por perfil: el R2130 tiene 2 perfiles para IPLAN ("preconfigured" e
# "IPLAN-936085"), ambos con SSID IPLAN-936085. Si NO está en el SSID de IPLAN y este aparece en
# el scan, se conecta. Así auto-sana el salto a la Huawei (que aísla el nodo de la LAN).
# La Huawei queda solo como respaldo real de internet (cuando IPLAN no está).
set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH

PREFERRED_SSID="${WIFI_PREFERRED:-IPLAN-936085}"
PREFERRED_PROFILE="${WIFI_PREFERRED_PROFILE:-IPLAN-936085}"

cur=$(nmcli -t -f ACTIVE,SSID device wifi 2>/dev/null | awk -F: '/^yes:/{print $2; exit}')
[ "$cur" = "$PREFERRED_SSID" ] && exit 0   # ya en IPLAN → nada que hacer

if nmcli -t -f SSID device wifi list --rescan yes 2>/dev/null | grep -qx "$PREFERRED_SSID"; then
  logger -t prefer-wifi "SSID='${cur:-ninguno}' → conectando a IPLAN"
  nmcli connection up "$PREFERRED_PROFILE" >/dev/null 2>&1 \
    || nmcli device wifi connect "$PREFERRED_SSID" >/dev/null 2>&1 \
    || logger -t prefer-wifi "no se pudo conectar a IPLAN"
fi
