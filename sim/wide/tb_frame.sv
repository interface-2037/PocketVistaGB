`timescale 1ns/1ps
// Whole-frame test of gbw_top: a scripted PPU (registers per line, window on some
// lines), random VRAM and centre picture. Dumps the second wide frame as the
// scaler would sample it; frame_model.py checks it.
module tb_frame;
  parameter DOCKED = 0, VIEW = 2, ISGBC = 0, CGBM = 0, ORIG = 1, GAME = 0;
  reg clk_ram = 0, clk_sys = 0;
  always #7.45 clk_ram = ~clk_ram;                 // 67.1 MHz
  always @(posedge clk_ram) clk_sys <= ~clk_sys;   // 33.55 MHz, same PLL

  reg [7:0] vram0[0:8191], vram1[0:8191], bgpd[0:63];
  reg [14:0] centre[0:23039];
  reg [7:0] lscx[0:143], lscy[0:143], lwx[0:143]; reg lwin[0:143];
  reg [7:0] LCDC, BGP;
  reg [511:0] bgpd_flat;
  integer k;
  initial begin
    $readmemh("build/vram0.hex", vram0); $readmemh("build/vram1.hex", vram1);
    $readmemh("build/bgpd.hex", bgpd);   $readmemh("build/centre.hex", centre);
    $readmemh("build/lscx.hex", lscx);   $readmemh("build/lscy.hex", lscy);
    $readmemh("build/lwx.hex", lwx);     $readmemh("build/lwin.hex", lwin);
    $readmemh("build/lcdc_bgp.hex", lb2);
    LCDC = lb2[0]; BGP = lb2[1];
    for (k = 0; k < 64; k = k + 1) bgpd_flat[8*k +: 8] = bgpd[k];
  end
  reg [7:0] lb2[0:1];
  reg [7:0] oamr[0:159], obpr[0:1];
  initial begin $readmemh("build/oam.hex", oamr); $readmemh("build/obp.hex", obpr); end
  // OAM written once, during the first vblank, one byte per ce (like DMA)
  reg oam_we = 0; reg [7:0] oam_addr = 0, oam_di = 0; integer on = 0;
  always @(posedge clk_sys) begin
    oam_we <= 0;
    if (ce && gl == 146 && on < 160) begin oam_we <= 1; oam_addr <= on; oam_di <= oamr[on]; on <= on + 1; end
  end

  // scripted PPU on clk_sys: 3648 clk_sys per GB line, 154 lines, ce every 8
  integer sc = 0, gl = 0; reg ce = 0;
  always @(posedge clk_sys) begin
    ce <= (sc % 8 == 7);
    if (sc == 3647) begin sc <= 0; gl <= (gl == 153) ? 0 : gl + 1; end else sc <= sc + 1;
  end
  wire vis   = gl < 144;
  wire [7:0] lyv = gl;
  wire mode3 = vis && sc >= 640 && sc < 2000;
  wire wena  = vis && lwin[gl[7:0]] && sc >= 900 && sc < 2000;
  wire [49:0] ppu = {wena, mode3, vis ? lwx[lyv] : 8'd0, BGP, LCDC, vis ? lscy[lyv] : 8'd0, vis ? lscx[lyv] : 8'd0, lyv};

  // LCD vsync as lcd.v makes it once locked: lcd line 37 of 264 = GB line 21.6,
  // high for 3 lcd lines (1.75 GB lines)
  reg sync_vs = 0;
  always @(posedge clk_ram) sync_vs <= (gl == 21 && sc >= 2190) || (gl == 22) || (gl == 23 && sc < 1100);

  // shadow VRAM and centre frame buffer models (1-cycle reads)
  wire [12:0] vaddr; reg [7:0] q0, q1;
  always @(posedge clk_sys) begin q0 <= vram0[vaddr]; q1 <= vram1[vaddr]; end
  wire [14:0] vb_addr; reg [14:0] vb_q;
  always @(posedge clk_ram) vb_q <= centre[vb_addr];

  wire fs, dk, de, hs, vs; wire [23:0] rgb;
  gbw_top dut (
    .clk_sys, .ce, .isGBC(ISGBC[0]), .isGBC_mode(CGBM[0]), .megaduck(1'b0), .lcd_on(1'b1),
    .ppu, .bgpd(bgpd_flat), .vram_addr(vaddr), .vram_q0(q0), .vram_q1(q1),
    .game_view(GAME[0]), .hide_y0(1'b1), .gate(1'b1), .oam_we, .oam_addr, .oam_di,
    .obp({obpr[1], obpr[0]}), .obpd(512'd0),
    .clk_ram, .sync_vs, .docked_req(DOCKED[0]), .view_size(VIEW[1:0]),
    .tint(1'b0), .originalcolors(ORIG[0]), .pal1(24'h0), .pal2(24'h0), .pal3(24'h0), .pal4(24'h0),
    .vb_addr, .vb_q, .frame_start(fs), .docked(dk), .de, .hs, .vs, .rgb);

  // sample like the scaler: once per 5-clock pixel (outputs change at sub 3)
  integer frames = 0, fo, nde = 0, nhs = 0;
  always @(posedge clk_ram) begin
    if (fs) begin
      frames = frames + 1;
      if (frames == 3) begin $fclose(fo); $display("de pixels %0d, hs %0d", nde, nhs); $finish; end
    end
    if (frames == 2 && dut.out.sub == 3'd0 && dut.out.px != 0) begin
      if (de) begin $fdisplay(fo, "%06h", rgb); nde = nde + 1; end
      if (hs) nhs = nhs + 1;
    end
  end
  initial fo = $fopen("build/frame.hex", "w");
  // phase check: centre row r must be read after GB line r was drawn, same GB frame
  integer d, dmin = 999, dmax = -1;
  always @(posedge clk_ram) if (frames == 2 && dut.out.sub == 3'd1 && dut.out.a_centre) begin
    d = (gl - (vb_addr / 160) + 154) % 154;
    if (d < dmin) dmin = d; if (d > dmax) dmax = d;
  end
  final begin
    $display("centre read lag in GB lines: min %0d max %0d", dmin, dmax);
    if (dmin < 1) $display("FAIL: a centre row was read before the PPU finished drawing it");
  end
endmodule
