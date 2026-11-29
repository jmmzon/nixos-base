--!nonstrict
-- @include erebor-modes
-- @include live-favorites
-- IPC for keybinds and scripts:
--   noctalia msg plugin janzon/live-wallpaper:service all <event> [payload]
-- Events: toggle / open (the picker), pause, resume, toggle-pause (shader
-- wallpapers, [wallpaper.shader] paused), set <path> (a live wallpaper on every
-- output, e.g. "set shader:kde/Shaders/1993" or "set sequoia:"); for the
-- favorites: favorite [output] (toggle the current wallpaper's heart), rate <0-5>
-- [output], next-favorite, previous-favorite and random-favorite [output|all].
-- Without an output they act on the focused one. "favorites" opens the picker on
-- them. It also
-- publishes the wallpaper paths for the panel (state key "paths") and applies a
-- value typed into the panel's speed box once typing pauses (state key
-- "speedPending"; the panel has no timers), and erebor-modes' state (state key
-- "ereborModes"): while power-saver holds the animation, resume is refused.

local PANEL = "janzon/live-wallpaper:picker"

-- erebor-modes items that stop the animation (modules/erebor-modes.nix).
local MODE_ITEMS = { "wallpaper-shader", "wallpaper-sequoia", "wallpaper-engine" }

-- The panel cannot poll (panels get no update() ticks), so this publishes the
-- outputs' wallpaper paths for it to watch.
local lastPaths = nil

local function pathsSignature()
  local parts = {}
  for _, output in ipairs(noctalia.outputs() or {}) do
    table.insert(parts, output.name .. "=" .. tostring(noctalia.wallpaperPath(output.name)))
  end
  return table.concat(parts, ";")
end

local function configSet(key, value, done)
  noctalia.runAsync({ "noctalia", "msg", "config-set", key, value }, function(result)
    if type(result) == "table" and result.exitCode ~= 0 then
      noctalia.notifyError(noctalia.tr("title"), noctalia.tr("config_failed") .. ": " .. tostring(result.stderr))
    end
    if done ~= nil then
      done()
    end
  end)
end

-- ── Favorites ──────────────────────────────────────────────────────────────
-- This service is the only writer of favorites.json (see live_favorites.luau).

local SPEED_KEY = "wallpaper.shader.speed"
local SPEED_PENDING_MS = 3000

local data = LiveFavorites.normalize(nil)
local saveBlocked = false -- an unreadable file could not be set aside: never overwrite it
local lastGoverning = nil
local lastSpeed = nil
local speedPendingTarget = nil -- a speed this service set that has not shown up yet
local speedPendingAt = 0

local function favoritesFile()
  return noctalia.pluginDataDir() .. "/favorites.json"
end

local function previousFile()
  return noctalia.pluginDataDir() .. "/previous.json"
end

local function writeJson(file, value)
  noctalia.mkdirAll(noctalia.pluginDataDir())
  local tmp = file .. ".tmp"
  local encoded = noctalia.json.encode(value)
  if type(encoded) ~= "string" or not noctalia.writeFile(tmp, encoded) or not noctalia.renameFile(tmp, file) then
    noctalia.notifyError(noctalia.tr("title"), noctalia.tr("favorites_save_failed"))
  end
end

local function publishFavorites()
  noctalia.state.set(LiveFavorites.STATE_KEY, data)
end

local function saveFavorites()
  publishFavorites()
  if not saveBlocked then
    writeJson(favoritesFile(), data)
  end
end

local function loadFavorites()
  local content = noctalia.readFile(favoritesFile())
  if type(content) == "string" then
    local decoded = noctalia.json.decode(content)
    if type(decoded) == "table" then
      data = LiveFavorites.normalize(decoded)
    else
      saveBlocked = not noctalia.renameFile(favoritesFile(), favoritesFile() .. ".bad")
      noctalia.notifyError(noctalia.tr("title"), noctalia.tr("favorites_unreadable"))
    end
  elseif noctalia.fileExists(favoritesFile()) then
    saveBlocked = true
    noctalia.notifyError(noctalia.tr("title"), noctalia.tr("favorites_unreadable"))
  end
  publishFavorites()
end

local function currentSpeed()
  return tonumber(noctalia.getSetting(SPEED_KEY))
end

local function outputPaths()
  local list = {}
  for _, output in ipairs(noctalia.outputs() or {}) do
    table.insert(list, { name = output.name, path = noctalia.wallpaperPath(output.name) })
  end
  return list
end

local function preferredOutput()
  return noctalia.getConfig("speed_output")
end

local function setSpeed(speed, done)
  speedPendingTarget = speed
  speedPendingAt = noctalia.nowMs()
  configSet(SPEED_KEY, string.format("%.4f", speed), done)
end

-- Follow the governing shader: switching applies its speed, a speed set by the
-- user (the picker, the settings window, a script) is remembered for it.
local function trackSpeed()
  local speed = currentSpeed()
  if speed == nil then
    return
  end
  local governing = LiveFavorites.governing(outputPaths(), preferredOutput())
  if speedPendingTarget ~= nil then
    if LiveFavorites.sameSpeed(speed, speedPendingTarget) then
      speedPendingTarget = nil
      lastSpeed = speed
    elseif noctalia.nowMs() - speedPendingAt < SPEED_PENDING_MS then
      return
    else
      speedPendingTarget = nil -- it never landed: what is set now is not the user's choice
      lastSpeed = speed
    end
  end
  if lastSpeed == nil then -- the first look: adopt, change nothing
    lastSpeed = speed
    lastGoverning = governing
  end
  if data.defaultSpeed == nil then
    data.defaultSpeed = speed
    saveFavorites()
  end
  if governing ~= lastGoverning then
    local outgoing = lastGoverning
    lastGoverning = governing
    if outgoing ~= nil and not LiveFavorites.sameSpeed(speed, lastSpeed) then
      LiveFavorites.recordSpeed(data, outgoing, speed) -- tuned, then switched within one tick
      saveFavorites()
    end
    lastSpeed = speed
    local target = LiveFavorites.speedFor(data, governing)
    if target ~= nil and not LiveFavorites.sameSpeed(target, speed) then
      setSpeed(target)
    end
  elseif not LiveFavorites.sameSpeed(speed, lastSpeed) then
    lastSpeed = speed
    if LiveFavorites.recordSpeed(data, governing, speed) then
      saveFavorites()
    end
  end
end

-- Remember the image wallpapers a live one replaces, for the picker's Stop.
local function rememberImages(connectors)
  local content = noctalia.readFile(previousFile())
  local decoded = type(content) == "string" and noctalia.json.decode(content) or nil
  local previous = type(decoded) == "table" and decoded or {}
  local changed = false
  for _, connector in ipairs(connectors) do
    local current = noctalia.wallpaperPath(connector)
    if type(current) == "string" and current ~= "" and not LiveFavorites.isLive(current) and previous[connector] ~= current then
      previous[connector] = current
      changed = true
    end
  end
  if changed then
    writeJson(previousFile(), previous)
  end
end

-- Show a live wallpaper on `connector` (nil: every output). When it will govern
-- the speed, its speed is set first, so nothing (the greeter sync, say) sees it
-- at the previous one.
local function showWallpaper(path, connector)
  local after, connectors = outputPaths(), {}
  for _, output in ipairs(after) do
    if connector == nil or output.name == connector then
      output.path = path
      table.insert(connectors, output.name)
    end
  end
  rememberImages(connectors)
  local function apply()
    if connector == nil then
      noctalia.setWallpaper(path)
    else
      noctalia.setWallpaper(connector, path)
    end
  end
  trackSpeed() -- settle a speed change made just now on the outgoing shader
  local target = nil
  if LiveFavorites.governing(after, preferredOutput()) == path then
    target = LiveFavorites.speedFor(data, path)
  end
  local speed = currentSpeed()
  if target ~= nil and speed ~= nil and not LiveFavorites.sameSpeed(target, speed) then
    setSpeed(target, apply)
  else
    apply()
  end
end

local function toggleFavorite(path)
  local on = not LiveFavorites.isFavorite(data, path)
  trackSpeed()
  -- Only the governing shader runs at a speed chosen for it.
  local speed = on and path == lastGoverning and currentSpeed() or nil
  if LiveFavorites.setFavorite(data, path, on, speed) then
    saveFavorites()
  end
  return on
end

local function searchShader(spec)
  for _, dir in ipairs((LiveFavorites.searchDirs())) do
    if noctalia.fileExists(dir .. "/" .. spec .. ".frag") then
      return true
    end
  end
  return false
end

local function available(path)
  if path == "sequoia:" then
    return noctalia.getSetting("wallpaper.sequoia.desktop_motion") ~= nil
  end
  return searchShader(path:sub(8))
end

local function ipcError(key)
  noctalia.notifyError(noctalia.tr("title"), noctalia.tr(key))
end

local function toggleWithOsd(path)
  if not LiveFavorites.isLive(path) then
    ipcError("not_live")
    return
  end
  local on = toggleFavorite(path)
  noctalia.osd.show(on and "heart-filled" or "heart", noctalia.tr(on and "favorite_added" or "favorite_removed"))
end

-- `step`: 1 next, -1 previous, 0 random. `connector` nil: every output, going
-- from what `from` shows.
local function stepFavorite(step, connector, from)
  local paths = LiveFavorites.list(data, available)
  if #paths == 0 then
    ipcError("no_favorites")
    return
  end
  local current = noctalia.wallpaperPath(from)
  local path = step == 0 and LiveFavorites.randomOf(paths, current, math.random)
    or LiveFavorites.stepOf(paths, current, step)
  if path == current and connector ~= nil then
    return -- the only favorite, already shown
  end
  showWallpaper(path, connector)
end

-- Commands from the panel and the bar widget: { action, path?, connector?,
-- rating?, step?, nonce }.
noctalia.state.watch(LiveFavorites.COMMAND_KEY, function(_)
  local command = noctalia.state.get(LiveFavorites.COMMAND_KEY)
  if type(command) ~= "table" or EreborModes.holding(MODE_ITEMS) ~= nil then
    return
  end
  local connector = type(command.connector) == "string" and command.connector or nil
  if command.action == "step" and connector ~= nil then
    stepFavorite(command.step == -1 and -1 or 1, connector, connector)
  elseif command.action == "toggle-shown" and connector ~= nil then
    toggleWithOsd(noctalia.wallpaperPath(connector))
  elseif not LiveFavorites.isLive(command.path) then
    return
  elseif command.action == "show" then
    showWallpaper(command.path, connector)
  elseif command.action == "favorite" then
    toggleFavorite(command.path)
  elseif command.action == "rate" and LiveFavorites.setRating(data, command.path, tonumber(command.rating) or -1) then
    saveFavorites()
  end
end)

-- The output an IPC event names, else the focused one, else the first.
local function ipcOutput(name)
  local outputs = noctalia.outputs() or {}
  local wanted = name or noctalia.focusedOutputName()
  for _, output in ipairs(outputs) do
    if output.name == wanted then
      return wanted
    end
  end
  if name ~= nil then
    return nil
  end
  return outputs[1] ~= nil and outputs[1].name or nil
end

local STEPS = { ["next-favorite"] = 1, ["previous-favorite"] = -1, ["random-favorite"] = 0 }

local function onFavoriteIpc(event, payload)
  local words = {}
  for word in tostring(payload or ""):gmatch("%S+") do
    table.insert(words, word)
  end
  local rating = nil
  if event == "rate" then
    rating = tonumber(table.remove(words, 1) or "")
    if rating == nil or not LiveFavorites.validRating(rating) then
      ipcError("rate_usage")
      return
    end
  end
  local all = words[1] == "all" and STEPS[event] ~= nil
  local connector = ipcOutput(not all and words[1] or nil)
  if connector == nil then
    ipcError("no_output")
    return
  end
  local current = noctalia.wallpaperPath(connector)
  if event == "favorite" then
    toggleWithOsd(current)
  elseif STEPS[event] ~= nil then
    stepFavorite(STEPS[event], not all and connector or nil, connector)
  elseif not LiveFavorites.isLive(current) then
    ipcError("not_live")
  elseif LiveFavorites.setRating(data, current, rating) then
    saveFavorites()
    noctalia.osd.show(rating > 0 and "star-filled" or "star", `{rating} / {LiveFavorites.MAX_RATING}`)
  end
end

loadFavorites()

-- The panel's speed box: apply a typed value once it has not changed for a moment.
local SPEED_SETTLE_MS = 700

local function applyPendingSpeed()
  local pending = noctalia.state.get("speedPending")
  if type(pending) ~= "table" or type(pending.at) ~= "number" then
    return
  end
  if noctalia.nowMs() - pending.at < SPEED_SETTLE_MS then
    return
  end
  noctalia.state.set("speedPending", nil)
  local value = tonumber((tostring(pending.text or ""):gsub(",", "."):gsub("[x×%s]", "")))
  if value == nil or type(pending.key) ~= "string" then
    return
  end
  value = math.max(tonumber(pending.min) or 0, math.min(tonumber(pending.max) or 4, value))
  configSet(pending.key, string.format("%.4f", value))
end

function update()
  applyPendingSpeed()
  EreborModes.poll()
  trackSpeed()
  local signature = pathsSignature()
  if signature ~= lastPaths then
    lastPaths = signature
    noctalia.state.set("paths", signature)
  end
end

-- Without this, a change to a setting read here (the speed) would reload the
-- service and lose the tracking above, and a wallpaper waiting for its speed.
function onConfigChanged()
  trackSpeed()
end

noctalia.setUpdateInterval(500)

local FAVORITE_EVENTS = { favorite = true, rate = true, ["next-favorite"] = true, ["previous-favorite"] = true, ["random-favorite"] = true }

function onIpc(event, payload)
  if event == "toggle" or event == "open" then
    noctalia.togglePanel(PANEL)
  elseif event == "favorites" then
    -- panel-open, not a toggle: an open picker switches its view instead of closing.
    LiveFavorites.send(LiveFavorites.VIEW_KEY, { view = "favorites" })
    noctalia.runAsync({ "noctalia", "msg", "panel-open", PANEL })
  elseif (event == "resume" or event == "toggle-pause" or FAVORITE_EVENTS[event]) and EreborModes.holding(MODE_ITEMS) ~= nil then
    -- A mode (power-saver) holds the animation; leaving it resumes it.
    noctalia.notifyError(noctalia.tr("title"), noctalia.tr("held_by_mode"))
  elseif event == "pause" then
    configSet("wallpaper.shader.paused", "true")
  elseif event == "resume" then
    configSet("wallpaper.shader.paused", "false")
  elseif event == "toggle-pause" then
    configSet("wallpaper.shader.paused", noctalia.getSetting("wallpaper.shader.paused") == true and "false" or "true")
  elseif FAVORITE_EVENTS[event] then
    onFavoriteIpc(event, payload)
  elseif event == "set" then
    local path = tostring(payload or ""):match("^%s*(%S+)")
    if LiveFavorites.isLive(path) then
      showWallpaper(path, nil)
    else
      noctalia.log("set: expected a shader: or sequoia: path, got '" .. tostring(payload) .. "'")
    end
  end
end
