-- media-lyrics tests: unit tests for the pure, host-independent logic in
-- lyrics_lib.luau. Run with:  lua tests/run_lib_tests.lua
-- Exit code 0 = all pass. No Noctalia host, no network — purely the parsing /
-- placeholder / ranking sanitizers that feed the lyric chain.

-- Resolve lyrics_lib relative to THIS file (robust to the invoking cwd:
-- both `lua tests/run_lib_tests.lua` from the repo root and
-- `lua run_lib_tests.lua` from tests/ must work).
local script_path = debug.getinfo(1, "S").source:sub(2)
local dir = script_path:match("^(.*)[/\\][^/\\]+%.lua$") or "."
package.path = dir .. "/../media-lyrics/?.luau;" .. dir .. "/media-lyrics/?.luau;"
  .. dir .. "/../media-lyrics/?/init.lua;" .. package.path
local lib = require("lyrics_lib")

local passed, failed = 0, 0
local function ok(cond, name)
  if cond then
    passed = passed + 1
  else
    failed = failed + 1
    io.stderr:write("FAIL: " .. name .. "\n")
  end
end

-- Module-load contract (the metrics used to live INSIDE isMetadataLine and only
-- registered as a side effect of parsing): the width API must work BEFORE any
-- parseLrc call in a fresh session.
ok(type(lib.truncEm) == "function" and type(lib.charAdv) == "function"
   and type(lib.unitEm) == "function" and type(lib.toChars) == "function",
  "module load: metrics API exists without calling isMetadataLine first")
ok(lib.truncEm("x", 0.5) == "…", "module load: truncEm callable before any parse")

-- ── parseLrc: synced LRC ────────────────────────────────────────────────────
local lrc = [[[ti:Some Song]
[ar:Some Artist]
[00:00.00]Intro line
[00:03.20]First verse
[00:07.55]Second verse
[00:12.00][00:15.50]Repeated line]]
local parsed = lib.parseLrc(lrc, 0)
-- 5 entries: metadata lines dropped, repeated line emitted once per timestamp
ok(#parsed == 5, "parseLrc: 5 lyric entries (metadata dropped, repeat = 2)")
ok(math.abs(parsed[1].time - 0.0) < 1e-6, "parseLrc: first time 0")
ok(parsed[1].text == "Intro line", "parseLrc: first text")
ok(parsed[4].text == "Repeated line" and parsed[4].time == 12.0,
   "parseLrc: repeated line at 12.0")
ok(parsed[5].text == "Repeated line" and parsed[5].time == 15.5,
   "parseLrc: repeated line at 15.5")

-- offset shift: the documented contract is "positive shows lines EARLIER", so
-- a positive user offset must move every timestamp DOWN (lines fire sooner).
-- (The old assertion encoded the opposite - it expected +1s with offset=+1000.)
-- Look the line up by text: parseLrc SORTS by time, so an index is not stable
-- once a shifted timestamp changes order.
local function timeOf(list, text)
  for _, l in ipairs(list) do if l.text == text then return l.time end end
  return nil
end
local off = lib.parseLrc(lrc, 1000)   -- +1s setting -> lines 1s earlier
ok(math.abs(timeOf(off, "First verse") - 2.20) < 1e-6,
   "parseLrc: positive offset shows lines earlier (3.20 -> 2.20)")
local offNeg = lib.parseLrc(lrc, -1000)  -- negative -> lines later
ok(math.abs(timeOf(offNeg, "First verse") - 4.20) < 1e-6,
   "parseLrc: negative offset shows lines later (3.20 -> 4.20)")
local offZero = lib.parseLrc(lrc, 0)
ok(math.abs(timeOf(offZero, "First verse") - 3.20) < 1e-6,
   "parseLrc: zero offset is a no-op")
-- ── parseLrc: plain text (unsynced) ─────────────────────────────────────────
local plain = "Line one\nLine two\nLine three"
local p = lib.parseLrc(plain, 0)
ok(#p == 3, "parseLrc: plain 3 lines")
ok(p[1].time < 0, "parseLrc: plain lines are unsynced (time<0)")

-- ── parseLrc: empty / whitespace ────────────────────────────────────────────
ok(#lib.parseLrc("", 0) == 0, "parseLrc: empty -> 0")
ok(#lib.parseLrc("   \n  ", 0) == 0, "parseLrc: whitespace -> 0")

-- ── isPlaceholderLyrics ─────────────────────────────────────────────────────
ok(lib.isPlaceholderLyrics("纯音乐，请欣赏") == true, "placeholder: 纯音乐请欣赏")
ok(lib.isPlaceholderLyrics("[00:00.000] 暂无歌词") == true, "placeholder: 暂无歌词")
ok(lib.isPlaceholderLyrics("Real lyric here") == false, "placeholder: real lyric false")
ok(lib.isPlaceholderLyrics("") == false, "placeholder: empty false")
-- Regression: large real LRC must return false quickly (early exit on size).
local big = ""
for i = 1, 300 do big = big .. "[00:" .. string.format("%02d", i % 60) .. ".00]lyric line " .. i .. "\n" end
ok(lib.isPlaceholderLyrics(big) == false, "placeholder: 300-line LRC false")
-- performance: 50 calls on 17 KB payload under 20 ms
local t0 = os.clock()
for _ = 1, 50 do lib.isPlaceholderLyrics(big) end
local dt = os.clock() - t0
ok(dt < 0.020, "placeholder: 50 calls under 20ms (got " .. string.format("%.4f", dt) .. ")")
-- small placeholders still true
ok(lib.isPlaceholderLyrics("纯音乐") == true, "placeholder: 纯音乐")
ok(lib.isPlaceholderLyrics("暂无歌词") == true, "placeholder: 暂无歌词")
ok(lib.isPlaceholderLyrics("纯音乐，请欣赏，谢谢") == true, "placeholder: 纯音乐 variant")
ok(lib.isPlaceholderLyrics('{"a":1}\n{"b":2}') == true, "placeholder: metadata-only JSON true")
ok(lib.isPlaceholderLyrics("hello world") == false, "placeholder: plain text false")
ok(lib.isPlaceholderLyrics("[00:01.00]hello") == false, "placeholder: normal LRC line false")

-- ── stripNetEaseMeta ────────────────────────────────────────────────────────
local netease = [[作词：张三
[00:01.00]Real first lyric
[00:05.00]Real second lyric]]
local stripped = lib.stripNetEaseMeta(netease)
ok(stripped:find("作词") == nil, "stripNetEaseMeta: credit line removed")
ok(stripped:find("Real first lyric") ~= nil, "stripNetEaseMeta: lyric kept")

-- ── rankNetEaseSongs ────────────────────────────────────────────────────────
local songs = {
  { id = 1, name = "Some Song", ar = { { name = "Some Artist" } }, dt = 120000 },
  { id = 2, name = "Some Song (Remix)", ar = { { name = "Other Artist" } }, dt = 300000 },
  { id = 3, name = "completely unrelated", ar = { { name = "X" } }, dt = 1000 },
}
local ranked = lib.rankNetEaseSongs(songs, "Some Artist", "Some Song", 120)
ok(#ranked == 1, "rankNetEaseSongs: only matching candidate survives, got " .. #ranked)
if #ranked == 1 then
  ok(ranked[1].id == 1, "rankNetEaseSongs: best id is exact match (1)")
end

-- ── source guard: the desktop wrap math must never read a free global ──
-- (the wave-2 engine unification silently dropped `local ADV_SPACE` and the
-- balanced 2-line wrap crashed in render(); static check because the UI layer
-- has no unit harness.)
do
  local src = io.open(dir .. "/../media-lyrics/desktop.luau")
  local body = src and src:read("a") or ""
  if src then src:close() end
  ok(body:find("local ADV_SPACE = lyrics_lib.charAdv", 1, true) ~= nil,
    "desktop.luau declares ADV_SPACE from the shared width table")
end

-- Transport caps policy: unknown = enabled (the host omits them on the sync
-- path; strict "== true" disabled next/prev everywhere - owner report)
do
  local p = lib.parseMediaPlayerResponse({ title = "T" })
  ok(p.canGoNext == true and p.canGoPrev == true and p.canSeek == true,
    "caps: unknown -> enabled (optimistic transport)")
  local q = lib.parseMediaPlayerResponse({ title = "T", canGoNext = false, canGoPrev = false })
  ok(q.canGoNext == false and q.canGoPrev == false, "caps: explicit false is respected")
  local u = lib.parseMediaPlayerResponse({ title = "T", url = "file:///music/Song.mp3" })
  ok(u.trackUrl == "file:///music/Song.mp3", "parse: url alias lands in trackUrl")
  local u2 = lib.parseMediaPlayerResponse({ title = "T", ["xesam:url"] = "file:///a%20b/S.mp3" })
  ok(u2.trackUrl == "file:///a%20b/S.mp3", "parse: xesam:url alias lands in trackUrl")
  local u3 = lib.parseMediaPlayerResponse({ title = "T" })
  ok(u3.trackUrl == "", "parse: missing url stays empty string")
end

-- ── sanitizePart: no path traversal through artist/title ───────────────────
do
  ok(lib.sanitizePart("A/B\\C") == "A_B_C", "sanitizePart: slashes become underscores")
  ok(lib.sanitizePart("../../etc/passwd") == ".._.._etc_passwd", "sanitizePart: traversal stays a plain filename")
  ok(lib.sanitizePart("My Song 42") == "My Song 42", "sanitizePart: normal names pass through")
end

-- ── overlayVisible ─────────────────────────────────────────────────────────
do
  local good = { overlay_enabled = true, playing = true, hasLyrics = true, status = "ready" }
  ok(lib.overlayVisible(good) == true, "overlayVisible: happy path shows")
  ok(lib.overlayVisible({ overlay_enabled = nil, playing = true, hasLyrics = true, status = "ready" }) == false,
    "overlayVisible: fail closed - unset setting hides")
  ok(lib.overlayVisible({ overlay_enabled = true, playing = false, hasLyrics = true, status = "ready" }) == false,
    "overlayVisible: paused/stopped hides")
  ok(lib.overlayVisible({ overlay_enabled = true, playing = true, hasLyrics = false, status = "ready" }) == false,
    "overlayVisible: no lyrics hides")
  ok(lib.overlayVisible({ overlay_enabled = true, playing = true, hasLyrics = true, status = "error" }) == false,
    "overlayVisible: error status hides")
  ok(lib.overlayVisible({ overlay_enabled = true, playing = true, hasLyrics = true, status = "" }) == true,
    "overlayVisible: empty status is not a blocker")
end

-- ── source guard: singleLine must use REAL escapes ─────────────────────────
-- desktop.luau documents the runtime pitfall: the percent-r/n/t shorthand is
-- NOT a character class here - it silently eats the letters r/n/t out of text
-- ("The Chemical Brothers" -> "B o he s"). Guard the entries against it.
do
  for _, f in ipairs({ "desktop.luau", "panel.luau", "panel-mini.luau", "widget.luau" }) do
    local src = io.open(dir .. "/../media-lyrics/" .. f)
    local body = src and src:read("a") or ""
    if src then src:close() end
    ok(body:find("[%r", 1, true) == nil and body:find("[%n", 1, true) == nil
       and body:find("[%t", 1, true) == nil,
      f .. ": no percent-r/n/t character-class shorthand (eats letters)")
  end
end

-- Single source of truth for "lyrics are shown" + geometry consistency
-- between panel.luau and the manifest panel presets (the numbers were
-- maintained in both places and could drift silently).
do
  ok(lib.isLyricsShown("ready") and lib.isLyricsShown("choose"),
    "isLyricsShown: ready/choose show lyrics")
  ok((not lib.isLyricsShown("loading")) and (not lib.isLyricsShown("empty"))
     and (not lib.isLyricsShown("error")) and (not lib.isLyricsShown("idle")),
    "isLyricsShown: loading/empty/error/idle do not")

  local panel = io.open(dir .. "/../media-lyrics/panel.luau")
  local pbody = panel and panel:read("a") or ""
  if panel then panel:close() end
  local toml = io.open(dir .. "/../media-lyrics/plugin.toml")
  local tbody = toml and toml:read("a") or ""
  if toml then toml:close() end
  for _, w in ipairs({ 440, 520, 640 }) do
    ok(pbody:find("= " .. w, 1, true) ~= nil and tbody:find("width = " .. w, 1, true) ~= nil,
      "geometry: panel width " .. w .. " exists in BOTH panel.luau and plugin.toml")
  end
end

-- ── pickWidgetBox: our instance out of the host's desktop_widgets config ──
do
  local cfg = { widget = {
    a = { type = "tranzem/media-lyrics:desktop", enabled = true,
          box_width = 640.0, box_height = 384.0, output = "DP-1",
          settings = { background_padding = 5 } },
    b = { type = "noctalia/lyrics:desktop", enabled = true,
          box_width = 672.0, box_height = 240.0, output = "DP-1" },
  } }
  local box = lib.pickWidgetBox(cfg, nil)
  ok(box ~= nil and box.w == 640 and box.h == 384, "pickWidgetBox: finds our instance, ignores other plugins")
  ok(box ~= nil and box.pad == 5, "pickWidgetBox: reads background_padding")
  ok(box ~= nil and box.output == "DP-1", "pickWidgetBox: carries the output")
  ok(box ~= nil and box.radius == 0, "pickWidgetBox: radius defaults to 0")
  local rad = lib.pickWidgetBox({ widget = { x = { type = "tranzem/media-lyrics:desktop",
     box_width = 640, box_height = 384, settings = { background_radius = 17 } } } }, nil)
  ok(rad ~= nil and rad.radius == 17, "pickWidgetBox: reads background_radius")
  ok(lib.pickWidgetBox(cfg, "DP-1") ~= nil, "pickWidgetBox: preferred output match")
  ok(lib.pickWidgetBox({ widget = { x = { type = "tranzem/media-lyrics:desktop",
     box_width = 0, box_height = 0 } } }, nil) == nil, "pickWidgetBox: auto-size box -> nil")
  ok(lib.pickWidgetBox({ widget = { x = { type = "tranzem/media-lyrics:desktop",
     enabled = false, box_width = 640, box_height = 384 } } }, nil) == nil, "pickWidgetBox: disabled instance -> nil")
  ok(lib.pickWidgetBox(nil, nil) == nil, "pickWidgetBox: junk config -> nil")
  ok(lib.pickWidgetBox({ widget = "nope" }, nil) == nil, "pickWidgetBox: junk widget table -> nil")
  local neg = lib.pickWidgetBox({ widget = { x = { type = "tranzem/media-lyrics:desktop",
     box_width = 640, box_height = 384, settings = { background_padding = -9 } } } }, nil)
  ok(neg ~= nil and neg.pad == 0, "pickWidgetBox: negative padding clamps to 0")
  local multi = { widget = {
    one = { type = "tranzem/media-lyrics:desktop", box_width = 600, box_height = 300, output = "HDMI-1" },
    two = { type = "tranzem/media-lyrics:desktop", box_width = 800, box_height = 400, output = "DP-2" },
  } }
  local pref = lib.pickWidgetBox(multi, "DP-2")
  ok(pref ~= nil and pref.w == 800, "pickWidgetBox: several instances -> focused output wins")

  -- instance matching through the calling entry's effective settings
  local two = { widget = {
    a = { type = "tranzem/media-lyrics:desktop", box_width = 544, box_height = 416,
          output = "DP-1", settings = { font_size = 12, word_sweep = true } },
    b = { type = "tranzem/media-lyrics:desktop", box_width = 384, box_height = 544,
          output = "DP-1", settings = { font_size = 24, width = 403, word_sweep = true } },
  } }
  local probeB = function(k)
    if k == "font_size" then return 24 end
    if k == "width" then return 403 end
    if k == "word_sweep" then return true end
    return nil
  end
  local boxB = lib.pickWidgetBox(two, nil, probeB)
  ok(boxB ~= nil and boxB.w == 384 and boxB.h == 544, "pickWidgetBox: matches the calling instance by its settings")
  local probeA = function(k)
    if k == "font_size" then return 12 end
    if k == "word_sweep" then return true end
    return nil
  end
  local boxA = lib.pickWidgetBox(two, nil, probeA)
  ok(boxA ~= nil and boxA.w == 544, "pickWidgetBox: the other instance resolves to its own box")
  local boxNone = lib.pickWidgetBox(two, nil, nil)
  ok(boxNone ~= nil and boxNone.w == 544, "pickWidgetBox: no probe -> first id")
end

-- ── sanitizePart / lrcIsSynced / charCount ─────────────────────────────────
ok(lib.sanitizePart("A/B\\C") == "A_B_C", "sanitizePart: slashes -> underscores")
ok(lib.lrcIsSynced("[00:01.00]x") == true, "lrcIsSynced: true")
ok(lib.lrcIsSynced("plain text") == false, "lrcIsSynced: false")

ok(lib.unitEm("Привет") < 4.0, "unitEm: Cyrillic under 4.0em")


-- sanitizePart: bounded filename pieces (a 300-char title broke cache writes;
-- the cut must not leave a partial UTF-8 sequence)
do
  local long = string.rep("Привет мир ", 30)  -- multi-byte on purpose
  local out = lib.sanitizePart(long)
  ok(#out <= 80, "sanitizePart: capped at 80 bytes (got " .. #out .. ")")
  ok(out == "" or out:byte(#out) < 0x80, "sanitizePart: no trailing partial UTF-8")
  ok(lib.sanitizePart("A/B\\C") == "A_B_C", "sanitizePart: slashes still -> underscores")
end

-- ── cache paths ────────────────────────────────────────────────────────────
-- The cache writes into a `lyrics/` subfolder of the plugin data dir and the
-- host does not create parents on write, so the plan must expose the folder
-- for the writer to create it first.
do
  local p = lib.cachePaths("/data", "AC/DC", "Hells Bells")
  ok(p and p.dir == "/data/lyrics", "cachePaths names the folder to create")
  ok(p and p.file == "/data/lyrics/AC_DC__Hells Bells.lrc",
    "cachePaths builds the file inside that folder")
  ok(lib.cachePaths("", "a", "b") == nil, "cachePaths refuses an empty data dir")
  ok(lib.cachePaths(nil, "a", "b") == nil, "cachePaths refuses a missing data dir")
end

-- ── source order ───────────────────────────────────────────────────────────
-- The user picks which online provider is asked first (issue #1: NetEase
-- first for a Chinese library). A partial list must never lose a provider.
do
  local d = lib.sourceOrder("")
  ok(d[1] == "lrcmux" and d[2] == "lrclib" and d[3] == "netease" and #d == 3,
    "sourceOrder defaults to lrcmux, lrclib, netease")
  local n = lib.sourceOrder("netease, lrclib")
  ok(n[1] == "netease" and n[2] == "lrclib" and #n == 3,
    "sourceOrder honours the configured order")
  local junk = lib.sourceOrder("bogus,NETEASE")
  ok(junk[1] == "netease" and junk[2] == "lrcmux" and junk[3] == "lrclib",
    "sourceOrder drops unknown ids and is case-insensitive")
  local partial = lib.sourceOrder("netease")
  ok(partial[1] == "netease" and partial[2] == "lrcmux" and partial[3] == "lrclib",
    "sourceOrder appends an omitted provider instead of losing it")
  local dup = lib.sourceOrder("netease, netease, lrclib")
  ok(#dup == 3 and dup[1] == "netease", "sourceOrder ignores repeats")
end

-- ── word timing (enhanced LRC) ──────────────────────────────────────────────
-- Word-by-word karaoke (issue territory of the official lyrics plugin): the
-- markers are stripped from the text and their times drive the highlight.
do
  local clean, times = lib.stripWordTimes("<00:12.00>hello <00:12.45>world")
  ok(clean == "hello world", "stripWordTimes removes the <mm:ss.xx> markers")
  ok(#times == 2 and times[1] == 12.0 and math.abs(times[2] - 12.45) < 0.001,
    "stripWordTimes keeps the word start times")
  local c2, t2 = lib.stripWordTimes("plain line")
  ok(c2 == "plain line" and #t2 == 0, "stripWordTimes leaves plain text alone")
  local parsed = lib.parseLrc("[00:05.00] <00:05.00>hi <00:05.40>there", 0)
  ok(#parsed == 1 and parsed[1].text == "hi there",
    "parseLrc strips word markers out of the rendered text")
  ok(parsed[1].words and #parsed[1].words == 2 and math.abs(parsed[1].words[2] - 5.40) < 0.001,
    "parseLrc attaches the word times to the line")

  ok(lib.fillProgress({ 1.0, 1.5, 2.0 }, 0.5, 1.0, 3.0, 3) == 0,
    "fillProgress is 0 before the first word")
  local p = lib.fillProgress({ 1.0, 1.5, 2.0 }, 1.25, 1.0, 3.0, 3)
  ok(math.abs(p - 0.5) < 0.001, "fillProgress interpolates inside a word")
  ok(lib.fillProgress({ 1.0, 1.5, 2.0 }, 9.0, 1.0, 3.0, 3) == 3,
    "fillProgress saturates at the word count")
  -- The last word keeps its own slot (the average between markers): it must NOT
  -- crawl to the next line's timestamp — that tail read as "the animation is
  -- slower than the words".
  ok(lib.fillProgress({ 1.0, 1.5, 2.0 }, 2.6, 1.0, 10.0, 3) == 3,
    "the last word is done after its own slot, not at the next line")
  -- The even sweep (plain LRC) finishes a little early like the official
  -- widget: sweepSpan = span - min(span * 0.3, 0.6) = 1.4 for [1, 3].
  local q = lib.fillProgress(nil, 1.7, 1.0, 3.0, 4)
  ok(math.abs(q - 2.0) < 0.001, "fillProgress sweeps evenly without word times")
  ok(lib.fillProgress(nil, 2.4, 1.0, 3.0, 4) == 4,
    "the even sweep completes before the next line arrives")
  -- Sparser markers than visible words still sweep the whole line.
  ok(math.abs(lib.fillProgress({ 1.0, 2.0 }, 1.5, 1.0, 3.0, 4) - 1.0) < 0.001,
    "marker gaps map evenly onto the visible words")
  local r = lib.fillProgress(nil, 9.0, 1.0, 3.0, 4)
  ok(r == 4, "fillProgress caps at the word count")
end

-- ── word-timed sources ──────────────────────────────────────────────────────
do
  local lrc = lib.wordRowsToLrc({
    { start = 30780, words = {
      { start = 30780, text = "I " }, { start = 30941, text = "wanna " },
      { start = 31124, text = "feel" } } },
  })
  ok(lrc == "[0:30.78]<0:30.78>I <0:30.94>wanna <0:31.12>feel",
    "wordRowsToLrc writes one enhanced-LRC marker per word")

  local y = lib.yrcToLrc('[26630,5490](26630,300,0)Like (26930,240,0)when\n{"t":0,"c":[{"tx":"credit"}]}')
  ok(y == "[0:26.63]<0:26.63>Like <0:26.93>when",
    "yrcToLrc converts words and skips credit rows")

  -- разные версии одного трека путать нельзя: тайминги ремикса собьют всю строку
  local want = { title = "Somebody That I Used To Know", artist = "Gotye", durationSec = 244 }
  ok(lib.trackMatches(want,
      { title = "Somebody That I Used to Know", artist = "Gotye", duration = 243 }),
    "trackMatches accepts the same recording")
  ok(not lib.trackMatches(want,
      { title = "Somebody That I Used to Know (Faux Pas Remix)", artist = "Gotye", duration = 239 }),
    "trackMatches refuses a different remix")

  ok(lib.SOURCE_ORDER_DEFAULT[1] == "lrcmux",
    "the word-timed source is asked first")

  -- пословные тайминги можно подмешать только к тому же тексту
  ok(lib.textLooksSame("[00:01.00] Quarantine, fuck this disease\n[00:05.00] Nah, not for me",
      "[00:01.00] <00:01.00>Quarantine <00:01.50>fuck <00:01.80>this <00:02.00>disease\n[00:05.00] <00:05.00>Nah <00:05.40>not <00:05.60>for <00:05.80>me"),
    "textLooksSame ignores markers and punctuation")
  ok(not lib.textLooksSame("[00:01.00] Quarantine, fuck this disease",
      "[00:01.00] Somebody that I used to know"),
    "textLooksSame refuses another song")
  ok(lib.textLooksSame("[00:01.00] hello world",
      "[00:01.00] <00:01.00>hello\n[00:01.50] <00:01.50>world"),
    "textLooksSame ignores line breaks and stamps")
end

-- \u2500\u2500 parseLrc: quadratic-sort regression (community-plugins issue #1494) \u2500\u2500\u2500\u2500
-- Hundreds of lines sharing ONE timestamp used to re-scan the whole list on
-- every tie-break comparison (O(n^2)): 200 lines already took 43 ms and the
-- host kills an async callback at 25 ms of CPU, so the service died mid-parse
-- and the panel stuck on "Loading lyrics...". The order map keeps it O(n log n).
do
  local n = 2000
  local buf = {}
  for i = 1, n do buf[i] = string.format("[00:00.00]line %04d", i) end
  local t0 = os.clock()
  local parsed = lib.parseLrc(table.concat(buf, "\n"), 0)
  local elapsed = os.clock() - t0
  ok(#parsed == n, "parseLrc: " .. n .. " identical-timestamp lines all parsed")
  ok(parsed[1].text == "line 0001" and parsed[n].text == "line 2000",
    "parseLrc: tie-break keeps the input order (stable)")
  ok(elapsed < 0.5,
    string.format("parseLrc: %d identical timestamps in %.3fs (must not be quadratic)", n, elapsed))
end

-- \u2500\u2500 projectPosition / parseMediaPlayerResponse (v1.1.0 media task) \u2500\u2500
do
  ok(math.abs(lib.projectPosition(10, 1000, 2000, true) - 11.0) < 1e-6, "projectPosition advances when playing")
  ok(lib.projectPosition(10, 1000, 2000, false) == 10, "projectPosition holds when paused")
  ok(lib.projectPosition(10, 2000, 1000, true) == 10, "projectPosition clamps negative delta")
  ok(lib.projectPosition(9.5, 0, 1000, true, 10) == 10, "projectPosition caps at length")
  local p = lib.parseMediaPlayerResponse({ title = "T", artist = { "A", "B" }, playback_status = "Playing", length = 120000000, position = 5000000, bus_name = "org.mpris", identity = "zen" })
  ok(p ~= nil and p.title == "T" and p.artist == "A, B" and p.playing == true, "parseMediaPlayerResponse handles list artist + playing")
  ok(p.lengthSec == 120 and p.posSec == 5 and p.busName == "org.mpris", "parseMediaPlayerResponse converts microsecond fields")
  ok(lib.parseMediaPlayerResponse(nil) == nil, "parseMediaPlayerResponse rejects non-table")
  ok(lib.trackKey("zen", "T", "A", 120000000.4) == "zen|T|A|120000000", "trackKey rounds lengthUs to integer")
  ok(lib.trackKey("zen", "T", "A", 100) == "zen" .. "|" .. "T" .. "|" .. "A" .. "|" .. "100", "trackKey concatenates fields")
  ok(lib.sameClaim({ title = "Big Dawgs", artist = "A", durationSec = 0 }, { title = "Big Dawgs (feat. Kalmi)", artist = "A", durationSec = 190 }) == true, "sameClaim collapses prefix drift with zero duration")
  ok(lib.sameClaim({ title = "Big Dawgs", artist = "A", durationSec = 100 }, { title = "Big Dawgs (feat. Kalmi)", artist = "A", durationSec = 190 }) == false, "sameClaim does not collapse suffix with both durations known")
  ok(lib.sameClaim({ title = "Big Dawgs", artist = "A" }, { title = "Other", artist = "A" }) == false, "sameClaim rejects non-prefix title")
  ok(lib.sameClaim({ title = "T", artist = "A" }, { title = "T", artist = "B" }) == false, "sameClaim rejects artist change")
  ok(lib.sameClaim({ title = "Big Dawgs", artist = "", durationSec = 0 }, { title = "Big Dawgs (feat. Kalmi)", artist = "Kalmi", durationSec = 190 }) == true, "sameClaim allows late artist (empty one side)")
  ok(lib.sameClaim({ title = "Big Dawgs", artist = "A", durationSec = 100 }, { title = "Kalmi Song", artist = "B", durationSec = 200 }) == false, "sameClaim rejects rapid prev/next (distinct tracks)")
end

-- activeIndex tests
do
  local synced = { {time=5}, {time=10}, {time=15} }
  ok(lib.activeIndex(synced, 0) == -1, "activeIndex before first -> -1")
  ok(lib.activeIndex(synced, 4.9) == -1, "activeIndex just before first -> -1")
  ok(lib.activeIndex(synced, 5) == 1, "activeIndex at first -> 1")
  ok(lib.activeIndex(synced, 7) == 1, "activeIndex between 1/2 -> 1")
  ok(lib.activeIndex(synced, 12) == 2, "activeIndex between 2/3 -> 2")
  ok(lib.activeIndex(synced, 99) == 3, "activeIndex after last -> 3")
  local plain = { {time=-1}, {time=-1} }
  ok(lib.activeIndex(plain, 100) == -1, "activeIndex plain never active")
  ok(lib.activeIndex({}, 5) == -1, "activeIndex empty -> -1")
end

-- NetEase meta/credit filtering (raw JSON rows, credit tags)
do
  ok(lib.isNetEaseMetaLine('{"t":1000,"c":[{"tx":"x"}]}') == true, "JSON word-timing row is meta")
  ok(lib.isNetEaseMetaLine("[4F5C][66F2]: Axel Demarbaix") == true, "bracketed CJK credit tags are meta")
  ok(lib.isNetEaseMetaLine("[4F5C]: composer") == true, "single tag + colon is meta")
  ok(lib.isNetEaseMetaLine("Just be beside me") == false, "plain lyric line is not meta")
  ok(lib.isNetEaseMetaLine("[Beef] I love you") == false, "lone hex-looking bracket in lyrics survives")
  ok(lib.isPlaceholderLyrics('{"t":1000,"c":[{"tx":"x"}]}') == true, "placeholder filter covers JSON rows")
end

-- parseMediaPlayerResponse exposes artUrl (sync path renders cover from it)
do
  local p = lib.parseMediaPlayerResponse({ title = "T", artUrl = "file:///a.png", identity = "zen" })
  ok(p ~= nil and p.artUrl == "file:///a.png", "parseMediaPlayerResponse returns artUrl")
end

-- parseMediaPlayerResponse unit normalization (the "1:25 / 0:00" regression)
do
  local a = lib.parseMediaPlayerResponse({ title = "T", lengthMs = 240000, positionMs = 85000 })
  ok(a.lengthSec == 240 and a.posSec == 85, "lengthMs/positionMs -> seconds")
  local b = lib.parseMediaPlayerResponse({ title = "T", lengthUs = 240000000 })
  ok(b.lengthSec == 240, "lengthUs -> seconds")
  local c = lib.parseMediaPlayerResponse({ title = "T", length = 240 })
  ok(c.lengthSec == 240, "bare length in seconds stays seconds")
  local d = lib.parseMediaPlayerResponse({ title = "T", length = 240000 })
  ok(d.lengthSec == 240, "bare length in ms -> seconds")
end

-- interpPos clamp (the 3:18 / 3:16 class)
do
  ok(lib.interpPos(218, 0, 0, false, 196) == 196, "interpPos clamps even a stale base")
  local p = lib.projectPosition(190, 0, 10000, true, 196)
  ok(p == 196, "projectPosition clamps to lengthSec")
  ok(lib.projectPosition(5, 0, 1000, true, 0) == 6, "projectPosition without length runs free")
end

-- exact width table vs the old flat estimate (bar-widget budget)
do
  ok(lib.charAdv("m") == 0.92 and lib.charAdv("w") == 0.80, "charAdv: wide glyphs measured, not flat 0.62")
  ok(math.abs(lib.unitEm("Mm") - (lib.charAdv("M") + 0.92)) < 1e-9, "unitEm sums charAdv")
  ok(lib.truncEm("Мандала", 0.5) == "…", "truncEm: budget under one glyph shows the ellipsis marker")
  -- self-consistent expectation: walk the same width table and cut at the
  -- first glyph that would exceed the budget (never mid-glyph, ellipsis after)
  local exp, w = "", 0
  for ch in ("Mandala"):gmatch(".") do
    local a = lib.charAdv(ch)
    if w + a > 3.0 then break end
    exp = exp .. ch
    w = w + a
  end
  ok(lib.truncEm("Mandala", 3.0) == exp .. "…", "truncEm: cuts by width at a glyph boundary")
end

-- ── parseLrc: plain lines keep source order (40 lines) ──
do
  local n = 40
  local lines = {}
  for i = 1, n do lines[i] = string.format("Plain line %02d", i) end
  local parsed = lib.parseLrc(table.concat(lines, "\n"), 0)
  ok(#parsed == n, "plain order: " .. n .. " lines parsed")
  local inOrder = true
  for i = 1, n do
    if parsed[i].text ~= lines[i] then inOrder = false break end
  end
  ok(inOrder, "plain order: 40 plain lines keep source order")
end

-- per-track offset combination (global + override, reset)
do
  ok(lib.effectiveOffsetMs(200, nil) == 200, "per-track offset: nil override -> global only")
  ok(lib.effectiveOffsetMs(200, 100) == 300, "per-track offset: global + override")
  ok(lib.effectiveOffsetMs(200, -200) == 0, "per-track offset: override cancels global")
  ok(lib.isMetadataLine("[length:3:30]") == true, "metadata: [length:] tag is not a lyric line")
  ok(lib.isMetadataLine("[ar:Test]") == true, "metadata: [ar:] tag is not a lyric line")

  -- updateOffsetMap: set / replace / remove / coerce / degenerate inputs
  local m = {}
  lib.updateOffsetMap(m, "k", 100)
  ok(m.k == 100, "offset map: set")
  lib.updateOffsetMap(m, "k", 50)
  ok(m.k == 50, "offset map: replace, not accumulate")
  lib.updateOffsetMap(m, "k", "300")
  ok(m.k == 300, "offset map: string value coerces")
  lib.updateOffsetMap(m, "k", "junk")
  ok(m.k == 0, "offset map: junk value coerces to 0")
  lib.updateOffsetMap(m, "k", nil)
  ok(m.k == nil, "offset map: nil removes the override")
  ok(lib.updateOffsetMap(m, "", 5) == m, "offset map: empty key is a no-op")
  ok(lib.updateOffsetMap(nil, "k", 5) == nil, "offset map: non-table is a no-op")
end


-- ── splitTitleArtist ─────────────────────────────────────────────────────────
do
  local t, a = lib.splitTitleArtist("Foo — Bar", "")
  ok(t == "Bar" and a == "Foo", "splitTitleArtist: empty artist + em dash")
  local t2, a2 = lib.splitTitleArtist("Foo - Bar", "")
  ok(t2 == "Bar" and a2 == "Foo", "splitTitleArtist: empty artist + hyphen dash")
  local t3, a3 = lib.splitTitleArtist("Foo - Bar", "Existing")
  ok(t3 == "Foo - Bar" and a3 == "Existing", "splitTitleArtist: non-empty artist is not split")
  local t4, a4 = lib.splitTitleArtist("A - B - C", "")
  ok(t4 == "B - C" and a4 == "A", "splitTitleArtist: first separator only")
  local t5, a5 = lib.splitTitleArtist("NoSeparatorHere", "")
  ok(t5 == "NoSeparatorHere" and a5 == "", "splitTitleArtist: no separator stays intact")
end

-- ── lineSungEnd / activeOrPause (маркер паузы в хвосте строки) ──────────────
do
  -- Без меток слов строка «поётся» ~0.4 с/слово, зажатое в [1.5, 8] с.
  local lines = { {time = 0, text = "a b c d e f"}, {time = 20, text = "b"} }
  local sung = lib.lineSungEnd(lines, 1, nil)
  ok(sung >= 2.3 and sung <= 2.5, "lineSungEnd: plain line ends at ~0.4 s/word")
  -- Во время озвучки строки показана сама строка.
  local r1 = lib.activeOrPause(lines, 1, 5000, nil, nil)
  ok(r1.kind == "line" and r1.index == 1, "activeOrPause: singing shows the line")
  -- Хвост паузы >= порога — маркер.
  local r2 = lib.activeOrPause(lines, sung + 0.5, 5000, nil, nil)
  ok(r2.kind == "pause" and r2.index == 1 and r2.text == "♪♪♪",
     "activeOrPause: gap tail shows the marker")
  -- Пауза короче порога — строка держится до следующей.
  local r3 = lib.activeOrPause(lines, sung + 0.5, 30000, nil, nil)
  ok(r3.kind == "line", "activeOrPause: short gap keeps the line")
  -- Словесные метки: конец строки = последнее слово + средний слот.
  local wl = { {time = 10, text = "a b", words = {10.0, 10.4}}, {time = 30, text = "c"} }
  local wsung = lib.lineSungEnd(wl, 1, nil)
  ok(wsung >= 10.7 and wsung <= 10.9, "lineSungEnd: word times end after the last word")
  local r4 = lib.activeOrPause(wl, 12, 5000, nil, nil)
  ok(r4.kind == "pause", "activeOrPause: word-timed gap shows the marker")
  -- Конец строки никогда не позже начала следующей (короткий спан).
  local tight = { {time = 0, text = "one two three four five"}, {time = 1, text = "x"} }
  ok(lib.lineSungEnd(tight, 1, nil) <= 1, "lineSungEnd: clamped to the next line")
  -- Кастомный маркер.
  local r5 = lib.activeOrPause(lines, sung + 0.5, 5000, "PAUSE", nil)
  ok(r5.kind == "pause" and r5.text == "PAUSE", "activeOrPause: custom marker text")
  -- Последняя строка: хвост до конца трека >= порога — маркер; без конца трека — строка.
  local last = { {time = 0, text = "a"} }
  local r6 = lib.activeOrPause(last, 5, 5000, nil, 20)
  ok(r6.kind == "pause", "activeOrPause: outro gap with track end is a pause")
  local r7 = lib.activeOrPause(last, 5, 5000, nil, nil)
  ok(r7.kind == "line", "activeOrPause: unknown track end keeps the line")
  -- До первого таймкода маркера нет.
  local r8 = lib.activeOrPause(lines, -5, 1000, nil, nil)
  ok(r8.kind == "line", "activeOrPause: before the first line stays a line")
end


-- ── #1692 regression guards: parse cost profile, previews, credit detection ──
do
  -- readTimestamp: the byte reader must accept every shape the old patterns did
  local shapes = {
    { "[00:12.34]a", 12.34 }, { "[1:02.5]a", 62.5 }, { "[00:07]a", 7 },
    { "[00:07.0025]a", 7.0025 }, { "[00:07:50]a", 7.5 }, { "[00:07-50]a", 7.5 },
    { "  [00:03.10]a", 3.10 },
  }
  for _, c in ipairs(shapes) do
    local v, np = lib.readTimestamp(c[1], 1)
    ok(v and math.abs(v - c[2]) < 1e-6, "readTimestamp reads " .. c[1])
    ok(np and c[1]:sub(np) == "a", "readTimestamp leaves the text after the tag (" .. c[1] .. ")")
  end
  ok(lib.readTimestamp("[ar:someone]", 1) == nil, "readTimestamp rejects a metadata tag")
  ok(lib.readTimestamp("plain text", 1) == nil, "readTimestamp rejects plain text")

  -- several tags on one line still collapse onto the same text
  local multi = lib.parseLrc("[00:01.00][00:09.00]same line", 0)
  ok(#multi == 2, "parseLrc expands multiple timestamps")
  ok(multi[1].text == "same line" and multi[2].text == "same line",
    "parseLrc keeps the text for both timestamps")

  -- credits after a timestamp are metadata, lyrics that merely contain a colon are not
  ok(lib.isNetEaseMetaLine("[00:00.000] 作词: 田一龙"), "credit row detected")
  ok(lib.isNetEaseMetaLine("Composer: someone"), "latin credit row detected")
  ok(not lib.isNetEaseMetaLine("他说: 走吧"), "a lyric line with a colon is not a credit")
  ok(not lib.isNetEaseMetaLine("晚风吹过这条长街"), "a plain lyric line is not a credit")

  -- picker preview: first lines, no timestamps, no word markers, no credits
  local prev = lib.previewLines(
    "[00:00.00] 作词: 田一龙\n[00:12.00]晚风吹过\n[00:16.00]<00:16.00>灯火<00:16.40>摇晃",
    2)
  ok(prev == "晚风吹过 · 灯火摇晃", "previewLines: two lines, tags stripped, credits dropped")
  ok(lib.previewLines("", 2) == "", "previewLines: empty body")
end


print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
