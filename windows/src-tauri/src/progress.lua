-- The working directory is private to this playback. Flush before closing or pausing.
local last = -1
local function sample()
    local seconds = mp.get_property_number("time-pos")
    if not seconds or seconds <= 0 then return end
    local ms = math.floor(seconds * 1000)
    if ms == last then return end
    local output = io.open("position.tsv", "a")
    if output then
        output:write(string.format("%d\t%d\n", ms, math.floor(mp.get_property_number("duration", 0) * 1000)))
        output:close()
        last = ms
    end
end
mp.add_periodic_timer(1, sample)
mp.observe_property("pause", "bool", sample)
mp.register_event("playback-restart", sample)
mp.register_event("end-file", function(e)
    if e.reason == "eof" and last > 0 then
        local done = io.open("finished", "w")
        if done then done:close() end
    end
end)
mp.register_event("shutdown", sample)
mp.add_forced_key_binding("ESC", "exit-fullscreen", function()
    if mp.get_property_bool("fullscreen") then mp.set_property_bool("fullscreen", false)
    else mp.command("quit") end
end)
