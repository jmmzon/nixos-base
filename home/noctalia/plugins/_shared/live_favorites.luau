-- Favorites, ratings and remembered speeds of live wallpapers, shared by the
-- live-wallpaper plugin's service and panel (modules/noctalia.nix inlines this
-- at `-- @include live-favorites`).
--
-- The service owns the data (favorites.json in the plugin data dir) and
-- publishes it under noctalia.state "favorites"; the panel and the bar widget
-- only read that and send changes as noctalia.state "favoriteCommand". The table:
--   { version = 1, defaultSpeed = 0.5?, items = { [path] = { favorite = true?,
--     speed = 0.2?, rating = 1..5? } } }
-- A path is "sequoia:" or "shader:<spec>". Entries of shaders that are missing
-- are kept, so they come back with the file.

local LiveFavorites = {}

LiveFavorites.STATE_KEY = "favorites"
LiveFavorites.COMMAND_KEY = "favoriteCommand"
LiveFavorites.VIEW_KEY = "favoriteView" -- asks an open panel for a view: { view, nonce }
LiveFavorites.MAX_RATING = 5
local SPEED_EPSILON = 1e-4 -- settings are stored as 32-bit floats

function LiveFavorites.isShader(path)
  return type(path) == "string" and path:sub(1, 7) == "shader:" and #path > 7
end

function LiveFavorites.isLive(path)
  return LiveFavorites.isShader(path) or path == "sequoia:"
end

function LiveFavorites.sameSpeed(a, b)
  return type(a) == "number" and type(b) == "number" and math.abs(a - b) < SPEED_EPSILON
end

local function validSpeed(value)
  return type(value) == "number" and value == value and value >= 0 and value <= 4
end

function LiveFavorites.validRating(value)
  return type(value) == "number" and value == math.floor(value) and value >= 0 and value <= LiveFavorites.MAX_RATING
end

-- Any decoded JSON, cleaned up: a hand-edited file cannot break the plugin.
function LiveFavorites.normalize(decoded)
  local data = { version = 1, items = {} }
  if type(decoded) ~= "table" then
    return data
  end
  if validSpeed(decoded.defaultSpeed) then
    data.defaultSpeed = decoded.defaultSpeed
  end
  for path, entry in pairs(type(decoded.items) == "table" and decoded.items or {}) do
    if LiveFavorites.isLive(path) and type(entry) == "table" then
      local clean = {}
      if entry.favorite == true then
        clean.favorite = true
        if LiveFavorites.isShader(path) and validSpeed(entry.speed) then
          clean.speed = entry.speed
        end
      end
      if LiveFavorites.validRating(entry.rating) and entry.rating > 0 then
        clean.rating = entry.rating
      end
      if next(clean) ~= nil then
        data.items[path] = clean
      end
    end
  end
  return data
end

local function entryOf(data, path)
  return type(data) == "table" and type(data.items) == "table" and data.items[path] or nil
end

function LiveFavorites.isFavorite(data, path)
  local entry = entryOf(data, path)
  return entry ~= nil and entry.favorite == true
end

function LiveFavorites.rating(data, path)
  local entry = entryOf(data, path)
  return entry ~= nil and entry.rating or 0
end

local function edit(data, path, change)
  local entry = data.items[path] or {}
  change(entry)
  data.items[path] = next(entry) ~= nil and entry or nil
end

-- `speed` is remembered with a new favorite (nil: none until it is tuned).
-- Removing a favorite drops its speed and keeps its rating.
function LiveFavorites.setFavorite(data, path, on, speed)
  if not LiveFavorites.isLive(path) then
    return false
  end
  edit(data, path, function(entry)
    if on then
      entry.favorite = true
      if LiveFavorites.isShader(path) and validSpeed(speed) then
        entry.speed = speed
      end
    else
      entry.favorite = nil
      entry.speed = nil
    end
  end)
  return true
end

-- 0 clears the rating.
function LiveFavorites.setRating(data, path, rating)
  if not LiveFavorites.isLive(path) or not LiveFavorites.validRating(rating) then
    return false
  end
  edit(data, path, function(entry)
    entry.rating = rating > 0 and rating or nil
  end)
  return true
end

-- The speed a shader should run at: its own, or the default one. Nil: leave it.
function LiveFavorites.speedFor(data, path)
  if not LiveFavorites.isShader(path) then
    return nil
  end
  local entry = entryOf(data, path)
  if entry ~= nil and entry.favorite == true and entry.speed ~= nil then
    return entry.speed
  end
  return data.defaultSpeed
end

-- The user set the speed while `path` governed it: remember it there.
function LiveFavorites.recordSpeed(data, path, speed)
  if not LiveFavorites.isShader(path) or not validSpeed(speed) then
    return false
  end
  local entry = entryOf(data, path)
  if entry ~= nil and entry.favorite == true then
    entry.speed = speed
  else
    data.defaultSpeed = speed
  end
  return true
end

-- Noctalia has one speed for every shader, so one output decides: `preferred`
-- when it shows a shader, else the first output that does.
-- `outputs` is { { name, path } }. Returns the path and the output's name.
function LiveFavorites.governing(outputs, preferred)
  local first = nil
  for _, output in ipairs(outputs) do
    if LiveFavorites.isShader(output.path) then
      if output.name == preferred then
        return output.path, output.name
      end
      first = first or output
    end
  end
  if first ~= nil then
    return first.path, first.name
  end
  return nil, nil
end

-- Favorite paths that `available` accepts, in a stable order.
function LiveFavorites.list(data, available)
  local paths = {}
  for path in pairs(data.items) do
    if LiveFavorites.isFavorite(data, path) and (available == nil or available(path)) then
      table.insert(paths, path)
    end
  end
  local function name(path)
    return (path:match("([^/:]+)$") or path):lower()
  end
  table.sort(paths, function(a, b)
    local left, right = name(a), name(b)
    if left ~= right then
      return left < right
    end
    return a < b
  end)
  return paths
end

-- The favorite `step` (1 or -1) away from `current`, wrapping around; from a
-- wallpaper that is no favorite, the first one (the last one backwards).
function LiveFavorites.stepOf(paths, current, step)
  for i, path in ipairs(paths) do
    if path == current then
      return paths[(i - 1 + step) % #paths + 1]
    end
  end
  return step < 0 and paths[#paths] or paths[1]
end

-- A random favorite other than `current` when there is a choice.
function LiveFavorites.randomOf(paths, current, random)
  local choices = {}
  for _, path in ipairs(paths) do
    if path ~= current then
      table.insert(choices, path)
    end
  end
  if #choices == 0 then
    return paths[1]
  end
  return choices[random(1, #choices)]
end

local nonce = 0

-- Sends a value over noctalia.state; the nonce makes a repeated one a new value.
function LiveFavorites.send(key, value)
  nonce += 1
  value.nonce = `{noctalia.nowMs()}-{nonce}`
  noctalia.state.set(key, value)
end

-- Where Noctalia looks for shaders, in its order; also the configured ones.
function LiveFavorites.searchDirs()
  local function xdg(var, fallback)
    local value = noctalia.getenv(var)
    return type(value) == "string" and value ~= "" and value or ((noctalia.getenv("HOME") or "") .. "/" .. fallback)
  end
  local dirs, seen = {}, {}
  local function add(dir)
    if type(dir) == "string" and dir ~= "" and not seen[dir] then
      seen[dir] = true
      table.insert(dirs, dir)
    end
  end
  local configured = noctalia.getSetting("wallpaper.shader.directories")
  if type(configured) == "table" then
    for _, dir in ipairs(configured) do
      add(noctalia.expandPath(dir))
    end
  end
  add(xdg("XDG_DATA_HOME", ".local/share") .. "/noctalia/shaders")
  local dataDirs = noctalia.getenv("XDG_DATA_DIRS")
  if type(dataDirs) ~= "string" or dataDirs == "" then
    dataDirs = "/usr/local/share:/usr/share"
  end
  for entry in dataDirs:gmatch("[^:]+") do
    add(entry .. "/noctalia/shaders")
  end
  return dirs, configured
end
