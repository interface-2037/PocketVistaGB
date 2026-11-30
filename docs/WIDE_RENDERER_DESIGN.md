# Wide Game Boy renderer: design

Status: draft 2, 2026-11-30 (output stage built; hardware video tests (a)-(d) passed). Base: `budude2/openfpga-GBC` v1.4.0 (MiSTer Gameboy port, GPL).
Prototype RTL: `src/wide/`. Test: `sim/wide/run.sh` (Icarus Verilog + Python golden model).

## 1. Summary

The real PPU (`video.v`) stays exactly as it is and keeps drawing the 160x144 centre.
A separate **margin renderer** draws only the pixels around it, from a shadow copy of
VRAM and a per-line table of the PPU registers. A new **wide output stage** puts the two
together into a 320x288 (handheld) or 384x216 (docked) frame, which the Pocket scales 5x.
Native mode uses the original output path untouched.

Why not widen the PPU itself: `video.v` is cycle-accurate. Mode 3 length, STAT/IRQ timing,
VRAM/OAM access windows and sprite fetch stalls all come from its pixel counter. Drawing more
pixels there would change game-visible timing and break the "Native identical" rule. A
renderer that only reads copies cannot change anything the game sees.

## 2. Base repository

`spiritualized1997/openFPGA-GB-GBC` contains only a README (binaries in releases), no HDL.
The buildable source is **`budude2/openfpga-GBC`** (310 stars, last push 2026-04-13, GPL,
"ported from MiSTer-devel/Gameboy_MiSTer"). This design is written against that tree.

## 3. Block diagram

```
          clk_sys domain                                       clk_ram domain (67.1 MHz)
 CPU ──► video.v (unchanged PPU) ──lcd_data──► lcd.v vbuffer ──► centre pixels ─┐
   │        │ export bundle (read only)              ▲ read-address hook        │
   │        ▼                                        │                          ▼
   │   gbw_line_regs (144 x SCX/SCY/LCDC/BGP/winX)   │                   gbw_output: wide timing,
   │        │                                        │                   centre/margin mux, view mask,
   │        ▼                                        │                   colour pipeline (copy of lcd.v's)
   └─► gbw_shadow_vram ──► gbw_bg_render ──► line buffer (2 x 384 x 16, dual clock) ──┘
       (mirrors every VRAM write)  (+ phase B: sprite edge completion)
```

## 4. Output video timing

| | Native (unchanged) | Wide handheld | Wide docked |
|---|---|---|---|
| Scaler slot | 0: 160x144, 10:9 | 2: 320x288, 10:9 | 3: 384x216, 16:9 |
| Pocket scale | 10x | 5x (1600x1440) | 5x (1920x1080) |
| Pixel | 10 clk_ram | 5 clk_ram | 5 clk_ram |
| Line | 4256 clk_ram, 264 lines | 2128 clk_ram, 528 lines | 2128 clk_ram, 528 lines |
| H blank | 265 px | 105.6 px = 7.9 us | 41.6 px = 3.1 us |

- 2128 x 528 = 1,123,584 clk_ram cycles = exactly one GB frame (70224 x 16), so the output stays
  locked to the game at 59.73 Hz, like today. 2128 = 424 x 5 + 8: one long pixel per line, in
  h blank (the current core does the same with 16 cycles).
- `video_rgb_clock` must become 13.4218 MHz (clk_ram / 5). Native then sends each pixel for two
  rgb clocks with `video_skip` high on the second. **Hardware test needed.** Fallback: a
  glitch-free clock mux between 6.71 and 13.42 MHz, switched only while the menu is open.
- Both rates are far below the ~25 MHz / short-blank trouble zone in `pocket-learnings.md`.
- Slot switching reuses the mechanism the SGB border already uses (slot index in
  `video_rgb[23:13]` while DE is low).
- Docked/handheld: new handler for host command 0x00B2 in `core_bridge_cmd.v` (none today).
  Fallback: a menu option.

**Frame phase (no tearing in the centre).** A wide line is 2128 clk_ram = 0.292 GB lines,
so the wide output reads the centre about 3.4 times faster than the PPU draws it, and the
read has to start late. lcd.v's vsync (its line 37 of 264) comes at GB line 21.6. The
active rows start at wide line 228 (handheld) or 264 (docked), so centre row 0 is shown on
wide line 300 in both shapes: GB line 109. Row 143 is read at GB line 151, 7 lines after the
PPU drew it, and no row is read before it is drawn or after the next frame overwrites it.
`sim/wide/tb_frame.sv` measures this (lag 7 to 109 GB lines). Cost: the top of the picture
is about 48 GB lines (5 ms) later than in Native. vsync stays at wide line 0 as in the
tested build; only the active rows moved (from line 120 in the test build). That position
has not been seen on hardware yet.

## 5. View size (menu, persisted)

| Option | Handheld shown | Docked shown | Notes |
|---|---|---|---|
| Native | 160x144 at 10x | 160x144 (as today) | original path, slot 0 |
| Medium | 240x216 | 256x216 | no BG map repeats (map is 256 wide) |
| Full | 320x288 | 384x216 | repeats map columns/rows; meant for per-game patches |

Everything outside the chosen rectangle is the mask colour (black). Sizes are constants in
one file; tune them after the game tests (generic mode looked clean near 192x176 in planning).

## 6. Margin background rules (implemented in `gbw_bg_render.sv`)

- Pixel at centre coordinates (x, y), x = xw - ox. The real screen is x 0..159, y 0..143.
- Source line s = clamp(y, 0, 143): rows above use line 0 registers, rows below line 143.
- BG row = (y + SCY[s]) mod 256, BG column = (x + SCX[s]) mod 256: the map wraps like hardware.
- Tile map, tile data (signed/unsigned addressing), GBC attributes (bank, X/Y flip, palette),
  DMG BGP, LCDC.0 BG disable, GB-on-GBC palette path and Megaduck LCDC bit order all match
  `video.v` exactly. The pixel word has the same format as `lcd_data`, so the existing colour
  handling (GBC colour LUT, tints, original colours) applies unchanged.
- Window/HUD: the window is never widened. On a line where the window started at screen x ws:
  if ws = 0 the whole margin of that line is masked; otherwise margin pixels at x >= ws are
  masked (the window runs to the right edge). The same rule applies to extension rows using
  that line, so a bottom HUD on line 143 masks the rows below it instead of repeating it.
- A line that was not drawn with the LCD on is masked; while the LCD is off the whole margin
  is masked.
- Registers are sampled when mode 3 starts on each line. Mid-line register writes affect only
  the centre.

Cost: about 384 + 49 tiles x 4 = 580 clk_sys cycles per output row worst case; the budget is
1064 (one output line), so it renders row n+1 while row n is shown.

## 6b. Stale scenery filter (`gbw_cell_age.sv`, v0.3.0)

First hardware run (v0.2.0, SML2 at Medium): no bugs, but margins full of cells left over
from earlier in the level or never written (title screen, Tree Zone intro), and a stale
strip beside the cloud level. So each of the 2048 BG map cells now carries a time stamp:

- set when the cell is shown on the real screen (from each line's SCX/SCY/LCDC, up to the
  window start), or when the game writes it (either VRAM bank, tapped in `gb.v`);
- a margin cell is drawn only if it was on screen in the last 2 s or written in the last 4 s,
  otherwise it gets the mask colour;
- a scrubber sweeps all cells so the 7-bit time (2-frame units) never wraps to "fresh".

Cost: 2048 x 9 bits (2 M10K, the build had 8 left). Menu "Hide stale scenery" turns it off for
comparison. Test: `sim/wide/tb_cell_age.sv`, 400 frames against a model with true ages.
Limits: tiles whose graphics changed (not the map) are not tracked; a column streamed
ahead disappears again 4 s after it was written if the player stops before reaching it.

## 7. Sprites (phase B: edge completion)

Sprites stay inside the original screen. The only addition: a sprite that is **partly on the
real screen** gets its cut-off part drawn into the margin (at most 8 px sideways, 16 px up or
down). Sprites wholly off the real screen are never drawn, so parked sprites (OAM X = 0 or
>= 168, Y = 0 or >= 160) never appear.

- OAM shadow: mirror of OAM writes (CPU, DMA, savestate load), double-buffered with a snapshot
  at the start of line 0, so bottom rows (output during the next frame's first lines) still use
  the OAM that drew this frame.
- Per row: first 10 sprites in OAM order that cover the row (hardware rule), DMG X-priority or
  GBC index priority, OBJ-to-BG priority and the GBC BG attribute priority bit.
- Same budget: 40-entry scan + up to 10 x 3 fetches fit alongside the BG pass.

## 8. Colour, SGB and display modes

- SGB palettes or border active: wide mode falls back to Native (SGB colours only cover
  160x144). Say so in the release notes.
- `gbw_output` carries its own copy of `lcd.v`'s colour pipeline and LUT (1 M10K). Needed
  because the LUT needs 4 cycles per pixel and a wide pixel is 5; keeping it separate leaves
  `lcd.v` untouched.
- APF display modes (LCD grid, etc.) were tuned for 160x144; check them at 5x in testing.

## 9. Files

New (all in `src/wide/`, so upstream merges stay easy):

| File | Role | State |
|---|---|---|
| `gbw_bg_render.sv` | margin BG renderer | written, passes golden-model test |
| `gbw_line_regs.sv` | per-line register table | written, not yet simulated with the PPU |
| `gbw_shadow_vram.sv` | 2 x 8 KB VRAM mirror (write side on `clk_cpu`, the same gated clock as the real VRAM, so it stores exactly what VRAM stores) | written (wraps the core's `dpram`) |
| `gbw_output.sv` | wide timing, centre/margin mux, view mask, colour | written, passes whole-frame test |
| `gbw_sprites.sv` | phase B sprite edge completion | to do |
| `gbw_top.sv` | wrapper: line table, renderer, request crossing, output | written, passes whole-frame test |

Hooks in upstream files (small, marked `// WIDE HOOK`):

| File | Change |
|---|---|
| `video.v` | one read-only export bundle (ly, mode3, window_ena, SCX, SCY, LCDC, BGP, WX) and the 64 BG palette bytes as a flat bus (OAM taps come with phase B) |
| `gb.v` | pass the bundle out; instantiate the shadow VRAM on the real VRAM's write signals and savestate VRAM writes |
| `lcd.v` | the vbuffer read address comes from the wide output while wide mode is on |
| `core_top.sv` | instantiate `gbw_top`, 13.42 MHz rgb clock, video mux, slot select, menu bits |
| `core_bridge_cmd.v` | 0x00B2 docked notification |
| `mf_pllbase` | outclk_2/3 to 13.4218 MHz (and 90 degrees) |
| `video.json`, `interact.json` | slots 2 and 3; "View size" list (persist) |

Resource estimate: shadow VRAM 16 M10K, line buffers 2, line table 1, colour LUT 1, OAM
shadow in MLABs: about 20 M10K and 1-2k ALMs.

First fit of the fork (wide-video-test, Quartus 25.1 Lite, 2026-11-30): M10K 279/308 (29 free),
ALMs 9,561/18,480 (52%), DSP 11/66, PLLs 2/4. So the ~20 M10K fits with under 10 spare.
Reserve lever: `lcd.v` declares `vbuffer[32768]` x 15 bits for 23,040 used entries; sizing it
to 24,576 would free roughly 14-15 M10K. That edits an upstream file and needs a check that the
write pointer never passes 23,040, so use it only if the budget runs out (e.g. for sprites).

## 10. Proving Native is identical

1. Structural: with wide off, every hook is a pass-through (read-only taps, a mux that selects
   the original address). `video.v`, `sprites.v` and the CPU see no new inputs.
2. Hardware: Pocket screenshots of the same savestate in the original core and in the fork,
   Native mode, compared byte for byte (Tetris title, SML2 level, a GBC game).
3. Timing: the 13.42 MHz + `video_skip` change is the only Native-path change; test (b) covers it.

## 11. Known limits of generic mode

- Columns the game has not streamed yet show stale map data; that is why Medium exists.
- Margins read VRAM at output time, not draw time. Bottom rows are output during the next
  vblank, so a tile column or animation the game updates then can appear one frame early at
  the very bottom of the margin.
- Raster splits done with SCX/SCY (not the window) are extended as if they were scenery.
- Per-line GBC palette changes use the current palette, not the one at draw time.

## 12. Tests

- `sim/wide/run.sh`: margin renderer against the Python model, 1,600 random lines.
- `sim/wide/run_frame.sh`: whole wide frames from `gbw_top` with a scripted PPU (per-line
  scroll, a part-width window, a full-width bottom HUD), checked pixel for pixel against
  `frame_model.py` in 5 configurations (handheld/docked, Medium/Full, DMG/GBC, colour LUT),
  plus the frame phase. Planted bugs in the LUT timing, centre bounds, row phase and line
  buffer bank all fail it.
- Not covered by simulation: the hooks inside `gb.v`, `video.v`, `core_top.sv` (checked for
  syntax only, the full core has VHDL parts), the real PPU's mode-3 timing, Quartus timing.

Hardware video tests, all passed on 2026-11-30 (wide-video-test build c6a28d6):

(a) 13.4218 MHz rgb clock, 2128 x 528 timing, 320x288 slot. (b) Native 160x144 sent at 13.42
MHz with `video_skip`. (c) Runtime switch between slots 0, 2 and 3. (d) 0x00B2 docked
notification on dock/undock. Also 384x216 on a TV.
