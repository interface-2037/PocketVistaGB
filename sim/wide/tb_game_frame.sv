`timescale 1ns/1ps
// Renders all 180 rows of a 200x180 per-game wide frame from a dump (VRAM,
// OAM, registers) and writes them like game_model.py does.
module tb_game_frame;
  logic clk = 0; always #5 clk = ~clk;
  logic [7:0] vram0[0:8191], oamb[0:159], regs[0:5];
  logic start = 0; logic signed [9:0] y; wire busy;
  wire [7:0] lt_addr; wire [12:0] vram_addr; logic [7:0] q0;
  wire lb_we; wire [8:0] lb_addr; wire [15:0] lb_data;
  wire [5:0] oam_idx; logic [31:0] oam_q;
  logic [15:0] lb[0:383];
  gbw_bg_render dut (.clk, .reset(1'b0), .start, .y, .width(9'd200), .ox(8'd20), .busy,
    .isGBC(1'b0), .isGBC_mode(1'b0), .megaduck(1'b0),
    .lt_addr, .lt_scx(regs[0]), .lt_scy(regs[1]), .lt_lcdc(regs[2]), .lt_bgp(regs[3]),
    .lt_ws(8'hFF), .lt_valid(1'b1),
    .vram_addr, .vram_q0(q0), .vram_q1(8'd0), .bgpd_flat(512'd0),
    .hud_en(1'b1), .hud_y(10'sd154), .spr_en(1'b1), .hide_y0(1'b1), .obp0(regs[4]), .obp1(regs[5]),
    .obpd_flat(512'd0), .oam_idx, .oam_q,
    .lb_we, .lb_addr, .lb_data);
  always_ff @(posedge clk) q0 <= vram0[vram_addr];
  always_ff @(posedge clk) oam_q <= {oamb[oam_idx*4+3], oamb[oam_idx*4+2], oamb[oam_idx*4+1], oamb[oam_idx*4]};
  always_ff @(posedge clk) if (lb_we) lb[lb_addr] <= lb_data;
  integer r, k, fo, cyc, maxcyc = 0;
  initial begin
    $readmemh("build/g_vram.hex", vram0); $readmemh("build/g_oam.hex", oamb); $readmemh("build/g_regs.hex", regs);
    fo = $fopen("build/g_out.txt", "w");
    for (r = 0; r < 180; r = r + 1) begin
      for (k = 0; k < 384; k = k + 1) lb[k] = 16'hFFFF;
      y = r - 18; @(posedge clk); start <= 1; @(posedge clk); start <= 0; cyc = 1;
      @(posedge clk); while (busy) begin @(posedge clk); cyc = cyc + 1; end
      if (cyc > maxcyc) maxcyc = cyc;
      @(posedge clk);
      for (k = 0; k < 200; k = k + 1)
        if (r >= 18 && r < 162 && k >= 20 && k < 180) $fwrite(fo, ".");
        else if (lb[k] === 16'hFFFF) $fwrite(fo, "?");
        else if (lb[k][15]) $fwrite(fo, "M");
        else $fwrite(fo, "%0d", lb[k][1:0]);
      $fwrite(fo, "\n");
    end
    $fclose(fo);
    $display("max cycles per row %0d", maxcyc);
    $finish;
  end
endmodule
