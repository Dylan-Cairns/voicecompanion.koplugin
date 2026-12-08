-- Async.run: failing to fork must not fall back to the UI thread, and a
-- cancelled or timed-out request must report exactly once (or not at all).
local Stubs = require("spec/stubs")
local UIManager = require("ui/uimanager")
local Async = require("voicecompanion/async")
local ffiutil = require("ffi/util")

--- Run `fn` with `overrides` applied to the ffi/util stub, then restore.
local function withFfi(overrides, fn)
    local saved = {}
    for k in pairs(overrides) do saved[k] = ffiutil[k] end
    for k, v in pairs(overrides) do ffiutil[k] = v end
    local ok, err = pcall(fn)
    for k, v in pairs(saved) do ffiutil[k] = v end
    if not ok then error(err, 0) end
end

describe("Async.run", function()
    before_each(function()
        Stubs.cleanTmp()
        UIManager._reset()
        Async.force_sync = false
    end)

    it("returns the work's result through the callback", function()
        local got
        Async.run(function() return true, "hello" end, function(ok, payload)
            got = { ok = ok, payload = payload }
        end)
        UIManager._drain()
        assert_eq(got, { ok = true, payload = "hello" })
    end)

    it("reports a raising work function as a failure", function()
        local got
        Async.run(function() error("boom") end, function(ok, payload)
            got = { ok = ok, payload = payload }
        end)
        UIManager._drain()
        assert_eq(got.ok, false)
        assert_match(got.payload, "boom")
    end)

    it("fails instead of running inline when the fork fails", function()
        local ran, got = false, nil
        withFfi({ runInSubProcess = function() return nil end }, function()
            Async.run(function() ran = true return true, "" end, function(ok, payload)
                got = { ok = ok, payload = payload }
            end)
            UIManager._drain()
        end)
        assert_eq(ran, false, "work must not run on the UI thread")
        assert_eq(got.ok, false)
        assert_match(got.payload, "could not start a background request")
    end)

    it("times out once and does not call back again", function()
        local calls = 0
        -- Not done on the first poll (so the deadline fires), then done on the
        -- first reap poll.
        local polls = 0
        withFfi({
            runInSubProcess = function() return 4242 end,
            isSubProcessDone = function()
                polls = polls + 1
                return polls > 1
            end,
        }, function()
            Async.run(function() return true, "" end, function(ok, payload)
                calls = calls + 1
                assert_eq(ok, false)
                assert_match(payload, "timed out")
            end, { timeout = -1 })
            UIManager._drain()
        end)
        assert_eq(calls, 1)
    end)

    it("never calls back after a cancel", function()
        local called = false
        withFfi({
            runInSubProcess = function() return 4242 end,
            isSubProcessDone = function() return true end,
        }, function()
            local handle = Async.run(function() return true, "" end, function()
                called = true
            end)
            assert_eq(handle.cancelled, false)
            handle:cancel()
            assert_eq(handle.cancelled, true)
            UIManager._drain()
        end)
        assert_eq(called, false)
    end)
end)
