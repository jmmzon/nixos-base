--!nonstrict
-- @include erebor-modes
-- Ambilight (my.ambilight, WLED + HyperHDR): a click switches the LEDs with
-- ambilight-toggle, the same steps as the dashboard's buttons; scrolling changes
-- the brightness (5-100 %, shown beside the glyph; ignored while off). The glyph is lit
-- when on and dimmed when off. Hidden while WLED does not answer or the
-- command is missing (machines without ambilight). The tooltip says when
-- power-saver (erebor-modes, state from the modes service) has dimmed it.

local CMD = "ambilight-toggle"
local state = nil -- "on", "off" or nil (unknown)
local busy = false
local STEP = 5 -- percent per wheel notch
local level = nil -- brightness in percent, nil until known
local pending = 0 -- percent scrolled and not sent yet
local sending = false

local function render()
  barWidget.setVisible(state ~= nil)
  barWidget.setGlyph("bulb")
  barWidget.setText(state == "on" and level ~= nil and (level .. "%") or "")
  local dimmed = EreborModes.holding({ "ambilight" })
  local note = dimmed ~= nil and ("\nDimmed by " .. dimmed.label .. " until you leave it") or ""
  if state == "on" then
    barWidget.setGlyphColor("primary")
    local now = level ~= nil and (" at " .. level .. "%") or ""
    barWidget.setTooltip("Ambilight on" .. now .. " — click to turn off, scroll to dim" .. note)
  else
    barWidget.setGlyphColor("on_surface_variant")
    barWidget.setTooltip("Ambilight off — click to turn on" .. note)
  end
end

local function poll()
  noctalia.runAsync({ CMD, "status" }, function(result)
    if type(result) ~= "table" or result.exitCode ~= 0 then
      state = nil
    else
      local out = noctalia.string.trim(tostring(result.stdout))
      state = (out == "on" or out == "off") and out or nil
    end
    render()
  end)
end

local function readLevel(result)
  if type(result) ~= "table" or result.exitCode ~= 0 then
    return nil
  end
  return tonumber(noctalia.string.trim(tostring(result.stdout)))
end

local function pollLevel()
  noctalia.runAsync({ CMD, "brightness" }, function(result)
    if not sending then
      level = readLevel(result) or level
      render()
    end
  end)
end

-- One command at a time; notches scrolled meanwhile go out together in the next.
local function sendScroll()
  if sending or pending == 0 then
    return
  end
  sending = true
  local delta = pending
  pending = 0
  noctalia.runAsync({ CMD, "brightness", (delta > 0 and "+" or "-") .. math.min(math.abs(delta), 100) }, function(result)
    sending = false
    local new = readLevel(result)
    if new == nil then
      pending = 0 -- HyperHDR does not answer; the poll hides or dims the button
      poll()
      return
    end
    level = new
    noctalia.osd.show("bulb", level .. "%", { progress = level / 100 })
    render()
    sendScroll()
  end)
end

function onScroll(axis, steps, _startsGesture)
  if axis ~= "vertical" or state ~= "on" or busy then
    return
  end
  pending = pending - math.floor(steps) * STEP -- positive steps scroll down
  sendScroll()
end

-- Polls so the glyph and the level follow the dashboard and the command too.
local ticks = 0
function update()
  ticks = ticks + 1
  if ticks >= 12 and not busy then -- update() runs every 250 ms: poll every 3 s
    ticks = 0
    poll()
    pollLevel()
  end
end

function onClick()
  if busy then
    return
  end
  busy = true
  -- Show the new state at once; the poll after the command confirms it.
  if state ~= nil then
    state = state == "on" and "off" or "on"
    render()
  end
  noctalia.runAsync({ CMD, "toggle" }, function(result)
    busy = false
    if type(result) == "table" and result.exitCode ~= 0 then
      noctalia.notifyError("Ambilight", "ambilight-toggle failed: " .. tostring(result.stderr))
    end
    poll()
  end)
end

render()
poll()
pollLevel()
