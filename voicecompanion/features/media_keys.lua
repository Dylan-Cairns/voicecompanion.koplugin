--[[--
Bluetooth and headset media buttons (Android).

KOReader's Android input layer deliberately hands media keys back to the
system instead of turning them into plugin events, so a plugin never sees
them and play/pause on earbuds does nothing while KOReader is in front.
Every Android input event still leaves the app through one call,
`AInputQueue_finishEvent(queue, event, handled)`; this module puts a small
table in front of libandroid and looks at key events there.

A media key is marked handled only when Voice Companion actually acted on
it.  Everything else passes through untouched, so other apps keep their
buttons.
--]]

local logger = require("logger")

local MediaKeys = {}

-- Play/pause (85), headset hook (79), play (126) and pause (127).
MediaKeys.CODES = { [79] = true, [85] = true, [126] = true, [127] = true }

local KEY_EVENT = 1
local ACTION_DOWN, ACTION_UP = 0, 1

local installed = false

--- Build the replacement for `lib.AInputQueue_finishEvent`.
-- `handler(code)` returns true when the button did something.
-- @return function(queue, event, handled)
function MediaKeys.wrapper(lib, handler)
    local finish = lib.AInputQueue_finishEvent
    local consumed_down = {}   -- key codes whose DOWN press we consumed

    local function should_consume(event)
        if lib.AInputEvent_getType(event) ~= KEY_EVENT then return false end
        local code = lib.AKeyEvent_getKeyCode(event)
        if not MediaKeys.CODES[code] then return false end
        local action = lib.AKeyEvent_getAction(event)
        if action == ACTION_DOWN then
            -- Repeats while held get the same answer as the first press.
            if consumed_down[code] then return true end
            if handler(code) then
                consumed_down[code] = true
                return true
            end
            return false
        elseif action == ACTION_UP then
            -- Android expects the UP of a consumed DOWN to be consumed too.
            if consumed_down[code] then
                consumed_down[code] = nil
                return true
            end
            return false
        end
        return false
    end

    return function(queue, event, handled)
        -- Events KOReader already used (page turns, volume keys…) stay as
        -- they are: only keys it dropped need a second look.
        if handled ~= 1 then
            local ok, consume = pcall(should_consume, event)
            if not ok then
                logger.warn("VoiceCompanion: media key check failed:", consume)
            elseif consume then
                handled = 1
            end
        end
        return finish(queue, event, handled)
    end
end

--- Hook media keys.
-- @param handler function(code) -> boolean: true when the key was used
-- @param android table|nil: the `android` module (tests pass a fake one)
-- @return function|nil uninstall, or nil when Android input is not available
function MediaKeys.install(handler, android)
    if installed then return function() end end
    if not android then
        local ok, module = pcall(require, "android")
        if not ok then return nil end
        android = module
    end
    local lib = android and android.lib
    if not lib or not lib.AInputQueue_finishEvent
        or not lib.AInputEvent_getType
        or not lib.AKeyEvent_getKeyCode
        or not lib.AKeyEvent_getAction then
        return nil
    end

    local wrapper = MediaKeys.wrapper(lib, handler)
    local proxy = setmetatable({ AInputQueue_finishEvent = wrapper }, { __index = lib })
    android.lib = proxy
    installed = true

    return function()
        if android.lib == proxy then android.lib = lib end
        installed = false
    end
end

return MediaKeys
