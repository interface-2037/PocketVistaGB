// gbw_patcher.sv - applies a per-game wide patch to the ROM in SDRAM
// GPL-3.0-or-later. Part of the PocketVistaGB wide-mode extension.
//
// The Pocket writes the saved menu values only after all data slots have
// loaded (APF boot steps 9-14), so the "Wide games" switch is not known while
// the ROM downloads. The ROM is therefore downloaded unchanged; this module
// only watches the header. If it matches a game in the table, the core is
// held in reset after the download until the host releases reset (Reset
// Exit, after the menu values are written). Then, if wide games are on, the
// words listed in the patch table (gbw_patch_rom.svh, made by
// tools/ips2rom.py from the game's IPS file) are written into SDRAM one by
// one, with byte masks, before the CPU starts. 170 words take about 0.2 ms.
//
// A later change of the menu switch applies at the next ROM load.

module gbw_patcher (
  input  wire        clk,
  input  wire        ce,              // ce_cpu: write timing as cart.v's dn_write
  input  wire        enable,          // menu: wide games on (sampled at reset exit)
  input  wire        run,             // host reset released (reset_n, synced)
  input  wire        cart_download,
  input  wire        wr_in,
  input  wire [24:0] addr_in,         // byte address, even
  input  wire [15:0] data_in,         // [7:0] = byte at addr, [15:8] = addr+1
  output wire        hold,            // keep the core in reset
  output wire        fix_act,         // SDRAM port belongs to the patcher
  output reg         fix_we = 1'b0,   // held for one ce period, like dn_write
  output reg  [22:0] fix_addr,        // word address
  output reg  [15:0] fix_data,
  output reg  [1:0]  fix_ds,          // [1] = byte at addr+1, [0] = byte at addr
  output reg  [3:0]  game = 4'd0      // patched game (0 = none)
);
`include "gbw_patch_rom.svh"

  // Known games: three header words (title start, version + header checksum,
  // global checksum).
  //   1: Super Mario Land 2 (UE, Rev 2): "MA", 02 11, FA EE
  localparam [15:0] G1_134 = 16'h414D, G1_14C = 16'h1102, G1_14E = 16'hEEFA;

  reg        dl_d = 1'b0;
  reg        m134 = 1'b0, m14c = 1'b0;
  reg [3:0]  matched = 4'd0;
  reg        pending = 1'b0, busy = 1'b0, phase = 1'b0;
  reg [GBW_PATCH_ABITS-1:0] ptr = '0;
  wire [40:0] ent = gbw_patch_entry(ptr);

  wire [22:0] ent_addr = ent[40:18];
  wire        ent_end  = (ent_addr == 23'h7FFFFF);

  assign hold    = pending | busy;
  assign fix_act = busy;

  always @(posedge clk) begin
    dl_d <= cart_download;

    if (cart_download & ~dl_d) begin
      // new ROM: forget the old game
      game    <= 4'd0;
      matched <= 4'd0;
      m134    <= 1'b0;
      m14c    <= 1'b0;
      pending <= 1'b0;
      busy    <= 1'b0;
      fix_we  <= 1'b0;
    end else if (cart_download) begin
      if (wr_in && addr_in[24:12] == 0) begin
        if (addr_in[11:0] == 12'h134) m134 <= (data_in == G1_134);
        if (addr_in[11:0] == 12'h14C) m14c <= (data_in == G1_14C);
        if (addr_in[11:0] == 12'h14E) matched <= (m134 && m14c && data_in == G1_14E) ? 4'd1 : 4'd0;
      end
    end else if (dl_d) begin
      pending <= (matched != 4'd0);
    end else if (pending && run) begin
      pending <= 1'b0;
      if (enable) begin
        busy  <= 1'b1;
        phase <= 1'b0;
        ptr   <= gbw_patch_first(matched);
      end
    end else if (busy && ce) begin
      if (!phase) begin
        if (ent_end) begin
          busy <= 1'b0;
          game <= matched;
        end else begin
          fix_we   <= 1'b1;
          fix_addr <= ent_addr;
          fix_ds   <= ent[17:16];
          fix_data <= ent[15:0];
          phase    <= 1'b1;
        end
      end else begin
        fix_we <= 1'b0;
        ptr    <= ptr + 1'd1;
        phase  <= 1'b0;
      end
    end
  end
endmodule
