# Runbook: R2130 — instalación y recovery

## Acceso
- `ssh r2130` desde el mini-PC (alias en ~/.ssh/config → `pi@192.168.1.17`, clave `~/.ssh/minipc-to-raspi5`).
- Servicios: HA en http://192.168.1.17:8123, MQTT en 192.168.1.17:1883.
- Deploy key de GitHub: solo lectura (`r2130-deploy-readonly`). Los commits salen del mini-PC; la R2130 solo hace `git pull`.

## Recovery desde cero
1. Flashear Raspberry Pi OS Lite 64-bit al NVMe (usuario `pi`, SSH por clave,
   hostname `r2130`, TZ America/Argentina/Buenos_Aires).
2. `curl -fsSL https://get.docker.com | sudo sh && sudo usermod -aG docker pi`
3. Generar clave `ssh-keygen -t ed25519` y re-autorizarla como deploy key (read-only) del repo.
4. `sudo mkdir -p /opt/home-automation && sudo chown pi: /opt/home-automation`
   `git clone git@github.com:Ltaverna/home-automation.git /opt/home-automation`
5. Restaurar del último backup (tiene .env, mosquitto/config/passwd,
   homeassistant/.storage, homeassistant/secrets.yaml y homeassistant/custom_components):
   `sudo tar -xzf config-<fecha>.tar.gz -C /opt`
   Sin backup, recrear a mano:
   - `.env` desde `.env.example` + passwd con `mosquitto_passwd`
   - `homeassistant/secrets.yaml`: completar desde `secrets.yaml.example`
     (`st_bearer`, `st_url`, `lg_mac`, `samsung_mac`; el token se regenera en
     account.smartthings.com/tokens, scopes Devices)
   - Para una casa NUEVA (no recovery), seguir `onboarding-casa-nueva.md`.
   - custom_components: HACS (`wget -O - https://get.hacs.xyz | bash -` dentro del
     contenedor) + `samsungtv_smart` (release zip de ollo69/ha-samsungtv-smart)
6. Permisos mosquitto: `sudo chown 1883:1883 mosquitto/config/passwd mosquitto/data mosquitto/log && sudo chmod 600 mosquitto/config/passwd`
7. `cd /opt/home-automation && docker compose up -d`
8. Re-agregar el cron de backup: `30 4 * * * /opt/home-automation/scripts/backup.sh`
9. Tailscale: `curl -fsSL https://tailscale.com/install.sh | sh && sudo tailscale up`
   (autenticar) y `sudo tailscale serve --bg 8123`.
10. Si `.storage` se perdió: rehacer onboarding + integraciones (MQTT, webOS con pairing en
    TV, samsungtv_smart con token ST, HomeKit re-pairing en app Casa) y regenerar tokens de
    API (el del mini-PC vive en `~/.ha_token`).

## Backups (dos capas)
- **Local** 04:30 (cron root) → /opt/backups/home-automation/ (tar, 14 días). Protege errores operativos.
- **Off-site cifrado** 04:45 (cron root) → Cloudflare R2 con restic (`scripts/backup-offsite.sh`).
  Incremental, cifrado, retención 7d/4w/6m. Credenciales en `/opt/home-automation/.restic-env`
  (600, fuera de git; plantilla en `.restic-env.example`). Corre como **root** (necesita leer
  `.storage`/`passwd`). Dead-man opcional vía `BACKUP_HC_URL`.
- Las configs también están en git; `.env` / `.storage` / `secrets.yaml` / `passwd` / DB de caras
  SOLO en los backups.

### Restaurar desde R2 (disaster recovery)
1. Instalar restic; crear `.restic-env` desde `.restic-env.example` con las credenciales R2 y la
   `RESTIC_PASSWORD` (guardada fuera del R2130 — **sin ella el backup es irrecuperable**).
2. `sudo bash -c 'set -a; source /opt/home-automation/.restic-env; set +a; restic snapshots'` → elegir snapshot.
3. `restic restore <id> --target /tmp/r` y mover a `/opt/home-automation`, o `--target /` con cuidado.
4. **DB de HA:** el backup guarda `homeassistant/home-assistant_v2.db.bak` (snapshot consistente, no
   la `.db` viva). Renombrarlo antes de arrancar: `mv homeassistant/home-assistant_v2.db.bak
   homeassistant/home-assistant_v2.db`. (Si no existe el `.bak`, el backup se hizo sin sqlite3 y trae la `.db`.)
5. `docker compose up -d`.

## Red / WiFi (resiliencia)
- El R2130 va por **WiFi** a **IPLAN** (SSIDs `IPLAN-936085` / `-5G`); el DHCP de IPLAN le reserva
  `192.168.1.17`. **HUAWEI-5G-2GNw** es fallback de internet (autoconnect-priority -10).
- `scripts/prefer-wifi.sh` + `prefer-wifi.timer` (systemd, 3 min): si cayó a la Huawei y IPLAN está
  en rango, lo reconecta solo a IPLAN. Setup: copiar los units a `/etc/systemd/system/` y
  `systemctl enable --now prefer-wifi.timer`.
- **Síntoma de "saltó de red":** HA/MCP/landing dan 200 (por Tailscale/Cloudflare) pero la LAN `.17`
  no responde → el nodo está en la Huawei. Rescate por Tailscale: `sudo scripts/prefer-wifi.sh`
  (o `nmcli connection up preconfigured`), luego `systemctl restart nut-server nut-monitor`.

## Acceso remoto (Tailscale)
- R2130 en tailnet: `100.105.233.7` / `https://r2130.tail71f19f.ts.net` (proxy `tailscale serve` → 8123).
- HA Companion en iPhone: external URL = la URL de tailscale; internal URL = http://192.168.1.17:8123.
- Gotcha HA 2026.x: la config del componente `http` se migra de YAML a `.storage/http` en el
  PRIMER arranque (`yaml_migration_done: true`) y después el bloque `http:` del YAML SE IGNORA.
  Si cambiás trusted_proxies en YAML y no aplica: parar HA, borrar `.storage/http` (backup antes)
  y arrancar — la migración se re-ejecuta desde el YAML.

## Notas del hardware
- reComputer AI R2130: Pi 5 8GB + Hailo-8 26 TOPS (`/dev/hailo0`, driver de fábrica) + NVMe 512GB.
- Para Fase 4 (Frigate 0.16): verificar HailoRT == 4.21.0 en el host; si no coincide,
  usar el script oficial `user_installation.sh` de Frigate, NO el paquete apt.
