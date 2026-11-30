# Per-game wide view: Super Mario Land 2

Generic wide mode (v0.2/v0.3) was dropped after hardware tests: margins drawn
from VRAM the game never meant to show are mostly stale or empty. From v0.4 the
core widens only games it has a patch for, and the patch makes the game keep
real map and objects in the margins.

## What the player sees

- Menu "Wide games": Off / On (default On). It is read when a ROM loads.
- A known game is patched in SDRAM just before it starts and shows a 200x180 view (8x on
  the Pocket's 1600x1440 screen, 10:9, scaler slot 4). The original 160x144
  picture is the centre, at offset (20, 18).
- Any other ROM, or Wide games Off, runs exactly like the original core.
- Docked output uses the same 200x180 view (the dock scales it).

## Super Mario Land 2 (Rev 2, "MARIOLAND2", header 02 11, global FA EE)

The game already keeps a 256x256 VRAM ring of map around the camera, so the
margins need no new map streaming. The IPS patch (`patches/sml2_rev2.ips`,
459 bytes) only changes:

- object windows: active +-120 x / +-104 y, spawn scan +-136, alive +-176;
- the sprite builder (bank 3 $7F00): 16-bit object range check and OAM keep
  ranges for the wide view; a piece outside the view gets Y = 0;
- the HUD window is moved off screen in levels (WY 136 -> 144); the core draws
  window-map row 0 as the HUD on the bottom 8 rows of the wide view;
- camera limits per level cell moved in by 20 x / 18 y so the view never shows
  past a cell edge, with the transition and trigger points shifted to match.

The wide margins are shown only while HRAM $FF9B is 4, 8 or 9 (playing,
paused, dying); other screens (map, title, menus) get black margins.

## Core pieces

- `src/wide/gbw_patcher.sv`: watches the ROM download for a known header.
  The Pocket writes saved menu values only after the data slots load, so the
  ROM is downloaded unchanged and the core is held in reset until the host's
  Reset Exit; then, if Wide games is On, the patch words are written into
  SDRAM (about 30 us) before the CPU starts. The patch table is built into the
  bitstream (`src/wide/gbw_patch_rom.svh`, from `tools/ips2rom.py`).
- `src/wide/gbw_oam_shadow.sv`: OAM copy, snapshotted at LY 0, for margin sprites.
- `src/wide/gbw_bg_render.sv`: margin rows add the HUD strip and a sprite pass
  (OAM 39 -> 0 by index, BG priority, DMG and CGB palettes, up to 16 sprites per
  row, no 10-per-line limit).
- `src/wide/gbw_output.sv`: 200x180 geometry (`game_view`), black margins when
  the game's state gate is closed.

Regenerate the table after changing a patch:

    python3 tools/ips2rom.py src/wide/gbw_patch_rom.svh 1:patches/sml2_rev2.ips

## Tests

- `sim/wide/run_patcher.sh base.gb patched.gb`: in the boot order (download,
  menu values, reset exit), SDRAM ends up equal to the
  IPS-patched ROM, and other ROMs pass through unchanged.
- `sim/wide/run_game.sh dumps...`: margin rows from real game dumps (VRAM, OAM,
  registers) match `game_model.py`.
- `sim/wide/run_frame.sh`: whole wide frames, including the 200x180 game view.

Not yet tested in the emulator or on hardware: pipes, screen transitions,
bosses, autoscroll and Space Zone.
