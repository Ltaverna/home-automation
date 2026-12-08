#!/usr/bin/env bash
# Prefiere la WiFi del hogar (IPLAN) sobre el fallback (Huawei) en la R2130. systemd timer.
# IPLAN tiene dos bandas: "IPLAN-936085" (2.4G) e "IPLAN-936085-5G" (5G), y dos perfiles NM
# ("preconfigured" = 5G, "IPLAN-936085" = 2.4G). Cualquiera de las dos es IPLAN (misma LAN, .17).
# Lógica: si NO está en NINGUNA banda de IPLAN (o sea, cayó a la Huawei) y IPLAN aparece en el scan,
# reconecta a IPLAN (prefiere 5G). Así auto-sana el salto a la Huawei que aísla el nodo de la LAN.
set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH

cur=$(nmcli -t -f ACTIVE,SSID device wifi 2>/dev/null | awk -F: '/^yes:/{print $2; exit}')
case "$cur" in
  IPLAN*) exit 0 ;;   # ya en cualquier banda de IPLAN → nada que hacer
esac

# No está en IPLAN (Huawei o desconectado): si IPLAN está en rango, reconectar.
if nmcli -t -f SSID device wifi list --rescan yes 2>/dev/null | grep -qiE '^IPLAN-936085'; then
  logger -t prefer-wifi "SSID='${cur:-ninguno}' → reconectando a IPLAN"
  nmcli connection up "preconfigured"   >/dev/null 2>&1 \
    || nmcli connection up "IPLAN-936085" >/dev/null 2>&1 \
    || logger -t prefer-wifi "no se pudo conectar a IPLAN"
fi
