--!nonstrict
-- vivo TWS bar widget — the [[widget]] entry.
--
-- A glyph for the current noise mode (ANC / transparency / normal) and,
-- optionally, the lowest earbud battery. Left click opens the panel, right
-- click cycles the noise modes chosen in the plugin settings, scrolling steps
-- through them too.

local shared = require("./shared.luau")

local snap = nil

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

local function batteryText(slot)
  local level = shared.level(slot)
  if level == nil then
    return "—"
  end
  return `{level}%` .. (slot.charging and " ⚡" or "")
end

local function render()
  local connected = snap ~= nil and snap.connected == true
  local hidden = not connected and noctalia.getConfig("hide_when_disconnected") == true
  barWidget.setVisible(not hidden)
  if hidden then
    return
  end

  local glyph, color = "headphones-off", "on_surface/0.45"
  if connected and snap.mode then
    glyph = shared.MODE_GLYPH[snap.mode] or "headphones"
    color = shared.MODE_COLOR[snap.mode] or "on_surface"
  elseif connected then
    glyph, color = "headphones", "on_surface"
  end
  if snap and snap.pending then
    color = "on_surface/0.6"
  end

  local children = { ui.glyph({ name = glyph, color = color }) }
  local level = connected and shared.minBattery(snap) or nil
  if level and noctalia.getConfig("show_battery") ~= false then
    table.insert(children, ui.label({
      text = `{level}%`,
      color = level <= 15 and "error" or "on_surface",
    }))
  end
  local container = barWidget.isVertical() and ui.column or ui.row
  barWidget.render(container({ gap = 4, align = "center" }, children))

  local rows = {}
  local name = (snap and snap.name) or tr("title")
  if not connected then
    table.insert(rows, { key = name, value = snap and snap.found == false and tr("status.not_paired") or tr("status.disconnected") })
  else
    table.insert(rows, { key = name, value = shared.modeLabel(snap) })
    if snap.battery then
      table.insert(rows, {
        key = tr("battery.title"),
        value = `L {batteryText(snap.battery.left)}  ·  R {batteryText(snap.battery.right)}  ·  {tr("battery.case")} {batteryText(snap.battery.case)}`,
      })
    end
    if snap.game then
      table.insert(rows, { key = tr("game.title"), value = tr("common.on") })
    end
    if snap.error then
      table.insert(rows, { key = tr("error.title"), value = snap.error })
    end
    table.insert(rows, { key = tr("tooltip.right_click"), value = tr("tooltip.toggle") })
  end
  barWidget.setTooltip(rows)
end

noctalia.state.watch("vivo.snapshot", function(encoded)
  snap = shared.decode(encoded)
  render()
end)

function update()
  noctalia.setUpdateInterval(10000)
  if snap == nil then
    snap = shared.snapshot()
  end
  render()
end

function onConfigChanged()
  render()
end

function onClick()
  noctalia.togglePanel("ex1side/vivo-tws:panel")
end

function onRightClick()
  if snap and snap.connected then
    shared.sendCmd("toggle")
  end
end

function onScroll(_axis, steps, startsGesture)
  if not (snap and snap.connected and snap.mode) or not startsGesture then
    return
  end
  local idx = table.find(shared.MODES, snap.mode) or 1
  idx = ((idx - 1 + (steps > 0 and 1 or -1)) % #shared.MODES) + 1
  shared.sendCmd("set", "mode", shared.MODES[idx])
end
