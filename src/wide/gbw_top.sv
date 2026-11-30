// gbw_top.sv - wide-mode renderer, clk_sys side, plus the output stage
// GPL-3.0-or-later. Part of the PocketVistaGB wide-mode extension.
//
// Everything here only reads the Game Boy: the PPU export bundle, the BG
// palette RAM and the shadow VRAM read port. Nothing feeds back into gb.v.

module gbw_top (
  // Game Boy side (clk_sys)
  input  wire         clk_sys,
  input  wire         ce,              // the ce given to video.v
  input  wire         isGBC,
  input  wire         isGBC_mode,
  input  wire         megaduck,
  input  wire         lcd_on,
  input  wire [49:0]  ppu,             // video.v wide_export
  input  wire [511:0] bgpd,            // video.v wide_bgpd
  output wire [12:0]  vram_addr,       // shadow VRAM read port (in gb.v)
  input  wire [7:0]   vram_q0,
  input  wire [7:0]   vram_q1,

  // per-game wide view (clk_sys; game_view and gate are synchronised here)
  input  wire         game_view,       // 200x180, sprites and HUD
  input  wire         hide_y0,
  input  wire         gate,            // margins shown (game in a level)
  input  wire         oam_we,          // OAM write tap (qualified with ce)
  input  wire [7:0]   oam_addr,
  input  wire [7:0]   oam_di,
  input  wire [15:0]  obp,             // {obp1, obp0}
  input  wire [511:0] obpd,            // video.v OBJ palette RAM

  // output side (clk_ram)
  input  wire         clk_ram,
  input  wire         sync_vs,
  input  wire         docked_req,
  input  wire [1:0]   view_size,
  input  wire         tint,
  input  wire         originalcolors,
  input  wire [23:0]  pal1, pal2, pal3, pal4,
  output wire [14:0]  vb_addr,
  input  wire [14:0]  vb_q,
  output wire         frame_start,
  output wire         docked,
  output wire         de,
  output wire         hs,
  output wire         vs,
  output wire [23:0]  rgb
);
  // video.v wide_export = {window_ena, mode3, wx, bgp, lcdc, scy, scx, ly}
  wire [7:0] ly   = ppu[7:0];
  wire [7:0] scx  = ppu[15:8];
  wire [7:0] scy  = ppu[23:16];
  wire [7:0] lcdc = ppu[31:24];
  wire [7:0] bgp  = ppu[39:32];
  wire [7:0] wx   = ppu[47:40];
  wire       mode3      = ppu[48];
  wire       window_ena = ppu[49];

  wire [7:0] lt_addr, lt_scx, lt_scy, lt_lcdc, lt_bgp, lt_ws;
  wire       lt_valid;

  gbw_line_regs line_regs (
    .clk (clk_sys), .ce, .lcd_on, .ly, .mode3, .window_ena,
    .scx, .scy, .lcdc, .bgp, .wx,
    .rd_addr (lt_addr), .rd_scx (lt_scx), .rd_scy (lt_scy), .rd_lcdc (lt_lcdc),
    .rd_bgp (lt_bgp), .rd_ws (lt_ws), .rd_valid (lt_valid)
  );

  // render requests from the output stage (one toggle per line; the values
  // beside it are stable for a whole line, so a 3-flop sync of the toggle is enough)
  wire              req_toggle, req_bank;
  wire signed [9:0] req_y;
  wire [8:0]        req_width;
  wire [7:0]        req_ox;
  reg  [2:0]        req_s = 3'd0;
  reg               start = 1'b0, bank = 1'b0;
  reg signed [9:0]  y_l;
  reg [8:0]         w_l;
  reg [7:0]         ox_l;
  always @(posedge clk_sys) begin
    req_s <= {req_s[1:0], req_toggle};
    start <= req_s[2] ^ req_s[1];
    if (req_s[2] ^ req_s[1]) begin
      y_l <= req_y; w_l <= req_width; ox_l <= req_ox; bank <= req_bank;
    end
  end

  wire        lb_we, busy;
  wire [8:0]  lb_x;
  wire [15:0] lb_data;
  reg         bank_r;
  always @(posedge clk_sys) if (start & ~busy) bank_r <= bank;

  // OAM snapshot, taken when LY becomes 0
  reg  [7:0] ly_d = 8'd0;
  reg        oam_frame = 1'b0;
  always @(posedge clk_sys) begin
    ly_d      <= ly;
    oam_frame <= (ly == 8'd0) && (ly_d != 8'd0);
  end
  wire [5:0]  oam_idx;
  wire [31:0] oam_q;
  gbw_oam_shadow oam_shadow (
    .clk (clk_sys), .oam_we, .oam_addr, .oam_di, .frame_start (oam_frame),
    .rd_idx (oam_idx), .rd_q (oam_q)
  );

  gbw_bg_render render (
    .clk (clk_sys), .reset (1'b0), .start (start), .y (y_l), .width (w_l), .ox (ox_l), .busy,
    .isGBC, .isGBC_mode, .megaduck,
    .lt_addr, .lt_scx, .lt_scy, .lt_lcdc, .lt_bgp, .lt_ws, .lt_valid,
    .vram_addr, .vram_q0, .vram_q1, .bgpd_flat (bgpd),
    .hud_en (game_view), .hud_y (10'sd154), .spr_en (game_view), .hide_y0,
    .obp0 (obp[7:0]), .obp1 (obp[15:8]), .obpd_flat (obpd), .oam_idx, .oam_q,
    .lb_we, .lb_addr (lb_x), .lb_data
  );

  // lcd_on, game_view and gate into clk_ram
  reg [2:0] lcd_on_s = 3'd0, gview_s = 3'd0, gate_s = 3'd0;
  always @(posedge clk_ram) begin
    lcd_on_s <= {lcd_on_s[1:0], lcd_on};
    gview_s  <= {gview_s[1:0], game_view};
    gate_s   <= {gate_s[1:0], gate | ~game_view};
  end

  gbw_output out (
    .clk (clk_ram), .sync_vs, .docked_req, .view_size, .lcd_on (lcd_on_s[2]),
    .game_view (gview_s[2]), .gate (gate_s[2]),
    .isGBC, .tint, .originalcolors, .pal1, .pal2, .pal3, .pal4,
    .vb_addr, .vb_q,
    .lb_clk (clk_sys), .lb_we, .lb_waddr ({bank_r, lb_x}), .lb_wdata (lb_data),
    .req_toggle, .req_y, .req_bank, .req_width, .req_ox,
    .frame_start, .docked, .de, .hs, .vs, .rgb
  );
endmodule
