# UPS (NUT) — monitoreo + apagado seguro

UPS Hikvision por USB a la R2130. NUT en el host (no contenedor) lee la UPS, la expone a HA y
apaga de forma limpia las dos máquinas en batería crítica. Spec: `docs/superpowers/specs/2026-12-07-ups-nut-design.md`.

## Topología

```
UPS ──USB HID──▶ R2130 (NUT master)  upsd 127.0.0.1 + 192.168.1.17:3493
                   ├─ driver usbhid-ups (subdriver MGE HID — chipset Eaton/MGE, VID 0463)
                   ├─ upsmon master ─▶ apaga la R2130 (ÚLTIMA)
                   ├─ HA NUT integration (localhost) ─▶ sensor.hikvision_*
                   └──LAN──▶ mini-PC (NUT slave)  upsmon ─▶ apaga la mini-PC (PRIMERA)
```

Orden de apagado (NUT estándar): en low-battery, el esclavo se apaga primero; el master espera
`HOSTSYNC` y se apaga último (es el que habla con la UPS).

## Ver estadísticas

- **CLI:** `ssh r2130 upsc hikvision@localhost` (todo) · `upsc hikvision@localhost battery.charge`.
- **HA:** entidades `sensor.hikvision_status` (Online/On Battery/Low Battery), `_battery_charge` (%),
  `_battery_runtime` (s), `_load` (%), `_input_voltage` / `_output_voltage` (V), `_input_frequency`.
  La automatización usa `sensor.hikvision_status_data` (raw: `OL`/`OB`/`LB`).

## Config

Plantillas versionadas en `nut/r2130/` y `nut/minipc/` (passwords con placeholder). Las reales:
- **R2130** `/etc/nut/{nut.conf,ups.conf,upsd.conf,upsd.users,upsmon.conf}` (root:nut 640). Passwords
  del monitor en `/root/.nut-upsmaster.pw` y `/root/.nut-upsslave.pw` (600). `MODE=netserver`.
- **mini-PC** `/etc/nut/{nut.conf,upsmon.conf}`. `MODE=netclient`. Password = la de `[upsslave]` del master.
- **HA** NUT integration: host `127.0.0.1`, port `3493`, user `upsmaster` (config entry en `.storage`).

## Instalación (resumen, por si hay que rehacerla)

### R2130 (master, Debian/Pi OS)
```bash
sudo apt install nut-server nut-client
# copiar nut/r2130/*.conf a /etc/nut/ ; crear upsd.users y upsmon.conf con passwords reales
sudo udevadm control --reload-rules && sudo udevadm trigger   # permiso del nut user al HID
sudo systemctl enable --now nut-server nut-monitor
upsc hikvision@localhost          # verificar
```
Gotcha: si la UPS se enchufó ANTES de instalar NUT, correr el `udevadm trigger` (si no, el driver
no accede al `/dev/bus/usb/...` y entra en loop de auto-restart).

### mini-PC (slave, Arch)
```bash
sudo pacman -Sy nut                # refrescar DB; instala libmodbus + nut
# copiar nut/minipc/* a /etc/nut/ ; upsmon.conf con la password del slave
sudo systemctl enable --now nut-monitor.service
upsc hikvision@192.168.1.17        # verificar conectividad al master
```
**Gotcha Arch (partial upgrade):** `nut` puede quedar linkeado contra una `libssl` más nueva que la
instalada (`libssl.so.4: cannot open shared object file`). Fix: `sudo pacman -Syu` (update completo,
probablemente reboot) para alinear openssl. Después `systemctl start nut-monitor` anda.

## Rotar passwords

1. En la R2130: nuevas con `openssl rand -hex 24`, actualizar `/etc/nut/upsd.users`,
   `/etc/nut/upsmon.conf` (master) y `/root/.nut-*.pw`; `sudo systemctl restart nut-server nut-monitor`.
2. mini-PC: actualizar `/etc/nut/upsmon.conf` (slave) con la nueva; `systemctl restart nut-monitor`.
3. HA: reconfigurar la integración NUT con la nueva password de `upsmaster`.

## Probar

- **Corte (seguro):** desenchufar la UPS de la pared → `ups.status` pasa `OL`→`OB`, llega la notif
  "⚡ Se cortó la luz". Enchufar → `OL`, notif "✅ Volvió la luz".
- **Apagado por batería baja:** NO se prueba sin querer (apaga las dos máquinas). Para probarlo a
  conciencia: `sudo upsmon -c fsd` en el master (fuerza el shutdown). Hacerlo solo con todo cerrado.
