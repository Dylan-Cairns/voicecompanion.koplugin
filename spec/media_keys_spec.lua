local MediaKeys = require("voicecompanion/features/media_keys")

-- A stand-in for the `android` module: one plain table holding the lib
-- functions the hook uses, recording every finishEvent call.
local function fake_android()
    local calls = {}
    local lib = {}
    function lib.AInputQueue_finishEvent(queue, event, handled)
        table.insert(calls, { queue = queue, event = event, handled = handled })
    end
    function lib.AInputEvent_getType(event) return event.type end
    function lib.AKeyEvent_getKeyCode(event) return event.code end
    function lib.AKeyEvent_getAction(event) return event.action end
    return { lib = lib }, calls, lib
end

local function key_event(code, action)
    return { type = 1, code = code, action = action }
end

local function press(android, code)
    android.lib.AInputQueue_finishEvent("queue", key_event(code, 0), 0)
    android.lib.AInputQueue_finishEvent("queue", key_event(code, 1), 0)
end

--- Install the hook on a fake android module, run fn, always uninstall.
local function with_hook(handler, fn)
    local android, calls = fake_android()
    local uninstall = assert(MediaKeys.install(handler, android))
    local ok, err = pcall(fn, android, calls)
    uninstall()
    if not ok then error(err, 0) end
    return calls
end

describe("MediaKeys", function()
    it("consumes DOWN and UP of a press the handler used", function()
        local seen = {}
        local calls = with_hook(function(code)
            table.insert(seen, code)
            return true
        end, function(android)
            press(android, 85)
        end)
        assert_eq(#calls, 2)
        assert_eq(calls[1].handled, 1, "DOWN")
        assert_eq(calls[2].handled, 1, "UP")
        assert_eq(seen, { 85 }, "handler runs once per press")
    end)

    it("consumes every media key code Voice Companion knows", function()
        for _, code in ipairs({ 79, 85, 126, 127 }) do
            local calls = with_hook(function() return true end, function(android)
                press(android, code)
            end)
            assert_eq(calls[1].handled, 1, "DOWN " .. code)
            assert_eq(calls[2].handled, 1, "UP " .. code)
        end
    end)

    it("passes the press through when the handler declines", function()
        local calls = with_hook(function() return false end, function(android)
            press(android, 85)
        end)
        assert_eq(calls[1].handled, 0, "DOWN")
        assert_eq(calls[2].handled, 0, "UP")
    end)

    it("forwards the queue and event untouched", function()
        local event = key_event(85, 0)
        local calls = with_hook(function() return true end, function(android)
            android.lib.AInputQueue_finishEvent("the queue", event, 0)
        end)
        assert_eq(calls[1].queue, "the queue")
        assert_eq(calls[1].event, event)
    end)

    it("leaves other keys and touch events alone", function()
        local seen = 0
        local calls = with_hook(function()
            seen = seen + 1
            return true
        end, function(android)
            android.lib.AInputQueue_finishEvent("queue", key_event(25, 0), 0)  -- volume up
            android.lib.AInputQueue_finishEvent("queue", { type = 2 }, 0)      -- motion
        end)
        assert_eq(seen, 0)
        assert_eq(calls[1].handled, 0)
        assert_eq(calls[2].handled, 0)
    end)

    it("leaves events KOReader already handled alone", function()
        local seen = 0
        local calls = with_hook(function()
            seen = seen + 1
            return true
        end, function(android)
            android.lib.AInputQueue_finishEvent("queue", key_event(85, 0), 1)
        end)
        assert_eq(seen, 0)
        assert_eq(calls[1].handled, 1)
    end)

    it("consumes the UP even when the handler stops acting", function()
        local first = true
        local calls = with_hook(function()
            if first then
                first = false
                return true
            end
            return false
        end, function(android)
            android.lib.AInputQueue_finishEvent("queue", key_event(85, 0), 0)
            android.lib.AInputQueue_finishEvent("queue", key_event(85, 1), 0)
        end)
        assert_eq(calls[1].handled, 1, "DOWN")
        assert_eq(calls[2].handled, 1, "UP")
    end)

    it("answers repeated DOWNs without calling the handler again", function()
        local seen = 0
        local calls = with_hook(function()
            seen = seen + 1
            return true
        end, function(android)
            android.lib.AInputQueue_finishEvent("queue", key_event(85, 0), 0)
            android.lib.AInputQueue_finishEvent("queue", key_event(85, 0), 0)
            android.lib.AInputQueue_finishEvent("queue", key_event(85, 1), 0)
        end)
        assert_eq(seen, 1)
        assert_eq(calls[1].handled, 1)
        assert_eq(calls[2].handled, 1)
        assert_eq(calls[3].handled, 1)
    end)

    it("keeps input working when the handler fails", function()
        local calls = with_hook(function()
            error("handler blew up")
        end, function(android)
            press(android, 85)
        end)
        assert_eq(#calls, 2, "events still reach Android")
        assert_eq(calls[1].handled, 0)
        assert_eq(calls[2].handled, 0)
    end)

    it("restores the original library on uninstall", function()
        local android, calls, lib = fake_android()
        local uninstall = assert(MediaKeys.install(function() return true end, android))
        assert_true(android.lib ~= lib, "a proxy is in place")
        uninstall()
        assert_true(android.lib == lib, "the original library is back")
        android.lib.AInputQueue_finishEvent("queue", key_event(85, 0), 0)
        assert_eq(calls[1].handled, 0)
    end)
end)
