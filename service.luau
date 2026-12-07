--!nonstrict
-- vivo TWS service — the [[service]] entry.
--
-- Polls the earbuds through the bundled helper (vivo_tws.py) and publishes a
-- JSON snapshot under "vivo.snapshot". Changes requested by the widget and the
-- panel arrive as nonce-tagged commands under "vivo.cmd"; they are queued and
-- run one at a time, because the earbuds accept a single RFCOMM client.

local helper = nil
local queue = {}
local running = false
local snapshot = { ok = true, connected = false, found = false, loading = true }
local lastCmd = nil
local lowWarned = {}
local lastMode = nil

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

local function helperPath()
  if helper == nil then
    local dir = noctalia.pluginDir()
    if dir then
      helper = dir .. "/vivo_tws.py"
    end
  end
  return helper
end

local function publish()
  snapshot.pending = nil
  for _, job in queue do
    if job.label then
      snapshot.pending = job.label
    end
  end
  if running and running ~= true and running.label then
    snapshot.pending = running.label
  end
  snapshot.updatedAt = noctalia.nowMs()
  noctalia.state.set("vivo.snapshot", noctalia.json.encode(snapshot))
end

local function checkBattery(snap)
  local threshold = tonumber(noctalia.getConfig("low_battery")) or 0
  if threshold <= 0 or not snap.battery then
    return
  end
  for _, side in { "left", "right" } do
    local slot = snap.battery[side]
    local level = slot and slot.level
    if type(level) == "number" and not slot.charging then
      if level <= threshold and not lowWarned[side] then
        lowWarned[side] = true
        noctalia.notify(tr("title"), tr("notify.low_battery", { side = tr(`side.{side}`), level = level }))
      elseif level > threshold + 5 then
        lowWarned[side] = nil
      end
    end
  end
end

local function applyResult(result, job)
  local data = nil
  if result.stdout and result.stdout ~= "" then
    data = noctalia.json.decode(result.stdout)
  end
  if type(data) ~= "table" then
    data = { ok = false, error = result.timedOut and tr("error.timeout") or noctalia.string.trim(result.stderr or "") }
  end

  if data.ok then
    snapshot = data
    snapshot.error = nil
    if data.connected then
      checkBattery(data)
      if job.label and noctalia.getConfig("notify_mode") and data.mode and data.mode ~= lastMode then
        noctalia.notify(tr("title"), tr("notify.mode", { mode = tr(`mode.{data.mode}`) }))
      end
      lastMode = data.mode
    else
      lowWarned = {}
    end
  else
    -- keep the last good values on screen, flagged with the error
    snapshot.error = data.error ~= "" and data.error or tr("error.unknown")
    snapshot.loading = nil
    if job.label then
      noctalia.notifyError(tr("title"), snapshot.error)
    end
  end
end

local function pump()
  if running or #queue == 0 then
    return
  end
  local path = helperPath()
  if not path then
    snapshot = { ok = false, error = "plugin directory not found" }
    publish()
    return
  end
  local job = table.remove(queue, 1)
  running = job
  publish()

  local argv = { "python3", path, "json" }
  for _, a in job.args do
    table.insert(argv, a)
  end
  local mac = noctalia.string.trim(noctalia.getConfig("mac") or "")
  if mac ~= "" then
    -- pass the MAC through the environment without involving a shell string
    argv = { "env", `VIVO_MAC={mac}`, table.unpack(argv) }
  end

  local launched = noctalia.runAsync(argv, function(result)
    applyResult(result, job)
    running = false
    publish()
    pump()
  end, 25000)
  if not launched then
    running = false
    snapshot.error = tr("error.no_python")
    publish()
  end
end

local function enqueue(args, label)
  -- a status poll is redundant while anything else is queued (every command
  -- returns the full status anyway)
  if label == nil then
    if running or #queue > 0 then
      return
    end
  end
  table.insert(queue, { args = args, label = label })
  pump()
end

local function refresh()
  enqueue({ "status" }, nil)
end

local function setValue(key, value, label)
  enqueue({ "set", key, tostring(value) }, label or key)
end

local function toggle()
  enqueue({ "toggle", noctalia.getConfig("toggle_modes") or "anc,transparency,off" }, "mode")
end

local function runCommand(cmd)
  if cmd.action == "refresh" then
    refresh()
  elseif cmd.action == "toggle" then
    toggle()
  elseif cmd.action == "set" and cmd.key and cmd.value then
    setValue(cmd.key, cmd.value)
  end
end

noctalia.state.watch("vivo.cmd", function(encoded)
  if type(encoded) ~= "string" then
    return
  end
  local cmd = noctalia.json.decode(encoded)
  if type(cmd) ~= "table" or cmd.n == nil or cmd.n == lastCmd then
    return
  end
  lastCmd = cmd.n
  runCommand(cmd)
end)

-- ── Lifecycle ────────────────────────────────────────────────────────────────

function update()
  local seconds = math.clamp(tonumber(noctalia.getConfig("poll_interval")) or 30, 5, 600)
  noctalia.setUpdateInterval(seconds * 1000)
  refresh()
end

function onConfigChanged()
  refresh()
end

function onResume()
  refresh()
end

-- noctalia msg plugin ex1side/vivo-tws:service all <event> [payload]
--   refresh | toggle | anc | transparency | off
--   set "<key> <value>"   e.g. set "eq bass", set "anc-level deep", set "game on"
function onIpc(event, payload)
  if event == "refresh" then
    refresh()
  elseif event == "toggle" then
    toggle()
  elseif event == "anc" or event == "transparency" or event == "off" then
    setValue("mode", event, "mode")
  elseif event == "set" then
    local key, value = noctalia.string.trim(payload or ""):match("^(%S+)%s+(%S+)$")
    if key then
      setValue(key, value)
    else
      noctalia.log("set expects '<key> <value>'")
    end
  else
    noctalia.log(`unknown IPC event '{event}'`)
  end
end

publish()
