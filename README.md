# vivo TWS

Noise control, battery and earbud settings for vivo / iQOO TWS earbuds in
Noctalia. Verified on **vivo TWS 4** (DPD2327A, QCC3081, firmware 2.60.1).

The bundled `vivo_tws.py` talks to the earbuds over Bluetooth RFCOMM using
vivo's GAIA-based protocol (no phone app, no extra packages). The service polls
it and publishes a snapshot; the bar widget and the panel render it.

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

`vivo-anc` (symlink to `vivo_tws.py`): `status`, `anc`, `transparency`, `off`,
`toggle [modes]`, and `json status|set <key> <value>|toggle`.

## Notes

- The earbuds accept one RFCOMM client at a time; the helper serialises access
  with a lock in `$XDG_RUNTIME_DIR`.
- The RFCOMM channel (11 on TWS 4) and firmware version are cached in
  `~/.cache/vivo-tws.json`.
- ANC level is only applied in ANC mode, transparency type only in
  transparency mode; mode switches keep both.
- Double-tap actions can't be changed over this protocol on TWS 4.
- "Find earbuds" is untested on hardware (it plays a very loud tone).
