// gbw_patcher.sv - applies a per-game wide patch while the ROM downloads
// GPL-3.0-or-later. Part of the PocketVistaGB wide-mode extension.
//
// Sits between data_loader and the rest of the core (clk_sys). Every ROM word
// passes through two clocks later; when the cartridge header matches a game
// in the table and wide games are enabled, words listed in the patch table
// (gbw_patch_rom.svh, made by tools/ips2rom.py from the game's IPS file) are
// replaced byte by byte. The download is sequential and the table is sorted,
// so one pointer walks it. The header (0x134-0x14F) comes before any patched
// address, so a patch must not touch bytes below 0x150.
//
// With enable low, for any other ROM, and for the other downloads (BIOS,
// palettes, borders) the words pass through unchanged, two clocks later.

module gbw_patcher (
  input  wire        clk,
  input  wire        enable,          // menu: wide games on (sampled per write)
  input  wire        cart_download,
  input  wire        wr_in,
  input  wire [24:0] addr_in,         // byte address, even
  input  wire [15:0] data_in,         // [7:0] = byte at addr, [15:8] = addr+1
  output reg         wr_out = 1'b0,
  output reg  [24:0] addr_out,
  output reg  [15:0] data_out,
  output reg  [3:0]  game = 4'd0      // matched and patched game (0 = none)
);
`include "gbw_patch_rom.svh"

  // Known games: three header words (title start, version + header checksum,
  // global checksum).
  //   1: Super Mario Land 2 (UE, Rev 2): "MA", 02 11, FA EE
  localparam [15:0] G1_134 = 16'h414D, G1_14C = 16'h1102, G1_14E = 16'hEEFA;

  reg        dl_d = 1'b0;
  reg        s1 = 1'b0;
  reg [24:0] a1;
  reg [15:0] d1;
  reg        m134, m14c;
  reg [GBW_PATCH_ABITS-1:0] ptr = '0;
  reg [40:0] ent;

  wire [22:0] ent_addr = ent[40:18];
  wire [1:0]  ent_mask = ent[17:16];
  wire [15:0] ent_data = ent[15:0];
  wire        hit      = cart_download && (game != 4'd0) && (ent_addr == a1[23:1]);
  wire [15:0] merged   = { ent_mask[1] ? ent_data[15:8] : d1[15:8],
                           ent_mask[0] ? ent_data[7:0]  : d1[7:0] };

  always @(posedge clk) begin
    dl_d   <= cart_download;
    s1     <= wr_in;
    a1     <= addr_in;
    d1     <= data_in;
    ent    <= gbw_patch_entry(ptr);
    wr_out <= 1'b0;

    if (cart_download & ~dl_d) begin
      game <= 4'd0;
      m134 <= 1'b0;
      m14c <= 1'b0;
      ptr  <= '0;
    end else if (s1) begin
      wr_out   <= 1'b1;
      addr_out <= a1;
      data_out <= hit ? merged : d1;

      if (cart_download && a1[24:12] == 0) begin
        if (a1[11:0] == 12'h134) m134 <= (d1 == G1_134);
        if (a1[11:0] == 12'h14C) m14c <= (d1 == G1_14C);
        if (a1[11:0] == 12'h14E && enable && m134 && m14c && d1 == G1_14E) begin
          game <= 4'd1;
          ptr  <= gbw_patch_first(4'd1);
        end
      end

      if (hit)
        ptr <= ptr + 1'd1;
      else if (cart_download && game != 4'd0 && ent_addr < a1[23:1])
        ptr <= ptr + 1'd1;               // catch up (should not happen)
    end
  end
endmodule
