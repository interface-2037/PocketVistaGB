// gbw_output.sv - wide-mode output stage (clk_ram, 67.108864 MHz)
// GPL-3.0-or-later. Part of the PocketVistaGB wide-mode extension.
//
// Timing is the one proven on hardware by the wide-video-test build
// (pvgb_test_video.sv): 424 pixels of 5 clocks + 1 of 8 = 2128 clocks per line,
// 528 lines = exactly one Game Boy frame, re-aligned to the LCD vsync. The
// Pocket samples it at clk_ram / 5 = 13.4218 MHz.
//
//   handheld: 320x288, slot 2, 72 extra rows above/below, 80 columns each side
//   docked:   384x216, slot 3, 36 extra rows above/below, 112 columns each side
//
// The centre 160x144 is read from lcd.v's frame buffer (the pixels the real PPU
// drew, unchanged). Everything else comes from the margin line buffer that
// gbw_bg_render fills one line ahead.
//
// Frame phase: one wide line is 2128 / 7296 = 0.292 GB lines. The LCD vsync
// (lcd.v line 37 of 264) comes at GB line 21.6. Centre row 0 is shown on wide
// line 300 in both shapes, i.e. at GB line 21.6 + 87.5 = 109, and row 143 at
// GB line 151: every centre row is read after the PPU drew it (the read runs
// faster than the PPU, so it must start late) and before the next frame
// overwrites it. tb_frame checks this.
//
// The colour pipeline repeats lcd.v's (GBC colour LUT, original colours, DMG
// tint and grey) so both paths look the same.

module gbw_output (
  input  wire        clk,            // clk_ram
  input  wire        sync_vs,        // LCD vsync from lcd.v, rising edge = frame start
  input  wire        docked_req,     // shape for the next frame
  input  wire [1:0]  view_size,      // 1 Medium, 2/3 Full (0 Native is handled outside)
  input  wire        lcd_on,         // synchronised to clk
  input  wire        game_view,      // per-game view: 200x180 (slot 4), docked ignored
  input  wire        gate,           // per-game: margins shown only while 1 (synchronised)

  // colour settings, as given to lcd.v
  input  wire        isGBC,
  input  wire        tint,
  input  wire        originalcolors,
  input  wire [23:0] pal1, pal2, pal3, pal4,

  // centre: lcd.v frame buffer read (registered read, 1 clock)
  output reg  [14:0] vb_addr,
  input  wire [14:0] vb_q,

  // margin line buffer write side (clk_sys, from gbw_bg_render)
  input  wire        lb_clk,
  input  wire        lb_we,
  input  wire [9:0]  lb_waddr,       // {bank, x}
  input  wire [15:0] lb_wdata,

  // render requests: toggles once per line, the other values stay stable a line
  output reg         req_toggle,
  output reg  signed [9:0] req_y,
  output reg         req_bank,
  output reg  [8:0]  req_width,
  output reg  [7:0]  req_ox,

  output reg         frame_start,
  output reg         docked,         // shape of the current frame (selects the slot)
  output reg         de,
  output reg         hs,
  output reg         vs,
  output reg  [23:0] rgb
);

  localparam PX_TOTAL = 425, LN_TOTAL = 528, HS_PX = 4;
  // handheld / docked geometry
  localparam H_X0 = 64, H_W = 320, H_Y0 = 228, H_H = 288, H_M = 72, H_OX = 80;
  localparam D_X0 = 24, D_W = 384, D_Y0 = 264, D_H = 216, D_M = 36, D_OX = 112;
  // per-game 200x180: 20 columns each side, 18 rows above/below; centre row 0
  // stays on wide line 300 (282 + 18) like the other shapes
  localparam G_X0 = 124, G_W = 200, G_Y0 = 282, G_H = 180, G_M = 18, G_OX = 20;

  // ---------------------------------------------------------------- counters
  reg [2:0] sub = 0;
  reg [8:0] px  = 0;
  reg [9:0] ln  = 0;
  reg       sync_d = 0;
  wire last_px   = (px == PX_TOTAL-1);
  wire px_end    = last_px ? (sub == 3'd7) : (sub == 3'd4);
  wire sync_rise = sync_vs & ~sync_d;

  always @(posedge clk) begin
    sync_d      <= sync_vs;
    frame_start <= 1'b0;
    if (sync_rise) begin
      sub <= 0; px <= 0; ln <= 0; frame_start <= 1'b1;
    end else if (px_end) begin
      sub <= 0;
      if (last_px) begin
        px <= 0;
        if (ln == LN_TOTAL-1) begin ln <= 0; frame_start <= 1'b1; end
        else ln <= ln + 1'd1;
      end else px <= px + 1'd1;
    end else sub <= sub + 1'd1;
  end

  reg gv = 1'b0;
  always @(posedge clk) if (frame_start) begin docked <= docked_req & ~game_view; gv <= game_view; end

  wire [8:0] X0 = gv ? G_X0[8:0] : docked ? D_X0[8:0] : H_X0[8:0];
  wire [8:0] W  = gv ? G_W[8:0]  : docked ? D_W[8:0]  : H_W[8:0];
  wire [9:0] Y0 = gv ? G_Y0[9:0] : docked ? D_Y0[9:0] : H_Y0[9:0];
  wire [9:0] HH = gv ? G_H[9:0]  : docked ? D_H[9:0]  : H_H[9:0];
  wire [9:0] M  = gv ? G_M[9:0]  : docked ? D_M[9:0]  : H_M[9:0];
  wire [7:0] OX = gv ? G_OX[7:0] : docked ? D_OX[7:0] : H_OX[7:0];

  // ------------------------------------------- per-line values (at line start)
  reg        l_act;            // this line is inside the active rows
  reg [9:0]  l_row;            // row inside the wide frame
  reg        l_crow;           // this line shows a centre row
  reg [14:0] l_base;           // centre row * 160
  reg        l_vmask;          // row hidden by the view size

  wire [9:0] row_now  = ln - Y0;
  wire signed [10:0] y_now = $signed({1'b0, row_now}) - $signed({1'b0, M});
  wire [9:0] ln_next  = (ln == LN_TOTAL-1) ? 10'd0 : ln + 10'd1;
  wire [9:0] row_next = ln_next - Y0;

  always @(posedge clk) begin
    if (px == 0 && sub == 3'd0) begin
      l_act   <= (ln >= Y0) && (ln < Y0 + HH);
      l_row   <= row_now;
      l_crow  <= (y_now >= 0) && (y_now < 144);
      l_base  <= {y_now[7:0], 7'd0} + {2'd0, y_now[7:0], 5'd0};
      // Medium: handheld rows 36..251, docked all rows
      l_vmask <= (view_size == 2'd1) && !docked && !gv && ((row_now < 10'd36) || (row_now >= 10'd252));

      // ask for the next line's margin
      if ((ln_next >= Y0) && (ln_next < Y0 + HH)) begin
        req_y      <= $signed({1'b0, row_next}) - $signed({1'b0, M});
        req_bank   <= ln_next[0];
        req_width  <= W;
        req_ox     <= OX;
        req_toggle <= ~req_toggle;
      end
    end
  end
  initial req_toggle = 1'b0;

  // ------------------------------------------------------- margin line buffer
  reg [15:0] lb_mem [0:1023];
  always @(posedge lb_clk) if (lb_we) lb_mem[lb_waddr] <= lb_wdata;
  reg [9:0]  lb_raddr;
  reg [15:0] lb_q;
  always @(posedge clk) lb_q <= lb_mem[lb_raddr];

  // --------------------------------------------------------------- pipeline
  // sub 0 edge  : A  position, read addresses
  // sub 1 edge  :    RAMs register the addresses
  // sub 2 edge  : D  select centre or margin pixel, masks
  // sub 3/4 edge:    colour LUT reads (r and g, then b)
  // sub 0 edge  :    b ready (next pixel)
  // sub 1 edge  : C  final colour (of the previous pixel)
  // sub 3 edge  :    outputs change, held for the whole pixel
  reg        a_de, a_hs, a_vs, a_centre, a_vmask;
  wire [8:0] xw_now = px - X0;
  wire [8:0] xc_now = xw_now - {1'b0, OX};          // centre x (valid when in range)
  wire       in_x   = (px >= X0) && (px < X0 + W);
  // Medium: handheld columns 40..279, docked 64..319
  wire       vmask_x = (view_size == 2'd1) && !gv &&
                       (docked ? ((xw_now < 9'd64) || (xw_now >= 9'd320))
                               : ((xw_now < 9'd40) || (xw_now >= 9'd280)));

  always @(posedge clk) begin
    if (sub == 3'd0) begin
      a_de     <= in_x && l_act;
      a_hs     <= (px == HS_PX);
      a_vs     <= (ln == 0) && (px == 0);
      a_centre <= l_crow && (xw_now >= {1'b0, OX}) && (xw_now < {1'b0, OX} + 9'd160);
      a_vmask  <= l_vmask | vmask_x;
      vb_addr  <= l_base + {7'd0, xc_now[7:0]};
      lb_raddr <= {ln[0], xw_now};
    end
  end

  reg        d_de, d_hs, d_vs, d_black;
  reg [14:0] d_pix;
  always @(posedge clk) begin
    if (sub == 3'd2) begin
      d_de    <= a_de;
      d_hs    <= a_hs;
      d_vs    <= a_vs;
      d_pix   <= a_centre ? vb_q : lb_q[14:0];
      d_black <= ~a_de | a_vmask | (~a_centre & (lb_q[15] | ~lcd_on | ~gate));
    end
  end

  // colour LUT (same table as lcd.v), port A: r then b, port B: g
  wire [4:0] r5 = d_pix[4:0], g5 = d_pix[9:5], b5 = d_pix[14:10];
  wire [9:0] lut_a = (sub == 3'd4) ? {b5, b5} : {r5, r5};
  wire [7:0] lut_qa, lut_qb;
  dpram_dif #(10,8,10,8,"lcd_color_lut.mif") lut (
    .clock (clk), .address_a (lut_a), .q_a (lut_qa), .address_b ({b5, g5}), .q_b (lut_qb)
  );
  reg [7:0] r_lut, g_lut, b_lut;
  always @(posedge clk) begin
    if (sub == 3'd4) begin r_lut <= lut_qa; g_lut <= lut_qb; end
    if (sub == 3'd0) b_lut <= lut_qa;
  end

  wire [1:0] shade = d_pix[1:0];
  wire [7:0] grey  = (shade == 0) ? 8'd255 : (shade == 1) ? 8'd173 : (shade == 2) ? 8'd82 : 8'd0;
  reg  [23:0] col;
  always @(*) begin
    if (isGBC & !originalcolors) col = {r_lut, g_lut, b_lut};
    else if (isGBC)              col = {r5, r5[4:2], g5, g5[4:2], b5, b5[4:2]};
    else if (tint)               col = (shade == 0) ? pal1 : (shade == 1) ? pal2 : (shade == 2) ? pal3 : pal4;
    else                         col = {3{grey}};
  end

  reg        c_de, c_hs, c_vs;
  reg [23:0] c_rgb;
  always @(posedge clk) begin
    if (sub == 3'd1) begin
      c_de  <= d_de;
      c_hs  <= d_hs;
      c_vs  <= d_vs;
      c_rgb <= d_black ? 24'h0 : col;
    end
    if (sub == 3'd3) begin
      de  <= c_de;
      hs  <= c_hs;
      vs  <= c_vs;
      rgb <= c_de ? c_rgb : 24'h0;
    end
  end

endmodule
