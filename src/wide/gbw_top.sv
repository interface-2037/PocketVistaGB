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
  input  wire         map_wr,          // game write to the BG map area (gb.v tap)
  input  wire [10:0]  map_addr,
  input  wire         filter_en,       // hide stale map cells in the margins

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
    .rd_bgp (lt_bgp), .rd_ws (lt_ws), .rd_valid (lt_valid),
    .done (ln_done), .done_ly (ln_ly), .done_scx (ln_scx), .done_scy (ln_scy),
    .done_lcdc (ln_lcdc), .done_ws (ln_ws)
  );

  wire       ln_done;
  wire [7:0] ln_ly, ln_scx, ln_scy, ln_lcdc, ln_ws;
  wire       cell_fresh;

  gbw_cell_age cell_age (
    .clk (clk_sys), .ce, .lcd_on, .cgb (isGBC & isGBC_mode), .ly,
    .line_done (ln_done), .line_ly (ln_ly), .line_scx (ln_scx), .line_scy (ln_scy),
    .line_lcdc (ln_lcdc), .line_ws (ln_ws),
    .map_wr, .map_addr,
    .rd_addr (vram_addr[10:0]), .rd_ok (cell_fresh)
  );

  reg [2:0] filter_s = 3'd0;
  always @(posedge clk_sys) filter_s <= {filter_s[1:0], filter_en};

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

  gbw_bg_render render (
    .clk (clk_sys), .reset (1'b0), .start (start), .y (y_l), .width (w_l), .ox (ox_l), .busy,
    .isGBC, .isGBC_mode, .megaduck,
    .lt_addr, .lt_scx, .lt_scy, .lt_lcdc, .lt_bgp, .lt_ws, .lt_valid,
    .vram_addr, .vram_q0, .vram_q1, .bgpd_flat (bgpd),
    .cell_ok (~filter_s[2] | cell_fresh),
    .lb_we, .lb_addr (lb_x), .lb_data
  );

  // lcd_on into clk_ram
  reg [2:0] lcd_on_s = 3'd0;
  always @(posedge clk_ram) lcd_on_s <= {lcd_on_s[1:0], lcd_on};

  gbw_output out (
    .clk (clk_ram), .sync_vs, .docked_req, .view_size, .lcd_on (lcd_on_s[2]),
    .isGBC, .tint, .originalcolors, .pal1, .pal2, .pal3, .pal4,
    .vb_addr, .vb_q,
    .lb_clk (clk_sys), .lb_we, .lb_waddr ({bank_r, lb_x}), .lb_wdata (lb_data),
    .req_toggle, .req_y, .req_bank, .req_width, .req_ox,
    .frame_start, .docked, .de, .hs, .vs, .rgb
  );
endmodule
