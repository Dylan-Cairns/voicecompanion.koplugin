-- Unit tests for the Android keep-screen flag.  The real module talks to the
-- JNI bridge, so it is loaded with a fake `voicecompanion/jni` and a fake
-- `media_session.defaultDexPath`; the UI-thread work itself is Java and is
-- covered by the device runbook, not here.

local Stubs = require("spec/stubs")

local function fakeJNI(opts)
    opts = opts or {}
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
        available = function() return opts.available ~= false end,
        run = function(fn)
            if opts.run_fails then return false, "boom" end
            local ok, err = pcall(fn, J)
            if not ok then return false, tostring(err) end
            return true
        end,
    }, calls
end

local function makeDex()
    local f = assert(io.open(Stubs.TMP .. "/classes.dex", "wb"))
    f:write("dex\n035\0")
    f:close()
end

local function load(jni, dex_path)
    package.loaded["voicecompanion/jni"] = jni
    package.loaded["voicecompanion/features/media_session"] = {
        defaultDexPath = function() return dex_path or (Stubs.TMP .. "/classes.dex") end,
    }
    package.loaded["voicecompanion/features/keep_screen_on"] = nil
    return require("voicecompanion/features/keep_screen_on")
end

local function findCall(calls, kind, name)
    for _, c in ipairs(calls) do
        if c[1] == kind and (name == nil or c[3] == name) then return c end
    end
end

local function allCalls(calls, kind)
    local found = {}
    for _, c in ipairs(calls) do
        if c[1] == kind then table.insert(found, c) end
    end
    return found
end

describe("KeepScreenOn", function()
    before_each(makeDex)

    it("sets the flag on the activity and remembers it", function()
        local jni, calls = fakeJNI()
        local keep = load(jni)
        assert_eq(keep.set(true), true)
        assert_eq(keep._active, true)

        local call = findCall(calls, "static", "setKeepScreenOn")
        assert_true(call, "setKeepScreenOn called")
        assert_eq(call[4], "(Landroid/app/Activity;Z)V")
        assert_eq(call[5], "activity")
        assert_eq(call[6], true)
    end)

    it("does nothing when the state is unchanged", function()
        local jni, calls = fakeJNI()
        local keep = load(jni)
        assert_eq(keep.set(false), true)
        assert_eq(#calls, 0)
    end)

    it("clears the flag and releases the class references", function()
        local jni, calls = fakeJNI()
        local keep = load(jni)
        assert_true(keep.set(true))
        assert_true(keep.set(false))

        local static = allCalls(calls, "static")
        assert_eq(#static, 2, "one set and one clear")
        assert_eq(static[2][6], false)
        assert_eq(keep._active, false)

        local deleted = {}
        for _, c in ipairs(allCalls(calls, "deleteGlobal")) do
            table.insert(deleted, c[2])
        end
        assert_eq(deleted, { "g:clazz", "g:loader" })
    end)

    it("does not set the flag when the dex is missing", function()
        local jni, calls = fakeJNI()
        local keep = load(jni, Stubs.TMP .. "/absent.dex")
        assert_eq(keep.set(true), false)
        assert_eq(keep._active, false)
        assert_nil(findCall(calls, "static", "setKeepScreenOn"))
    end)

    it("reports a JNI failure without activating", function()
        local jni, calls = fakeJNI({ run_fails = true })
        local keep = load(jni)
        assert_eq(keep.set(true), false)
        assert_eq(keep._active, false)
        assert_eq(#calls, 0)
    end)

    it("is a no-op when JNI is unavailable", function()
        local jni = fakeJNI({ available = false })
        local keep = load(jni)
        assert_eq(keep.set(true), false)
        assert_eq(keep._active, false)
    end)
end)

-- Do not leave the fakes cached for the specs that run after this file.
package.loaded["voicecompanion/jni"] = nil
package.loaded["voicecompanion/features/media_session"] = nil
package.loaded["voicecompanion/features/keep_screen_on"] = nil
