# Media Lyrics — Roadmap & Knowledge Base

Knowledge base for the media-lyrics plugin: the To-Do list we work from, the
research behind it (features seen in alternative lyric plugins — analyzed
without naming them), and design decisions worth remembering.

## To Do (priority order)

- [ ] **Show playback progress in the bar widget** — a thin progress bar in
      the bar chip. **DROPPED (status: probably won't implement)** — the bar
      capsule is one control tall, so a bar under the text is clipped, and
      `ui.progress` is a leaf node (no children / no z-order), so it cannot
      sit behind the text; the only working placement is beside the text,
      which adds visual noise. Revisit only if the host adds a background
      progress layer or a taller capsule.
- [ ] **Album cover in a capsule shape** — render the cover inside a capsule
      (rounded-rect) instead of a plain square; animated ring progress around
      it is a stretch goal. **DROPPED (status: probably won't implement)** —
      the cover is square (width = height), so a capsule (pill) needs a
      rectangular shape; `radius = COVER/2` on a square just makes a circle,
      not a capsule. Revisit only if the cover becomes rectangular.
- [ ] **Musixmatch / Spotify lyric sources** — the remaining network sources;
      both need API keys or OAuth tokens, so they can only ship as an opt-in
      "bring your own key" setting. (Every no-auth source we know of is done —
      see the checked entries below.) Reinforced by the 2026-11-28 ecosystem
      pass: a community fetch-helper plugin exists that proxies such APIs
      through its daemon — optionally delegate to it instead of embedding
      more HTTP clients here.
- [x] **Album cover as a dimmed panel background** — DONE in 1.3.0
      (opt-in `cover_background`): the art fills the panel behind the UI,
      dimmed via `opacity`, content stacked on top with a paint-only
      `translateY` (the fixed-size-column stack pattern). The host exposes no
      blur prop — the art is dimmed, not blurred. Uses plugin API 52
      (declarative compositing), same host release as the old floor.
- [x] **Cover `fit` modes** — DONE in 1.3.0: the four cover chips render with
      `fit = "contain"` (uncropped art); the cover-background image keeps
      `cover`. `fit` on `ui.image` is old API (catalog plugins at
      `plugin_api = 43` use it), so no feature-detect is needed.
- [ ] **Reorderable `source_order` (lyric source priority)** — **DROPPED
      (2026-11-28)**: closed by a host limitation found while designing the
      settings UI. Revisit only if the host exposes list reordering to
      plugins at our API floor (`plugin_api = 51`).
- [ ] **Sweep animations for the active line (plugin_api 52 transforms)** —
      deferred on purpose: the carousel render is static per frame and a
      transform-driven sweep needs its own budget pass (the 25 ms callback cap);
      revisit as a self-contained change.
- [x] **`ui.ring` position indicator (plugin_api 55)** — DONE in 1.2.0: the mini
      panel shows a track-position ring beside the text; shells without `ui.ring`
      keep the text-only layout (Noctalia 5.6.0 ships the API).
- [x] **Save `.lrc` export** — DONE in 1.2.0: "Save .lrc" in the panel footer
      writes `Track.lrc` next to a local audio file (path from `xesam:url`) or
      `Artist - Title.lrc` in `local_lyrics_dir` / the plugin data dir. An
      existing file is never overwritten; the notification carries a
      "Show in folder" button (`revealPath`, `openPath` fallback, plain toast on
      hosts that reject action options).
- [x] **Desktop overlay** — DONE in 1.2.0: `[[layer]] id="overlay"` full-screen
      click-through, keyboard-free surface (`layer = "top"`, all anchors,
      `exclusive_zone = -1`); karaoke word fill + up to 2 following lines,
      `overlay_anchor` bottom/center/top; the service owns visibility through
      `noctalia.layer.show/hide` (playing + lyrics present). Watchguard: 3
      consecutive render errors take the surface down quietly.
- [x] **Seek on progress-bar click** — the bar is now a `ui.slider`, the same
      control the shell's media tab uses: click to jump, drag to scrub. The
      "blocked" note was right about the mechanism (click handlers report no
      coordinates) but wrong about the conclusion — a slider does not need
      them, it owns its own pointer handling. Supersedes the third-party
      seek-bar contributions (#848).
- [x] **Persistent mini panel** — shipped: `panel-mini` declares
      `persistent = true`, so the pinned chip survives other panels opening
      (covers #747 without a fifth 640×640 preset).
- [x] **Karaoke centering + countdown** — the active line always sits on the
      vertical centre line (symmetric window around the cursor or the playing
      line): the first line starts centred on load, the anchor stays on the
      centre line through the track, and the last line returns to the centre
      at the end. The space this frees above the first line carries a 3-2-1
      countdown, shown only inside its 3-second window. DONE in 0.9.6
      (compact / medium / large; panel-mini untouched).
- [x] **Additional lyric sources** — **NetEase Cloud Music fallback DONE in
      0.9.1** (no-auth public endpoints, last in the chain); **embedded MPRIS
      `xesam:asText` DONE in 0.9.2** (zero-network, position 2: local →
      embedded → cache → LRCLIB → NetEase). LRCLIB stays the default with
      automatic fallback in the declared order.
- [x] **Clickable lyric lines** — click a line to seek the player to that
      timestamp (D-Bus `Seek` with offset = line time − current pos).
      DONE in 0.8.5 for synced lines (click + Return/Space on cursor).
- [x] **Compact mode with a pinnable surface** — a mini panel (cover + current
      line only) pinned to the desktop / bar. **DONE** — `panel-mini`
      (360×120, floating/center, `keyboard_focus=none` +
      `dismiss_on_outside_click=false` so it stays pinned): cover +
      title/artist + current lyric line. Selectable via `panel_size` = `mini`
      (widget + control-center tile open it).
- [x] **Preconfigured widget actions** — declare default gestures in
      plugin.toml (`[widget.actions]`) so the bar widget works out of the box
      without per-user gesture binding. DONE in 0.8.1, reworked in 0.9.0 to
      mirror the shell's built-in media widget (right click = play/pause,
      back/forward + wheel = prev/next, middle click = widget settings).
- [x] **Widget size setting** — panel size presets instead of a fixed panel:
      DONE in 0.8.7 — `panel_size` select (compact 440×440, medium
      520×520, large 640×640), four `[[panel]]` entries share one
      panel.luau; widget + control-center tile open the selected preset.
      (Host has no dynamic panel resize API — presets are the supported way.)
      Visible lines are derived per preset from the measured area (0.9.7:
      9 / 12 / 16).

- [x] **Desktop widget** — the now-playing / lyrics view as a `[[desktop_widget]]`
      tile: pinned to the wallpaper, visible on the lockscreen, independent of any
      panel surface. This is what "a pinnable surface" really needed — a persistent
      panel still disappears when no panel surface is up. DONE in 0.9.8; available at
      `plugin_api 20`, so no API bump was needed. Live-verified on Noctalia 5.2.0
      together with `onAudioSpectrum` (the audio chip) and node tooltips.
- [x] **The desktop widget sizes itself to its box** — SOLVED in 1.3.0. The
      `desktopWidget.*` binding still has no size getter (render /
      setWantsSecondTicks / setNeedsFrameTick / setVisible, verified in the host's
      `plugin_bindings.cpp`), but the widget editor stores `box_width` /
      `box_height` per instance in the host's `desktop_widgets` config, and
      `noctalia.getSetting("desktop_widgets")` reads it on every supported host
      (same route `saved-desktop-widgets` uses). The layout pins to
      `box - 2 * background_padding`; auto-size boxes (0) keep the content-sized
      layout.
- [x] **A narrow box wraps the track title onto two lines**, which made the header
      taller — MITIGATED in 1.3.0: with a fixed box the tree height is pinned to the
      box, so the title wrap no longer changes the widget's size. Auto-size mode
      still grows with the wrapped header (inherent: a label cannot be measured
      before layout).

## Host behaviour worth remembering (verified on Noctalia 5.2.0)

Hard-won facts about the host, kept here so they are not re-discovered.

- **`%r`, `%n` and `%t` are not character classes in this pattern dialect.** They
  degrade to the literal letters r, n and t, so `[%r%n%t]+` silently means `[rnt]+`
  and `gsub` strips every r, n and t out of the text — "The Chemical Brothers"
  renders as "The Chemical B o he s". It hid for a long time because Cyrillic
  contains none of those letters. Use real escapes (`[\r\n\t]`) or `%c` / `%s`.
- **The host does not wrap a `ui.label`.** A line that does not fit runs off the
  node and used to widen the whole widget; the text has to be broken in Lua. It does
  wrap when the *box* is narrower than the text — which is why a narrow desktop
  widget shows a two-line title.
- **A tile with no fixed size is the content plus `2 × background_padding`**, and the
  content is centred inside the tile. Equal insets on all four sides therefore come
  from leaving `box_width` / `box_height` at 0; pinning a larger box centres the same
  content with wider margins, and pinning a smaller one is what makes a band appear
  to jump.
- **`ui.box` honours width and height** — the cover placeholder is a 56×56 box — but a
  box does not render a column, or a list of labels, inside it: it comes out empty.
  Do not use one as a fixed-height wrapper.
- **A label's real height cannot be measured from Lua.** A layout that predicts it
  drifts by that error times the number of rows, which is invisible with one row and
  obvious with five. Prefer a fixed number of equal slots over an arithmetic reserve.
- **The host disables a plugin desktop widget after repeated failures** ("disabled
  after repeated timeouts"), and the reason is in `~/.cache/noctalia/noctalia.log` as
  a `[luau] … call to 'update' failed:` line naming the file, line and message.

## Research: what alternative lyric plugins do (and what to borrow)

Analysis performed 2026-09-01 against 4 published lyric/media plugins. Each
idea below is tagged with effort (S/M/L) and fit for our architecture.
Second pass 2026-11-28 (5 published plugins + host 5.5/5.6 releases): its
outcomes live in the To Do list (cover background, cover `fit` modes,
fetch-helper note) and the 5.6.0 pitfalls section.

### Lyric sources & parsing

| Idea | Effort | Notes |
| --- | --- | --- |
| Multiple sources (NetEase, Musixmatch, QQMusic, Kugou, Apple Music, Spotify…) with per-source selection UI | L | **PARTIAL** — NetEase (0.9.1) + embedded MPRIS (0.9.2) done; Musixmatch/Spotify still need keys. Each source is a separate HTTP client + parser; keep the normalized-line model so the panel never changes. |
| "Choose lyrics" selector panel when LRCLIB returns several candidates | M | **DONE in 0.9.4 (variants picker)** — header button always visible while a track plays; the service fetches LRCLIB search candidates on demand (`openLyricChoices`) without touching the playing lyrics; picking applies via `acceptLyrics` and the list is kept in the snapshot so variants can be switched repeatedly; a "Default" row restores the automatic chain (`chooseLyrics` index 0). |
| Embedded MPRIS lyrics (`xesam:asText`) as a zero-network source | S | **DONE in 0.9.2** — direct player-Metadata query (aggregator doesn't forward the field), chain position 2. Few players ship it today. |
| Romanization + translation layers per line | L | Only relevant for CJK/other scripts; requires source support. |

### Rendering & interaction

| Idea | Effort | Notes |
| --- | --- | --- |
| Per-character karaoke gradient (word/char progress fill) | M | We already track line progress; per-char needs char timestamps (LRC word tags) or even distribution. |
| Animated line transitions (fade, cascade, wave, typewriter, blink) | M | Our carousel is static-render; a transition timer needs the host-tick problem solved (see below). |
| Double-line mode: translation/romanization under the original | L | Source data must provide it (see sources above). |
| Bar widget showing the current line (inline, click → panel) | S | **DONE in 0.9.2** — optional `show_lyric_line` widget setting (`Title · current line` while synced lyrics are ready; falls back to artist). |
| Active line always centred (karaoke scroll) | S | **DONE in 0.9.6** — symmetric window around the anchor (cursor while scrolling, else the playing line), balanced `flexGrow` springs; first line starts centred, last returns to the centre, countdown in the freed space. |
| Player allowlist/blocklist (multiple players) | M | **DONE** — `player_allowlist`/`player_blocklist` settings; falls back to the first allowed player from `GetPlayers` when the active one is filtered. |
| Scroll gestures on the panel (volume/seek) | M | **BLOCKED by host** — `onScroll` is only a bar-widget global callback, not a panel ui-node prop; panel nodes (row/column/box) have no scroll handler. |

### Engineering pitfalls worth remembering

- **The host never calls `update()`/`onFrameTick` on `[[panel]]`** (probe
  verified: `update() calls: 1`, `onFrameTick calls: 0`). Any animation must
  be driven from data arriving in `noctalia.state.watch(...)` — the service
  publishes a snapshot every 150 ms, and the panel computes deltas from
  `noctalia.nowMs()`.
- **`textAlign` is not honored for labels** in stretched boxes; the host
  centers. Use `ui.button` + `variant="ghost"` + `contentAlign="start"` +
  fixed `width` to pin text left (community pattern).
- **`justify="center"` is ignored on a stretched `ui.column`** — centre a
  block with two balanced `flexGrow` springs instead; and `align="center"`
  only takes effect on a node with a *fixed* height, not on a `flexGrow`
  slot.
- **Button nodes are retained by key**: changing `text` on a fixed key
  re-types glyphs in place and visibly overlaps old glyphs. Key per
  rendered slice (`key .. "-" .. text`) to force clean recreation.
- **Marquee capacity must be per-font-size**: `vwUnits(fs) = (TEXT_W − 26) / fs`,
  speed `MARQUEE_SPEED / fs`. A single fs13-derived constant made fs19 slices
  1.46× too wide → mid-travel wrap.
- **MPRIS metadata can contain embedded newlines** (`title = "A\nB"`); a
  `singleLine` sanitizer is mandatory before rendering, or rows wrap and
  overlap.
- **Integer button heights** (`math.floor(fs * 1.35 + 0.5)`) prevent
  subpixel overlap between adjacent text rows.
- **Measure text from the font file, not by pixel-probing glyphs** — the
  theme font is Noto Sans; read per-glyph advances from `NotoSans[wght].ttf`
  (fontTools). Pixel measurement at small sizes is unreliable, and a flat
  `charUnits` coefficient over-runs mixed-case text by ~30%.
- **An `int` setting without `min`/`max` gets the host's default 0..100
  slider** — the control cannot express negatives or large values, even
  though `getConfig` itself accepts them. Always declare the range.
- **Luau `return` must be the last statement in a block** — two `return`s is
  a syntax error that renders the panel blank (and `print` goes to /dev/null;
  debug via `noctalia.writeFile`).
- **Plugin settings are re-read on plugin restart, not on `config-reload`** —
  values read at parse time (e.g. the lyric timeline) only pick up a new
  offset after `plugins disable` + `enable`.
- **`[[layer]]` entries are real full-screen surfaces.** Manifest fields:
  `entry`, `layer` (layer-shell stratum: `bottom`/`top`/`overlay`…), `anchors`
  (list), `exclusive_zone`, `click_through`, `keyboard`. The entry script gets
  `update()` ticks (drive with `noctalia.setUpdateInterval(ms)`) and submits its
  tree through the global `layer.render(node)`. Runtime show/hide lives in ANY
  entry: `noctalia.layer.show(id)` / `noctalia.layer.hide(id)` (the id is the
  `[[layer]]` id). Verified live via a merged community plugin that draws a
  lyric overlay this way (1920×1080 layer, `click_through`, lazy surface).
- **Notification action buttons** (`noctalia.notify(title, body, opts)`): opts =
  `{ actions = { { id = "...", label = "..." } }, onAction = "globalFnName",
  context = <payload> }`. The handler is called BY ITS GLOBAL NAME
  (`function globalFnName(id, ctx)`) — a Lua closure in opts is not callable
  across the host boundary. Hosts older than API 56 reject opts: wrap the call
  in pcall and retry a plain toast (commit 19e06b7 pattern).
- **`[[setting]] type = "string_list"` exists** (seen in a merged community
  plugin: `default = []`, per-item add/remove UI). Candidate for a future
  `source_order` reorderable list (5.6.0 list settings support drag-and-drop).
- **A hyphen inside a Lua pattern is a QUANTIFIER, not a literal** (`ml-scen`
  matches `mscen`/`mlscen`, never `ml-scen`). Escape it: `ml%-scen`. Same class
  of trap as `%r`/`%n` above; it cost a red test run.

## Host behaviour worth remembering (verified on Noctalia 5.6.0)

- **Luau has no `goto` and no labels.** `luac -p` (PUC-Lua) accepts syntax the
  host's Luau parser rejects at load time — the plugin then fails to load with
  one log line and no other symptom (`serializeLrc` cost an hour that way).
  The test harness now greps for `goto `/`::label::` as a guard.
- **`ui.fillLabel` has no `maxLines`.** Unknown node props are ignored and
  warn on every render — 200 ms × every row floods `noctalia.log` and buries
  real warnings. Match props to the host node docs before adding them.
- **A duplicate plugin id shadows the dev copy.** A built-in `community` git
  source may publish the same `author/plugin` id; the daemon loads the
  manifest from `~/.local/state/noctalia/plugins/materialized/<source>/<plugin>/`
  while the file-watcher hot-reloads entry scripts from the dev tree — stale
  manifest (settings UI shows old settings) next to fresh code. The
  `community` source cannot be removed over IPC ("built-in plugin sources").
  Fix: copy the dev tree over the materialized export, then `plugins disable`
  + `enable`; a later `plugins update` re-exports the stale catalog copy, so
  re-copy after it. Symptom to recognize: `loaded plugin … (N entries)` with
  N lower than the manifest's entry count.
- **Measuring the desktop-widget layout without guessing.** `desktopWidget.*`
  exposes no geometry, and the host clamps nodes to the padded content box
  (a declared 544x416 image renders 518x396). To measure: `touch
  /tmp/ml-debug-geometry` — the widget then paints a magenta strip at the tree
  origin, a green strip after the transport, and a cyan border on the cover
  background; `grim` + a PIL scan of the PNG gives the tile rect, the content
  inset (measured: 13 px horizontal, 10 px vertical) and whether anything
  overflows. Full bleed needs a paint-only `scale` (~box/content), because the
  node size itself cannot exceed the content box.
- **Two instances of the same desktop widget cannot be told apart.** The Luau
  surface has no entry id and no output name, so every instance renders the box
  of the first one (sorted by id). Fixed-size mode therefore assumes one
  instance, or instances with equal boxes.
- **Change plugin settings through `noctalia msg config-set`, not by editing
  `settings.toml`** — the daemon rewrites that file and clobbers external
  edits. Path form: `config-set 'plugin_settings."author/plugin".key' value`.
  Settings are re-read per call in our service, so toggles apply live.

## Architecture

```
service.luau ──busctl──▶ dev.noctalia.Mpris (active player)
     │  150 ms POLL, publishes snapshot to noctalia.state["media"]
     ▼
panel.luau ──watch("media")──▶ header (cover | marquee title/artist | transport)
     │                        + progress bar + karaoke carousel
     ▼
widget.luau / shortcut.luau ──▶ panel-toggle IPC
```

- Panel presets share one `panel.luau`: `panel` (520×520, 12 lines),
  `panel-compact` (440×440, 9), `panel-large` (640×640, 16) — all floating
  and centered; `panel-mini` (360×120) is a separate pinned surface
  (`persistent = true` since 0.9.7). The row budget is derived from the
  measured lyrics area and the row pitch (29 px), not a hardcoded count —
  see `panel-rendering-pitfalls.md`.
- Service: pure Luau lyric client (LRCLIB `/api/get` → `/api/search`, NetEase
  fallback), LRC parser, local `.lrc` folder, on-disk cache, `offset_ms` timing
  shift.
- Zero external dependencies by design (no playerctl/python/GTK); runtime
  needs only `busctl` (MPRIS) and `curl` (lyric fetches).

## Release notes history

See [CHANGELOG.md](../media-lyrics/CHANGELOG.md).
