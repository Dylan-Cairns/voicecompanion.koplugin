-- The real JNI module loads LuaJIT's `ffi`; this spec replaces it with a
-- fake, so a stub is enough where LuaJIT is not available (local Lua 5.3).
if not pcall(require, "ffi") then
    package.loaded.ffi = { new = function() return {} end }
end

local MediaSession = require("voicecompanion/features/media_session")
local Stubs = require("spec/stubs")

-- A stand-in for voicecompanion/jni: records every call and returns the
-- objects the bridge code expects from each method.
local function fakeJNI()
    local calls = {}
    local J = {}
    function J:activity() return "activity" end
    function J:call(obj, name, sig, ...)
        table.insert(calls, { "call", obj, name, sig, ... })
        if name == "getCodeCacheDir" then return "cachedir" end
        if name == "getAbsolutePath" then return "cachepath" end
        if name == "getClassLoader" then return "parent" end
        if name == "loadClass" then return "clazz" end
        return nil
    end
    function J:new(class, sig, ...)
        table.insert(calls, { "new", class, sig, ... })
        return "loader"
    end
    function J:global(obj)
        table.insert(calls, { "global", obj })
        return "g:" .. obj
    end
    function J:deleteGlobal(obj)
        table.insert(calls, { "deleteGlobal", obj })
    end
    function J:callStaticOn(clazz, name, sig, ...)
        table.insert(calls, { "static", clazz, name, sig, ... })
    end
    return {
        run = function(fn)
            local ok, err = pcall(fn, J)
            if not ok then return false, tostring(err) end
            return true
        end,
    }, calls
end

local function newClock()
    local queue = {}
    return {
        scheduleIn = function(_, _, fn) table.insert(queue, fn) end,
        runNext = function()
            local fn = table.remove(queue, 1)
            if fn then fn() end
            return fn ~= nil
        end,
        size = function() return #queue end,
    }
end

local function makeDex()
    local path = Stubs.TMP .. "/classes.dex"
    local f = assert(io.open(path, "wb"))
    f:write("dex\n035\0")
    f:close()
    return path
end

--- Build a bridge with fake dependencies; returns bridge, calls, clock.
local function bridge(handler, opts)
    local jni, calls = fakeJNI()
    local clock = newClock()
    opts = opts or {}
    opts.jni = opts.jni or jni
    opts.uimanager = opts.uimanager or clock
    opts.dex_path = opts.dex_path or makeDex()
    opts.event_path = opts.event_path or (Stubs.TMP .. "/media-events")
    return MediaSession:new(handler or function() end, opts), calls, clock
end

local function findCall(calls, kind, name)
    for _, c in ipairs(calls) do
        if c[1] == kind and (name == nil or c[3] == name) then return c end
    end
end

describe("MediaSession", function()
    it("loads the dex bridge and starts one session", function()
        local ms, calls, clock = bridge()
        local ok, err = ms:open()
        assert_true(ok, err)
        assert_true(ms.active)

        local loader = findCall(calls, "new", nil)
        assert_eq(loader[2], "dalvik/system/DexClassLoader")

        local start = findCall(calls, "static", "start")
        assert_true(start, "start called")
        assert_eq(start[4], "(Landroid/content/Context;Ljava/lang/String;)V")
        assert_eq(start[5], "activity")
        assert_eq(start[6], ms.event_path)
        assert_eq(clock:size(), 1, "one poll scheduled")
    end)

    it("keeps one session when opened again", function()
        local ms, calls, clock = bridge()
        assert_true(ms:open())
        local before = #calls
        assert_true(ms:open())
        assert_eq(#calls, before, "no second load")
        assert_eq(clock:size(), 1, "no second poll")
    end)

    it("reports a missing dex instead of throwing", function()
        local ms = bridge(nil, { dex_path = Stubs.TMP .. "/absent.dex" })
        local ok, err = ms:open()
        assert_eq(ok, false)
        assert_match(err, "classes%.dex")
        assert_true(not ms.active)
    end)

    it("reports a JNI failure and keeps no references", function()
        local ms = MediaSession:new(function() end, {
            jni = { run = function() return false, "boom" end },
            uimanager = newClock(),
            dex_path = makeDex(),
            event_path = Stubs.TMP .. "/media-events",
        })
        local ok, err = ms:open()
        assert_eq(ok, false)
        assert_eq(err, "boom")
        assert_nil(ms._clazz)
        assert_nil(ms._loader)
    end)

    it("forwards the playing state", function()
        local ms, calls = bridge()
        assert_true(ms:open())
        ms:setPlaying(false)
        local call = findCall(calls, "static", "setPlaying")
        assert_eq(call[4], "(Z)V")
        assert_eq(call[5], false)
    end)

    it("stops the session and releases both references", function()
        local ms, calls = bridge()
        assert_true(ms:open())
        ms:close()
        assert_eq(ms.active, false)
        assert_nil(ms._clazz)
        assert_nil(ms._loader)

        assert_true(findCall(calls, "static", "stop"), "stop called")
        local deleted = {}
        for _, c in ipairs(calls) do
            if c[1] == "deleteGlobal" then table.insert(deleted, c[2]) end
        end
        assert_eq(deleted, { "g:clazz", "g:loader" })
    end)

    it("can close before opening", function()
        local ms = bridge()
        assert_true(pcall(ms.close, ms))
        assert_eq(ms.active, false)
    end)

    it("turns file words into handler calls and removes the file", function()
        local seen = {}
        local ms = bridge(function(word) table.insert(seen, word) end)
        assert_true(ms:open())
        local f = assert(io.open(ms.event_path, "w"))
        f:write("toggle\nplay\n")
        f:close()
        ms:_drain()
        assert_eq(seen, { "toggle", "play" })
        assert_nil(io.open(ms.event_path, "r"), "event file removed")
    end)

    it("polls until it is closed", function()
        local seen = {}
        local ms, _, clock = bridge(function(word) table.insert(seen, word) end)
        assert_true(ms:open())
        local f = assert(io.open(ms.event_path, "w"))
        f:write("toggle\n")
        f:close()
        assert_true(clock:runNext(), "poll ran")
        assert_eq(seen, { "toggle" })
        assert_eq(clock:size(), 1, "poll rescheduled")
        ms:close()
        assert_true(clock:runNext(), "stale poll ran")
        assert_eq(clock:size(), 0, "no poll after close")
    end)

    it("keeps going when the handler throws", function()
        local n = 0
        local ms = bridge(function()
            n = n + 1
            error("boom")
        end)
        assert_true(ms:open())
        local f = assert(io.open(ms.event_path, "w"))
        f:write("play\n")
        f:close()
        assert_true(pcall(ms._drain, ms))
        assert_eq(n, 1)
    end)

    it("finds the dex next to the plugin", function()
        assert_match(MediaSession.defaultDexPath(), "voicecompanion/java/classes%.dex$")
    end)

    it("puts the event file in the data directory", function()
        assert_eq(MediaSession.defaultEventPath(),
            Stubs.TMP .. "/data/" .. MediaSession.EVENT_FILE)
    end)
end)
