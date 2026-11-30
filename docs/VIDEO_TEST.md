# PocketVistaGB video test build

Throwaway build that answers four hardware questions before the wide renderer is built
(design doc section 12, tests a to d). Branch `wide-video-test`.

## What changed
- Video clock 6.71 MHz -> **13.4218 MHz** (clk_ram / 5), PLL outputs 2 and 3.
- **Native** (the normal 160x144 picture) is sent on that clock: every Game Boy pixel is
  sampled twice and `video_skip` is raised on the second sample.
- **Wide test frame** from `src/wide/pvgb_test_video.sv`: 2128 clk_ram x 528 lines (exactly
  one Game Boy frame), 320x288 in scaler slot 2 or 384x216 in slot 3. It is a test pattern,
  not the game.
- **0x00B2 docked notification** handled in `core_bridge_cmd.v`.
- Menu **Video test**: Native / Auto (dock) / Wide 320x288 / Wide 384x216. Output switches
  only at a frame boundary.
- Core: `interface2037.PVGBTest`, platform `gbc` (uses your existing GBC BIOS and ROMs).

## Build and install
1. `cd src && quartus_sh --flow compile ap_core`
2. `python tools/package_test.py` -> `dist/PVGBTest_<date>.zip`
3. Unzip onto the SD card root, power-cycle the Pocket, open Game Boy Color > PVGBTest.

## Test pattern legend
![handheld](test_pattern_handheld.png) ![docked](test_pattern_docked.png)

- Big block, top left: **green** = 320x288 frame, **blue** = 384x216 frame.
- Next block: **white** = core thinks it is docked (last 0x00B2 bit 0 = 1), **dark red** = not docked.
- Two small boxes: the menu value in binary (Native 00, Auto 01, 320x288 10, 384x216 11).
- Row 1 (white boxes): how many 0x00B2 messages arrived, binary, most significant bit left.
- Row 2 (cyan): last 0x00B2 parameter, bits 7..0.
- Row 3 (green): frame counter, should count smoothly.
- Top right: 1-pixel checkerboard. It should look like a fine even texture with no stripes.
- Yellow outline: where the 160x144 game will sit. White 1-pixel border round the picture.
- Moving red bar above the colour bars: should glide smoothly with no tearing.

## Checks
| # | Check | Pass if |
|---|---|---|
| a | Video test = Wide 320x288 (handheld) | Pattern fills the screen, sharp square pixels, all 4 edges of the white border visible, no stripes or streaks |
| b | Video test = Native, same game as budude2's GBC core | Looks identical to budude2's core (take Memories screenshots of the same moment in both to compare) |
| c | Switch Native <-> 320x288 <-> 384x216 from the menu while a game runs | Picture changes size cleanly each time, the game keeps running, no hang or lasting garbage |
| d | Video test = Auto, then dock and undock (also boot while docked) | Block turns white when docked, frame turns blue/384x216 on the TV and back to green on undock; note row 1 and row 2 |
| e | 384x216 on the TV (docked) | Same as (a), on the TV |

Sim: `sim/run.sh` checks line and frame timing, that each wide pixel is sampled once, and
that Native delivers each of the 160 pixels exactly once on every line.
