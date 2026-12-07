--!nonstrict
-- Helpers shared by the bar widget and the panel (loaded with require).

local shared = {}

shared.MODES = { "anc", "transparency", "off" }

shared.MODE_GLYPH = {
  anc = "ear-off",
  transparency = "ear",
  off = "headphones",
}

shared.MODE_COLOR = {
  anc = "primary",
  transparency = "tertiary",
  off = "on_surface",
}

-- Values the earbuds use, in display order.
shared.ANC_LEVELS = { 3, 1, 0, 2, 5, 6, 7 }
shared.ANC_LEVEL_KEY = { [3] = "adaptive", [1] = "mild", [0] = "standard", [2] = "deep", [5] = "plane", [6] = "metro", [7] = "bus" }
shared.TRANSPARENCY = { 1, 2 }
shared.TRANSPARENCY_KEY = { [1] = "standard", [2] = "voice" }
shared.EQ = { 0, 1, 2, 3, 5 }
shared.EQ_KEY = { [0] = "standard", [1] = "vocal", [2] = "bass", [3] = "treble", [5] = "audiobook" }
shared.CYCLE = { 11, 10, 8, 9 }
shared.CYCLE_KEY = { [11] = "all", [10] = "anc_transparency", [8] = "anc_off", [9] = "transparency_off" }
shared.TAP_KEY = { [0] = "assistant", [1] = "play_pause", [2] = "previous", [3] = "next", [5] = "translate", [6] = "none" }

-- Commands carry a nonce so the service runs each one exactly once (every
-- entry is its own VM, so a per-entry counter could collide).
function shared.sendCmd(action, key, value)
  local cmd = {
    n = `{noctalia.nowMs()}-{math.random(1, 1000000000)}`,
    action = action,
    key = key,
    value = value ~= nil and tostring(value) or nil,
  }
  noctalia.state.set("vivo.cmd", noctalia.json.encode(cmd))
end

function shared.decode(encoded)
  if type(encoded) ~= "string" or encoded == "" then
    return nil
  end
  local value = noctalia.json.decode(encoded)
  return value
end

function shared.snapshot()
  return shared.decode(noctalia.state.get("vivo.snapshot"))
end

function shared.level(slot)
  if type(slot) == "table" and type(slot.level) == "number" then
    return slot.level
  end
  return nil
end

-- Lowest earbud battery, ignoring earbuds whose level is unknown.
function shared.minBattery(snap)
  local battery = snap and snap.battery
  if not battery then
    return nil
  end
  local l, r = shared.level(battery.left), shared.level(battery.right)
  if l and r then
    return math.min(l, r)
  end
  return l or r
end

function shared.batteryGlyph(level, charging)
  if charging then
    return "battery-charging"
  end
  if level == nil then
    return "battery"
  end
  if level >= 85 then
    return "battery-4"
  elseif level >= 60 then
    return "battery-3"
  elseif level >= 35 then
    return "battery-2"
  elseif level >= 10 then
    return "battery-1"
  end
  return "battery"
end

function shared.batteryColor(level)
  if level == nil then
    return "on_surface/0.5"
  elseif level <= 15 then
    return "error"
  elseif level <= 30 then
    return "tertiary"
  end
  return "primary"
end

-- 0-based index of value in list, for ui.select.
function shared.indexOf(list, value)
  for i, v in list do
    if v == value then
      return i - 1
    end
  end
  return -1
end

function shared.modeLabel(snap)
  if not snap or not snap.mode then
    return noctalia.tr("mode.unknown")
  end
  local label = noctalia.tr(`mode.{snap.mode}`)
  if snap.mode == "anc" and shared.ANC_LEVEL_KEY[snap.ancLevel] then
    label ..= ` · {noctalia.tr(`anc_level.{shared.ANC_LEVEL_KEY[snap.ancLevel]}`)}`
  elseif snap.mode == "transparency" and shared.TRANSPARENCY_KEY[snap.transparency] then
    label ..= ` · {noctalia.tr(`transparency.{shared.TRANSPARENCY_KEY[snap.transparency]}`)}`
  end
  return label
end

return shared
