# Spec: Integración UPS Hikvision (NUT → HA) con apagado seguro de 2 máquinas

**Fecha:** 2026-12-07
**Estado:** aprobado (pendiente revisión del usuario)
**Contexto:** UPS Hikvision conectada por USB a la R2130. Detectada como USB HID Power Device
(chipset MGE/Eaton, `ID 0463:0001`, `/dev/usb/hiddev0` + `/dev/hidraw0`). Encaja con el
principio de resiliencia del proyecto y reemplaza el "Mini DC UPS" del BOM.

## Objetivo

Monitorear la UPS desde HA (estado, batería, autonomía) + avisar al iPhone en cortes de luz +
apagar de forma **limpia** las dos máquinas (R2130 y mini-PC) cuando la batería llega a crítica,
protegiendo la DB/SSD. Ambas máquinas cuelgan de la misma UPS (confirmado por el usuario).

## Decisiones (del brainstorming)

- **NUT en el host** (no contenedor): acceso directo al USB HID y, clave, apagado limpio del host.
- **Topología master/esclavo en red:** R2130 = master (habla con la UPS por USB), mini-PC = esclavo
  (se entera por LAN). Ante batería baja, **primero apaga el esclavo**, el master espera y se apaga último.
- **Comportamiento:** avisar al perder energía + apagado seguro en low-battery (LB).

## Arquitectura

```
UPS Hikvision ──USB HID──▶ R2130 (NUT MASTER, Pi OS/Debian)
                            upsd  192.168.1.17:3493  (LAN, NO internet)
                            ├─ driver usbhid-ups
                            ├─ upsmon (master) ─▶ systemctl poweroff (se apaga ÚLTIMA)
                            ├─ HA NUT integration (localhost:3493) ─▶ sensor.ups_*
                            └────────LAN────────▶ mini-PC (NUT SLAVE, Arch)
                                                  upsmon (slave) ─▶ systemctl poweroff (PRIMERA)
```

## Componente 1 — R2130 (NUT master, Debian/Pi OS → apt)

- `sudo apt install nut-server nut-client`.
- `/etc/nut/nut.conf`: `MODE=netserver`.
- `/etc/nut/ups.conf`: definir la UPS
  ```
  [hikvision]
    driver = usbhid-ups
    port = auto
    desc = "UPS Hikvision (entrada R2130)"
  ```
- `/etc/nut/upsd.conf`: `LISTEN 127.0.0.1 3493` + `LISTEN 192.168.1.17 3493` (loopback para HA,
  LAN para el esclavo). **No** `0.0.0.0` (no exponer a toda interfaz).
- `/etc/nut/upsd.users` (root 640, fuera de git): dos usuarios con password aleatoria:
  ```
  [upsmaster]
    password = <secreto>
    upsmon master
  [upsslave]
    password = <secreto>
    upsmon slave
  ```
  (HA lee con `upsmaster` o un usuario de solo lectura; reusa `upsmaster`.)
- `/etc/nut/upsmon.conf`:
  ```
  MONITOR hikvision@localhost 1 upsmaster <secreto> master
  SHUTDOWNCMD "/sbin/shutdown -h +0"
  HOSTSYNC 30
  ```
- Permisos del dispositivo HID: el paquete NUT instala el usuario `nut` + reglas udev; si el driver
  no accede, agregar regla udev para `/dev/hidraw*` del VID 0463 (se verifica en implementación).
- Servicios: `nut-driver-enumerator`/`nut-server` (upsd) + `nut-monitor` (upsmon), habilitados al boot.

## Componente 2 — Mini-PC (NUT slave, Arch → pacman)

- `sudo pacman -S nut`.
- `/etc/nut/nut.conf`: `MODE=netclient`.
- `/etc/nut/upsmon.conf`:
  ```
  MONITOR hikvision@192.168.1.17 1 upsslave <secreto> slave
  SHUTDOWNCMD "/usr/bin/systemctl poweroff"
  ```
- Solo `nut-monitor.service` (upsmon). NO corre upsd ni driver.
- Sin acceso al master (red caída) upsmon avisa pero no apaga por error (comportamiento NUT estándar).

## Componente 3 — HA NUT integration (nativa)

- Settings → Integrations → **NUT**: host `127.0.0.1`, port `3493`, username `upsmaster`, password.
  (HA es network_mode host → `localhost` llega a upsd.) Config entry en `.storage` (fuera de git).
- Entidades resultantes (según lo que exponga la UPS): `sensor.ups_status`/`ups.status`,
  `sensor.ups_battery_charge`, `sensor.ups_battery_runtime`, `sensor.ups_input_voltage`,
  `sensor.ups_load`, etc. (nombres exactos se confirman tras conectar).

## Componente 4 — Automatización (`homeassistant/packages/energia.yaml`, nuevo)

- **Corte de luz:** trigger en el estado de la UPS a "On Battery" (`OB`) → notif accionable
  "⚡ Se cortó la luz — en batería ({{ % }}%, {{ autonomía }} min)".
- **Recuperación:** estado a "Online" (`OL`) → "✅ Volvió la luz".
- **Batería baja:** `OB` + carga < umbral (ej. 30%) o estado `LB` → "🔋 Batería baja, se va a apagar".
- Anti-spam por transición (como `salud_alerta`/`nodo_alerta`).

## Seguridad y resiliencia

- `upsd` solo loopback + IP LAN (no `0.0.0.0`, no internet). Usuarios con password aleatoria.
- Apagado limpio = `shutdown -h` / `systemctl poweroff` → Docker frena ordenado (incl. el crypto-bot,
  que vuelve al boot por `restart: unless-stopped`); evita corromper DB/SSD.
- **Orden:** esclavo (mini-PC) primero; master (R2130) espera `HOSTSYNC` y se apaga último.
- La Pi 5 arranca sola al volver la energía (power-on por defecto); los contenedores vuelven solos.

## En el repo (versionado)

```
nut/
├── r2130/   → nut.conf, ups.conf, upsd.conf, upsd.users.example, upsmon.conf.example
└── minipc/  → nut.conf, upsmon.conf.example
```
Las passwords reales viven en los hosts (`/etc/nut/`, root) + la config entry de HA — fuera de git,
en el backup. Los `.example` llevan placeholders.

## Verificación

- `upsc hikvision@localhost` en la R2130 muestra datos reales (`ups.status: OL`, `battery.charge`).
- `upsc hikvision@192.168.1.17` desde la mini-PC responde (conectividad master↔esclavo).
- HA muestra `sensor.ups_*` con valores vivos.
- **Test de corte (real, lo hace el usuario):** desenchufar la UPS de la pared → llega la notif de
  corte; enchufar → recuperación. `ups.status` pasa OL→OB→OL.
- **Test de apagado por LB:** se DOCUMENTA pero NO se auto-ejecuta (apagaría ambas máquinas). Se
  puede forzar con `upsmon -c fsd` cuando el usuario quiera probarlo a conciencia.

## Documentación (MUST)

- `docs/runbooks/ups-nut.md` (nuevo): instalación/config de NUT en R2130 (master) y mini-PC (slave),
  cómo rotar passwords, cómo correr el test de apagado.
- `docs/estado-actual.md`: sensores UPS + automatización + servicio NUT (host-level).
- `docs/runbooks/onboarding-casa-nueva.md`: NUT es host-level por casa (si la casa tiene UPS).
- `docs/runbooks/pendientes.md`: "Mini UPS" del BOM → reemplazado por la Hikvision integrada.
- `README.md`: mención de UPS/NUT en servicios/resiliencia.

## Fuera de alcance

- Gráficas/históricos elaborados (HA ya guarda historia de los sensores).
- Múltiples UPS o apagado escalonado de más máquinas (hoy solo R2130 + mini-PC).
- Exponer upsd a internet (nunca; solo LAN).
