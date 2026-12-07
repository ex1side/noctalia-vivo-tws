--!nonstrict
-- vivo TWS panel — the [[panel]] entry.
--
-- Header (name, model, refresh, settings), battery and wear status per earbud
-- and for the case, the three noise modes, ANC strength and transparency
-- type, sound (EQ, game mode), controls (wear detection, long-press cycle,
-- double-tap actions), find-my-earbuds, and the multipoint device list.

local shared = require("./shared.luau")

local snap = nil
local isOpen = false
local ringing = false

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

local function compact(list)
  local out = {}
  for _, node in list do
    if node then
      table.insert(out, node)
    end
  end
  return out
end

local function busy(key)
  return snap ~= nil and snap.pending == key
end

-- ── Building blocks ──────────────────────────────────────────────────────────

local function card(children, key)
  return ui.column({ key = key, gap = 8, padding = 10, radius = 12, fill = "surface_container/0.55" }, children)
end

local function sectionTitle(glyph, text)
  return ui.row({ gap = 6, align = "center" }, {
    ui.glyph({ name = glyph, size = 14, color = "on_surface/0.6" }),
    ui.label({ text = text, fontSize = 11, fontWeight = "bold", color = "on_surface/0.6" }),
  })
end

-- Hints go in a hover tooltip on the label, so every row is one line tall and
-- the whole panel fits without scrolling.
local function settingRow(glyph, label, hint, control)
  return ui.row({ gap = 10, align = "center" }, {
    ui.glyph({ name = glyph, size = 16, color = "on_surface/0.75" }),
    ui.column({ flexGrow = 1, tooltip = hint }, {
      ui.label({ text = label, fontSize = 13, maxLines = 1 }),
    }),
    control,
  })
end

local function select(key, list, keyMap, prefix, current, onPick, enabled)
  local options = {}
  for _, v in list do
    table.insert(options, tr(`{prefix}.{keyMap[v]}`))
  end
  return ui.select({
    key = key,
    options = options,
    selectedIndex = shared.indexOf(list, current),
    placeholder = "—",
    controlSize = "sm",
    width = 150,
    enabled = enabled ~= false,
    onChange = function(index, _text)
      local v = list[(tonumber(index) or 0) + 1]
      if v ~= nil and v ~= current then
        onPick(v)
      end
    end,
  })
end

local function toggle(key, checked, onSet)
  return ui.toggle({
    key = key,
    checked = checked == true,
    enabled = snap ~= nil and snap.connected and checked ~= nil,
    onChange = function(value)
      onSet(value == "true")
    end,
  })
end

-- ── Sections ─────────────────────────────────────────────────────────────────

-- Find-my-earbuds lives in the header: a whole card for one button pushed the
-- panel past the height Noctalia will lay out.
local function findButton()
  local worn = snap.wear and (snap.wear.left == "worn" or snap.wear.right == "worn")
  local tip = ringing and tr("find.stop") or `{tr("find.title")}: {worn and tr("find.worn_warning") or tr("find.hint")}`
  return ui.button({
    key = ringing and "find-stop" or "find-ring",
    glyph = ringing and "bell-off" or "bell-ringing",
    variant = ringing and "destructive" or "ghost",
    controlSize = "sm",
    tooltip = tip,
    enabled = not busy("find"),
    onClick = function()
      ringing = not ringing
      shared.sendCmd("set", "find", ringing and 1 or 0)
      render()
    end,
  })
end

local function header()
  local connected = snap and snap.connected
  local subtitle
  if snap == nil or snap.loading then
    subtitle = tr("status.loading")
  elseif snap.found == false then
    subtitle = tr("status.not_paired")
  elseif not connected then
    subtitle = tr("status.disconnected")
  else
    local parts = { tr("status.connected") }
    if snap.model then
      table.insert(parts, snap.model)
    end
    if snap.firmware then
      table.insert(parts, `v{snap.firmware}`)
    end
    subtitle = table.concat(parts, " · ")
  end
  return ui.row({ gap = 8, align = "center" }, compact({
    ui.row({ width = 38, height = 38, radius = 12, fill = connected and "primary/0.15" or "on_surface/0.08", align = "center", justify = "center" }, {
      ui.glyph({ name = connected and "device-airpods" or "headphones-off", size = 20, color = connected and "primary" or "on_surface/0.5" }),
    }),
    ui.column({ gap = 2, flexGrow = 1 }, {
      ui.label({ text = (snap and snap.name) or tr("title"), fontSize = 16, fontWeight = "bold", maxLines = 1 }),
      ui.label({ text = subtitle, fontSize = 11, color = connected and "primary" or "on_surface/0.6", maxLines = 1 }),
    }),
    connected and findButton() or nil,
    ui.button({ glyph = "settings", variant = "ghost", controlSize = "sm", tooltip = tr("panel.settings"), onClick = function()
      noctalia.openSettings()
    end }),
    ui.button({ glyph = "refresh", variant = "outline", controlSize = "sm", tooltip = tr("panel.refresh"),
      enabled = snap == nil or snap.pending == nil,
      onClick = function()
        shared.sendCmd("refresh")
      end }),
  }))
end

local function errorBanner()
  if not (snap and snap.error) then
    return nil
  end
  return ui.row({ gap = 8, padding = 8, radius = 8, fill = "error/0.12", align = "center" }, {
    ui.glyph({ name = "alert-triangle", size = 16, color = "error" }),
    ui.label({ text = snap.error, fontSize = 11, color = "error", maxLines = 3, flexGrow = 1 }),
  })
end

local function disconnectedState()
  local notPaired = snap and snap.found == false
  return card({
    ui.column({ gap = 6, padding = 12, align = "center" }, {
      ui.glyph({ name = "bluetooth-off", size = 30, color = "on_surface/0.35" }),
      ui.label({ text = notPaired and tr("status.not_paired") or tr("status.disconnected"), fontSize = 13, fontWeight = "bold", color = "on_surface/0.75" }),
      ui.label({ text = notPaired and tr("panel.pair_hint") or tr("panel.connect_hint"), fontSize = 11, color = "on_surface/0.55", textAlign = "center" }),
    }),
  })
end

local function batteryCell(glyph, label, slot, wear)
  local level = shared.level(slot)
  local charging = slot and slot.charging
  local status = wear and tr(`wear.{wear}`) or nil
  return ui.column({ gap = 5, flexGrow = 1, padding = 8, radius = 10, fill = "surface_container_high/0.6" }, compact({
    ui.row({ gap = 5, align = "center" }, {
      ui.glyph({ name = glyph, size = 14, color = "on_surface/0.7" }),
      ui.label({ text = label, fontSize = 11, color = "on_surface/0.7", flexGrow = 1 }),
      charging and ui.glyph({ name = "bolt", size = 12, color = "primary" }) or ui.spacer({ width = 1 }),
    }),
    ui.label({ text = level and `{level}%` or "—", fontSize = 18, fontWeight = "bold", color = level and "on_surface" or "on_surface/0.4" }),
    ui.progress({ progress = (level or 0) / 100, fill = shared.batteryColor(level), track = "on_surface/0.1", height = 4, radius = 2 }),
    status and ui.label({ text = status, fontSize = 10, color = wear == "worn" and "primary" or "on_surface/0.55" }) or nil,
  }))
end

local function batterySection()
  local b = snap.battery or {}
  local w = snap.wear or {}
  return card({
    sectionTitle("battery-2", tr("battery.title")),
    ui.row({ gap = 8 }, {
      batteryCell("device-airpods", tr("side.left"), b.left, w.left),
      batteryCell("device-airpods", tr("side.right"), b.right, w.right),
      batteryCell("device-airpods-case", tr("battery.case"), b.case, nil),
    }),
  }, "battery")
end

local function modeButton(mode)
  local active = snap.mode == mode
  return ui.button({
    key = `modebtn-{mode}`,
    text = tr(`mode.{mode}`),
    variant = active and "primary" or "outline",
    selected = active,
    controlSize = "md",
    fontSize = 13,
    flexGrow = 1,
    enabled = not busy("mode") and not busy("anc-level") and not busy("transparency"),
    onClick = function()
      if not active then
        shared.sendCmd("set", "mode", mode)
      end
    end,
  })
end

local function noiseSection()
  local rows = {
    sectionTitle("ear-scan", tr("noise.title")),
    ui.row({ gap = 6 }, { modeButton("anc"), modeButton("transparency"), modeButton("off") }),
  }
  table.insert(rows, settingRow("adjustments-horizontal", tr("noise.anc_level"), tr("noise.anc_level_hint"),
    select("anc-level", shared.ANC_LEVELS, shared.ANC_LEVEL_KEY, "anc_level", snap.ancLevel, function(v)
      shared.sendCmd("set", "anc-level", v)
    end, not busy("anc-level"))))
  table.insert(rows, settingRow("ear", tr("noise.transparency"), tr("noise.transparency_hint"),
    select("transparency", shared.TRANSPARENCY, shared.TRANSPARENCY_KEY, "transparency", snap.transparency, function(v)
      shared.sendCmd("set", "transparency", v)
    end, not busy("transparency"))))
  return card(rows, "noise")
end


local function tapLabel(code)
  local key = shared.TAP_KEY[code]
  return key and tr(`tap.{key}`) or "—"
end

local function controlsSection()
  local tap = snap.doubleTap
  local rows = {
    sectionTitle("adjustments-horizontal", tr("controls.title")),
    settingRow("adjustments", tr("sound.eq"), nil,
      select("eq", shared.EQ, shared.EQ_KEY, "eq", snap.eq, function(v)
        shared.sendCmd("set", "eq", v)
      end, not busy("eq") and snap.eq ~= nil)),
    settingRow("device-gamepad-2", tr("game.title"), tr("game.hint"),
      toggle("game", snap.game, function(on)
        shared.sendCmd("set", "game", on and 1 or 0)
      end)),
    settingRow("ear-scan", tr("controls.wear_detection"), tr("controls.wear_detection_hint"),
      toggle("wear-detection", snap.wearDetection, function(on)
        shared.sendCmd("set", "wear-detection", on and 1 or 0)
      end)),
    settingRow("hand-click", tr("controls.cycle"), tr("controls.cycle_hint"),
      select("cycle", shared.CYCLE, shared.CYCLE_KEY, "cycle", snap.cycle, function(v)
        shared.sendCmd("set", "cycle", v)
      end, not busy("cycle") and snap.cycle ~= nil)),
  }
  if tap then
    table.insert(rows, settingRow("hand-two-fingers", tr("controls.double_tap"), tr("controls.double_tap_hint"),
      ui.label({ text = `L: {tapLabel(tap.left)} · R: {tapLabel(tap.right)}`, fontSize = 11, color = "on_surface/0.75" })))
  end
  return card(rows, "controls")
end


-- One row: expanding the list made the panel taller than Noctalia lays out,
-- so the per-device status lives in the row's tooltip.
local function devicesSection()
  local list = snap.devices
  if not list or #list == 0 then
    return nil
  end
  local active, lines = 0, {}
  for _, d in list do
    if d.state ~= "disconnected" then
      active += 1
    end
    local dot = d.state == "active" and "●" or (d.state == "connected" and "◐" or "○")
    table.insert(lines, `{dot} {d.name ~= "" and d.name or d.mac} — {tr(`devices.{d.state}`)}`)
  end
  return ui.row({ key = "devices", gap = 6, paddingH = 10, paddingV = 8, radius = 12, align = "center",
    fill = "surface_container/0.55", tooltip = table.concat(lines, "\n") }, {
    ui.glyph({ name = "devices", size = 14, color = "on_surface/0.6" }),
    ui.label({ text = tr("devices.title"), fontSize = 11, fontWeight = "bold", color = "on_surface/0.6", flexGrow = 1 }),
    ui.label({ text = tr("devices.count", { active = active, total = #list }), fontSize = 11, color = "on_surface/0.55" }),
    ui.glyph({ name = "info-circle", size = 14, color = "on_surface/0.45" }),
  })
end

-- ── Render ───────────────────────────────────────────────────────────────────

function render()
  if not isOpen then
    return
  end
  local children = { header() }
  local banner = errorBanner()
  if banner then
    table.insert(children, banner)
  end
  if snap and snap.connected and snap.mode then
    table.insert(children, batterySection())
    table.insert(children, noiseSection())
    table.insert(children, controlsSection())
    local devices = devicesSection()
    if devices then
      table.insert(children, devices)
    end
    panel.render(ui.column({ gap = 8, padding = 12 }, children))
  else
    if not (snap and snap.loading) then
      table.insert(children, disconnectedState())
    end
    panel.render(ui.column({ gap = 10, padding = 14 }, children))
  end
end

noctalia.state.watch("vivo.snapshot", function(encoded)
  snap = shared.decode(encoded)
  render()
end)

function onOpen(_context)
  isOpen = true
  snap = shared.snapshot()
  render()
  shared.sendCmd("refresh")
end

function onClose()
  isOpen = false
  if ringing then
    ringing = false
    shared.sendCmd("set", "find", 0)
  end
end
