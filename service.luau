--!nonstrict
-- vivo TWS service — the [[service]] entry.
--
-- Follows the vivo-tws background service (https://github.com/ex1side/vivo-tws):
-- `vivo-tws watch --follow` prints the earbuds' full state as one JSON line on
-- every change (and `{"serviceDown":true}` while the service is unavailable),
-- which is republished as "vivo.snapshot" for the bar widget and the panel.
-- Changes requested by the widget and the panel arrive as nonce-tagged commands
-- under "vivo.cmd" and are run through the vivo-tws CLI. Low-battery and
-- mode-change notifications come from the service itself.

local snapshot = { ok = true, connected = false, found = false, loading = true }
local lastCmd = nil
local streaming = false

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

local function publish()
  snapshot.updatedAt = noctalia.nowMs()
  noctalia.state.set("vivo.snapshot", noctalia.json.encode(snapshot))
end

local function onLine(line)
  local data = noctalia.json.decode(line)
  if type(data) ~= "table" then
    return
  end
  if data.notInstalled then
    -- retried from update() so installing the service later is picked up
    streaming = false
    snapshot = { ok = true, connected = false, found = false, error = tr("error.not_installed") }
  elseif data.serviceDown then
    snapshot = { ok = true, connected = false, found = snapshot.found, error = tr("error.no_service") }
  else
    data.ok = true
    snapshot = data
  end
  publish()
end

local function startStream()
  if streaming then
    return
  end
  streaming = noctalia.runStream(
    "command -v vivo-tws >/dev/null && exec vivo-tws watch --follow; echo '{\"notInstalled\":true}'",
    onLine
  )
  if not streaming then
    snapshot = { ok = true, connected = false, found = snapshot.found, error = tr("error.no_service") }
    publish()
  end
end

-- Run a vivo-tws CLI command. The new state arrives through the stream; a
-- failure is shown on the current state until the next change replaces it.
local function run(argv)
  local launched = noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      local message = noctalia.string.trim(result.stderr or ""):gsub("^vivo%-tws: ", "")
      if message == "" then
        message = result.timedOut and tr("error.timeout") or tr("error.unknown")
      end
      snapshot.error = message
      noctalia.notifyError(tr("title"), message)
      publish()
    end
  end, 15000)
  if not launched then
    snapshot.error = tr("error.no_service")
    publish()
  end
end

local function setValue(key, value)
  run({ "vivo-tws", "set", key, tostring(value) })
end

local function toggle()
  local argv = { "vivo-tws", "toggle" }
  for mode in string.gmatch(noctalia.getConfig("toggle_modes") or "anc,transparency,off", "[^,]+") do
    table.insert(argv, noctalia.string.trim(mode))
  end
  run(argv)
end

-- The service keeps the state live; a refresh just re-reads it.
local function refresh()
  run({ "vivo-tws", "status", "--json" })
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
  -- the stream restarts itself; this only covers a failed launch
  noctalia.setUpdateInterval(5000)
  startStream()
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
    setValue("mode", event)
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
startStream()
