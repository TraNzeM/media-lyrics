-- run_scenarios.lua: behavioral scenarios for service.luau on the fake host
-- (tests/fake_noctalia.lua). The three #1494-class failure modes the unit
-- suite cannot reach:
--   1) a host-killed async callback must still settle "loading" with an error
--      (watchdog at the loading-set point), never hang on "Loading lyrics...";
--   2) a rapid prev/next burst with out-of-order callbacks keeps the LAST
--      track (a stale callback never glues the panel to a walked-past track);
--   3) plain (untimed) lyrics load cleanly: ready + unsynced, no crash.
-- Run: lua tests/run_scenarios.lua  (exit 0 = all pass)

local script_path = debug.getinfo(1, "S").source:sub(2)
local dir = script_path:match("^(.*)[/\\][^/\\]+%.lua$") or "."
package.path = dir .. "/../media-lyrics/?.luau;" .. dir .. "/?.lua;" .. package.path

local fake = require("fake_noctalia")

local passed, failed = 0, 0
local function ok(cond, name)
  if cond then passed = passed + 1
  else failed = failed + 1; io.stderr:write("FAIL: " .. name .. "\n") end
end

local META_TOKEN = "###metadata###"
local ACTIVE_TOKEN = "###active###"
local ACTIVE2_TOKEN = "###active2###"
local EMBED_PLAIN = "###embed-plain###"

local payloads = {
  [META_TOKEN] = { data = { { data = {
    ["xesam:asText"] = { type = "s", data = "line one\nline two" },
    ["xesam:url"] = { type = "s", data = "" },
  } } } },
}

local function fields(title, artist, lenUs)
  return { title = { type = "s", data = title }, artists = { type = "s", data = artist },
    album = { type = "s", data = "" }, art_url = { type = "s", data = "" },
    playback_status = { type = "s", data = "Playing" },
    length_us = { type = "x", data = lenUs or 190000000 }, position_us = { type = "x", data = 5000000 },
    identity = { type = "s", data = "player" }, bus_name = { type = "s", data = ":1.5" },
    can_seek = { type = "b", data = true }, can_go_next = { type = "b", data = true },
    can_go_previous = { type = "b", data = true }, shuffle = { type = "b", data = false },
    loop_status = { type = "s", data = "None" } }
end
payloads[ACTIVE_TOKEN] = { data = { true, fields("Big Dawgs", "Hanumankind") } }
payloads[ACTIVE2_TOKEN] = { data = { true, fields("Beside Me", "Andromedik") } }
local ACTIVE_DRIFT1 = "###active-drift1###"
local ACTIVE_DRIFT2 = "###active-drift2###"
-- the same track with drifting MPRIS metadata: title gains a "(feat. ...)"
-- suffix and the unknown length fills in (deepseek probe_drift case).
-- A DISTINCT track pair so scenario 3's state cannot collapse the change.
payloads[ACTIVE_DRIFT1] = { data = { true, fields("Drift Song", "Someone", 0) } }
payloads[ACTIVE_DRIFT2] = { data = { true, fields("Drift Song (feat. Y)", "Someone", 190000000) } }

local host = fake.install(payloads)
noctalia = host.noctalia

-- service.luau requires its sibling with a host-style path: preload it
package.preload["./lyrics_lib.luau"] = function()
  return dofile(dir .. "/../media-lyrics/lyrics_lib.luau")
end
dofile(dir .. "/../media-lyrics/service.luau")

local function refresh()
  host.watches["panel_req"]({ action = "refresh" })
end

-- ── 1) killed callback: the loading watchdog must settle with an error ─────
do
  host.script.active = { exitCode = 0, stdout = ACTIVE_TOKEN }
  host.script.embedded = "KILL"   -- fetchEmbeddedLyrics callback dies (25 ms budget)
  refresh()
  local m = host.media()
  ok(m ~= nil and m.lyricsStatus == "loading", "killed cb: status is loading right after the track change")
  host.fireTimers()               -- let the pump pass run (no-op: nothing due)
  host.now = host.now + 76000     -- advance the fake clock past the 75 s deadline
  host.fireTimers()               -- the 75 s watchdog deadline
  m = host.media()
  ok(m ~= nil and m.lyricsStatus == "error",
    "killed cb: watchdog settles with an error, never hangs on loading (got "
    .. tostring(m and m.lyricsStatus) .. ")")
end

-- ── 2) rapid prev/next: a stale callback never glues the walked-past track ─
do
  local held = {}
  host.script.active = { exitCode = 0, stdout = ACTIVE_TOKEN }
  host.script.embedded = function() end -- replaced below via runAsync hook
  -- intercept the embedded Metadata calls to HOLD their callbacks
  local realRun = host.noctalia.runAsync
  host.noctalia.runAsync = function(argv, cb)
    if table.concat(argv, " "):find("Metadata") then
      held[#held + 1] = cb
      return
    end
    return realRun(argv, cb)
  end
  refresh()                        -- track 1 starts, its embedded cb is held
  host.script.active = { exitCode = 0, stdout = ACTIVE2_TOKEN }
  refresh()                        -- track 2 starts before track 1's cb returns
  ok(host.media().title == "Beside Me", "burst: snapshot follows the newest track")
  -- deliver the STALE (track 1) callback late, then the fresh one
  host.noctalia.runAsync = realRun
  host.script.embedded = { exitCode = 0, stdout = META_TOKEN }
  if held[1] then held[1]({ exitCode = 0, stdout = META_TOKEN }) end
  ok(host.media().title == "Beside Me",
    "burst: stale callback cannot glue the panel to the walked-past track")
end

-- ── 3) plain (untimed) lyrics: ready + unsynced, nothing crashes ───────────
do
  host.script.active = { exitCode = 0, stdout = ACTIVE_TOKEN }
  host.script.embedded = { exitCode = 0, stdout = META_TOKEN }
  refresh()
  local m = host.media()
  ok(m ~= nil and m.lyricsStatus == "ready", "plain lyrics: loaded (got "
    .. tostring(m and m.lyricsStatus) .. ")")
  ok(m and m.synced == false, "plain lyrics: marked unsynced")
  ok(m and type(m.lyrics) == "table" and #m.lyrics == 2, "plain lyrics: both lines parsed")
end

-- ── 4) metadata drift on the SAME track: no eternal "Loading lyrics..." ────
-- The title gains a "(feat. ...)" suffix and the length fills in while the
-- embedded fetch is still in flight. sameClaim collapses the drift, and the
-- in-flight callback must still land (the claim may NOT be re-stolen from it -
-- deepseek probe_drift reproduced an eternal "loading" hang here).
do
  local held = {}
  local realRun = host.noctalia.runAsync
  host.noctalia.runAsync = function(argv, cb)
    if table.concat(argv, " "):find("Metadata") then
      held[#held + 1] = cb
      return
    end
    return realRun(argv, cb)
  end
  host.script.active = { exitCode = 0, stdout = ACTIVE_DRIFT1 }
  refresh()                          -- track starts (loading), embedded cb held
  ok(host.media().lyricsStatus == "loading", "drift: loading right after the track change")
  host.script.active = { exitCode = 0, stdout = ACTIVE_DRIFT2 }
  refresh()                          -- same track, drifted metadata (150 ms later)
  ok(host.media().lyricsStatus == "loading", "drift: still loading (no spurious reload)")
  host.noctalia.runAsync = realRun
  host.script.embedded = { exitCode = 0, stdout = META_TOKEN }
  if held[1] then held[1]({ exitCode = 0, stdout = META_TOKEN }) end
  ok(host.media().lyricsStatus == "ready",
    "drift: the in-flight callback lands after the drift (got "
    .. tostring(host.media() and host.media().lyricsStatus) .. ")")
  host.fireTimers()
  ok(host.media().lyricsStatus == "ready", "drift: the watchdog does not clobber the ready state")
end

-- ── 5) overlay surface: show while playing with lyrics, hide on pause ──────
do
  host.config.overlay_enabled = true
  local ACTIVE_EXPORT = "###active-export###"
  payloads[ACTIVE_EXPORT] = { data = { true, fields("Export Song", "Exporter") } }
  local META_URL = "###meta-url###"
  payloads[META_URL] = { data = { { data = {
    ["xesam:asText"] = { type = "s", data = "alpha\nbeta" },
    ["xesam:url"] = { type = "s", data = "file:///tmp/ml-music/Song.mp3" },
  } } } }
  host.script.active = { exitCode = 0, stdout = ACTIVE_EXPORT }
  host.script.embedded = { exitCode = 0, stdout = META_URL }
  refresh()
  local shown = false
  for _, c in ipairs(host.layerCalls) do
    if c.op == "show" and c.id == "overlay" then shown = true end
  end
  ok(shown, "overlay: shown while a track with lyrics plays")
  local paused = fields("Export Song", "Exporter")
  paused.playback_status = { type = "s", data = "Paused" }
  local PAUSED_EXPORT = "###paused-export###"
  payloads[PAUSED_EXPORT] = { data = { true, paused } }
  host.script.active = { exitCode = 0, stdout = PAUSED_EXPORT }
  local before = #host.layerCalls
  refresh()
  local hid = false
  for i = before + 1, #host.layerCalls do
    local c = host.layerCalls[i]
    if c.op == "hide" and c.id == "overlay" then hid = true end
  end
  ok(hid, "overlay: hidden on pause")

  -- opt-out: the surface never appears when the setting is off
  host.config.overlay_enabled = false
  local ACTIVE_OFF = "###active-off###"
  payloads[ACTIVE_OFF] = { data = { true, fields("Off Song", "Outer") } }
  local META_OFF = "###meta-off###"
  payloads[META_OFF] = { data = { { data = {
    ["xesam:asText"] = { type = "s", data = "off one\noff two" },
    ["xesam:url"] = { type = "s", data = "" },
  } } } }
  host.script.active = { exitCode = 0, stdout = ACTIVE_OFF }
  host.script.embedded = { exitCode = 0, stdout = META_OFF }
  before = #host.layerCalls
  refresh()
  local appeared = false
  for i = before + 1, #host.layerCalls do
    if host.layerCalls[i].op == "show" then appeared = true end
  end
  ok(not appeared, "overlay: opt-out keeps the surface hidden")
  host.config.overlay_enabled = true
end

-- ── 6) export .lrc sidecar next to a local audio file ──────────────────────
do
  host.script.active = { exitCode = 0, stdout = "###active-export###" }
  host.script.embedded = { exitCode = 0, stdout = "###meta-url###" }
  refresh()
  local m = host.media()
  ok(m ~= nil and m.trackUrl == "file:///tmp/ml-music/Song.mp3",
    "export: snapshot carries the real track URL (got " .. tostring(m and m.trackUrl) .. ")")
  host.watches["panel_req"]({ action = "exportLrc" })
  local body = host.files["/tmp/ml-music/Song.lrc"]
  ok(type(body) == "string" and body:find("alpha", 1, true) ~= nil,
    "export: sidecar .lrc written next to the audio file")
  local btn = false
  for _, nc in ipairs(host.notifyCalls) do
    if nc.title == "export.success" and nc.opts and nc.opts.actions
      and nc.opts.actions[1] and nc.opts.actions[1].label == "export.show-in-folder" then
      btn = true
    end
  end
  ok(btn, "export: success notification carries the Show-in-folder button")
end

-- ── 7) an existing .lrc is never overwritten ───────────────────────────────
do
  host.files["/tmp/ml-music/Song.lrc"] = "KEEP-ME"
  host.watches["panel_req"]({ action = "exportLrc" })
  ok(host.files["/tmp/ml-music/Song.lrc"] == "KEEP-ME",
    "export: an existing .lrc is never overwritten")
  local warned = false
  for _, nc in ipairs(host.notifyCalls) do
    if nc.title == "export.already-exists" then warned = true end
  end
  ok(warned, "export: existing file is reported, not silently skipped")
end

-- ── 8) non-local track + plain-toast fallback on old hosts ─────────────────
do
  local ACTIVE_WEB = "###active-web###"
  payloads[ACTIVE_WEB] = { data = { true, fields("Web Song", "Webartist") } }
  local META_WEB = "###meta-web###"
  payloads[META_WEB] = { data = { { data = {
    ["xesam:asText"] = { type = "s", data = "web one\nweb two" },
    ["xesam:url"] = { type = "s", data = "https://example.com/a.mp3" },
  } } } }
  host.script.active = { exitCode = 0, stdout = ACTIVE_WEB }
  host.script.embedded = { exitCode = 0, stdout = META_WEB }
  refresh()
  host.watches["panel_req"]({ action = "exportLrc" })
  local saved = nil
  local seen = {}
  for path, content in pairs(host.files) do
    seen[#seen + 1] = path
    if path:match("^/tmp/ml%-scen/.+%.lrc$") and type(content) == "string" and content:find("web one", 1, true) then saved = path end
  end
  local wm = host.media()
  ok(saved ~= nil, "export: non-local track saves into the plugin data dir (trackUrl="
    .. tostring(wm and wm.trackUrl) .. " status=" .. tostring(wm and wm.lyricsStatus)
    .. " n=" .. tostring(wm and wm.lyrics and #wm.lyrics) .. " files={" .. table.concat(seen, "; ") .. "})")

  local ACTIVE_WEB2 = "###active-web2###"
  payloads[ACTIVE_WEB2] = { data = { true, fields("Web Song 2", "Webartist") } }
  local META_WEB2 = "###meta-web2###"
  payloads[META_WEB2] = { data = { { data = {
    ["xesam:asText"] = { type = "s", data = "w1\nw2" },
    ["xesam:url"] = { type = "s", data = "https://example.com/b.mp3" },
  } } } }
  host.script.active = { exitCode = 0, stdout = ACTIVE_WEB2 }
  host.script.embedded = { exitCode = 0, stdout = META_WEB2 }
  refresh()
  host.notifyThrows = true
  local before = #host.notifyCalls
  host.watches["panel_req"]({ action = "exportLrc" })
  host.notifyThrows = false
  local okFallback = false
  for i = before + 1, #host.notifyCalls do
    local nc = host.notifyCalls[i]
    if nc.title == "export.success" and nc.opts == nil then okFallback = true end
  end
  ok(okFallback, "export: plain toast fallback when action options are rejected")
end

print(string.format("\n%d passed, %d failed (scenarios)", passed, failed))
os.exit(failed == 0 and 0 or 1)
