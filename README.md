# vivo TWS

Noise control, battery and earbud settings for vivo / iQOO TWS earbuds in
Noctalia. Verified on **vivo TWS 4** (DPD2327A, QCC3081, firmware 2.60.1).

## Requirements

Version 2.x needs the [vivo-tws](https://github.com/ex1side/vivo-tws) background
service, which holds the earbuds' Bluetooth connection. The bar and panel update
the moment something changes (a stem press, an earbud taken out, a battery
change) and clicks apply in a few tens of milliseconds.

```sh
git clone https://github.com/ex1side/vivo-tws && cd vivo-tws
make install
systemctl --user enable --now vivo-tws
```

The service also has a tray icon; set `tray = false` in
`~/.config/vivo-tws/config.toml` if the bar widget is enough. Low-battery and
mode-change notifications, the earbuds' MAC address and the like are configured
there as well.

**Standalone edition:** [1.0.0](https://github.com/ex1side/noctalia-vivo-tws/releases/tag/v1.0.0)
works without the service (it bundles a Python helper and polls every 30 s).
Don't run 1.x and the service together: the earbuds accept one control
connection at a time.

## Bar widget

Icon = current mode (ANC `ear-off`, transparency `ear`, normal `headphones`)
plus the lowest earbud battery. Left click: panel. Right click: cycle modes
(set which ones in settings). Scroll: step through modes.

## Panel

Battery + wear state for each earbud and the case · ANC / Transparency / Normal ·
ANC strength · transparency type · EQ preset · game mode · wear detection ·
long-press cycle · double-tap actions (read-only) · find earbuds · paired
devices (multipoint).

## IPC

```sh
noctalia msg plugin ex1side/vivo-tws:service all toggle
noctalia msg plugin ex1side/vivo-tws:service all anc|transparency|off
noctalia msg plugin ex1side/vivo-tws:service all set "eq bass"
noctalia msg plugin ex1side/vivo-tws:service all set "anc-level deep"
noctalia msg plugin ex1side/vivo-tws:service all set "game on"
noctalia msg panel-toggle ex1side/vivo-tws:panel
```

## CLI

The service ships `vivo-tws` (also `vivo-anc`): `status`, `anc`,
`transparency`, `off`, `toggle [modes]`, `set <key> <value>`, `watch`. See the
[vivo-tws README](https://github.com/ex1side/vivo-tws#cli).

## Notes

- ANC level is only applied in ANC mode, transparency type only in
  transparency mode; mode switches keep both.
- Double-tap actions can't be changed over this protocol on TWS 4.
- "Find earbuds" is untested on hardware (it plays a very loud tone).
