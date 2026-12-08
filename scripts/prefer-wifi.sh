#!/usr/bin/env bash
# Prefiere la WiFi del hogar (IPLAN) sobre el fallback (Huawei) en la R2130.
# Corre por systemd timer. Si NO está en la red preferida y esta aparece en el scan,
# cambia a ella — auto-sana el "salto a la red de respaldo" que aísla al nodo de la LAN.
# La Huawei queda como respaldo real de internet; solo se usa cuando IPLAN no está.
set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH

PREFERRED="${WIFI_PREFERRED:-IPLAN-936085}"

active=$(nmcli -t -f NAME connection show --active 2>/dev/null | grep -Ei 'IPLAN|HUAWEI' | head -1)
[ "$active" = "$PREFERRED" ] && exit 0   # ya está en la preferida → nada que hacer

# No está en la preferida: ¿está en rango? (rescan) → cambiar.
if nmcli -t -f SSID device wifi list --rescan yes 2>/dev/null | grep -qx "$PREFERRED"; then
  logger -t prefer-wifi "WiFi='${active:-ninguna}' → cambiando a '$PREFERRED'"
  nmcli connection up "$PREFERRED" >/dev/null 2>&1 || logger -t prefer-wifi "fallo al subir '$PREFERRED'"
fi
