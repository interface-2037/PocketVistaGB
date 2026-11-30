// PocketVistaGB: diagnostic wide video generator (throwaway test build).
//
// Runs on clk_ram (67.108864 MHz). One line = 424 pixels of 5 clocks + 1 pixel
// of 8 clocks = 2128 clocks; one frame = 528 lines = 1,123,584 clocks, which is
// exactly one Game Boy frame (70224 x 16). The pixel clock seen by the Pocket is
// clk_ram / 5 = 13.4218 MHz, so every 5-clock pixel is sampled exactly once.
//
// The frame is re-aligned to the LCD's vsync (sync_vs) so mode switches happen
// at the same instant for the Native and wide paths.
//
// docked = 0: 320x288 (scaler slot 2), docked = 1: 384x216 (scaler slot 3).
// The geometry is latched at the start of each frame.

module pvgb_test_video (
  input  wire        clk,
  input  wire        sync_vs,        // LCD vsync (clk domain), rising edge = frame start
  input  wire        docked_req,     // requested geometry, latched at frame start

  input  wire        dock_state,     // last 0x00B2 bit 0
  input  wire [7:0]  dock_count,     // number of 0x00B2 commands received
  input  wire [7:0]  dock_raw,       // last 0x00B2 parameter, bits 7:0
  input  wire [1:0]  menu_mode,      // current menu value, shown on screen

  output reg         frame_start,    // 1 clock at line 0, pixel 0
  output reg         docked,         // geometry of the current frame
  output reg         de,
  output reg         hs,
  output reg         vs,
  output reg  [23:0] rgb
);

  localparam PX_TOTAL = 425;           // pixels per line (last one is 8 clocks)
  localparam LN_TOTAL = 528;

  // Handheld 320x288
  localparam H_X0 = 64,  H_W = 320, H_Y0 = 120, H_H = 288;
  // Docked 384x216
  localparam D_X0 = 24,  D_W = 384, D_Y0 = 156, D_H = 216;
  localparam HS_PX = 4;                // hsync pixel (vsync is at pixel 0 of line 0)

  reg [2:0] sub = 0;
  reg [8:0] px  = 0;
  reg [9:0] ln  = 0;
  reg       sync_d = 0;

  wire last_px  = (px == PX_TOTAL-1);
  wire px_end   = last_px ? (sub == 3'd7) : (sub == 3'd4);
  wire sync_rise = sync_vs & ~sync_d;

  always @(posedge clk) begin
    sync_d      <= sync_vs;
    frame_start <= 1'b0;
    if (sync_rise) begin
      sub <= 0; px <= 0; ln <= 0;
      frame_start <= 1'b1;
    end else if (px_end) begin
      sub <= 0;
      if (last_px) begin
        px <= 0;
        if (ln == LN_TOTAL-1) begin ln <= 0; frame_start <= 1'b1; end
        else ln <= ln + 1'd1;
      end else px <= px + 1'd1;
    end else sub <= sub + 1'd1;
  end

  // Geometry of the current frame
  wire [8:0] x0 = docked ? D_X0[8:0] : H_X0[8:0];
  wire [8:0] w  = docked ? D_W[8:0]  : H_W[8:0];
  wire [9:0] y0 = docked ? D_Y0[9:0] : H_Y0[9:0];
  wire [9:0] h  = docked ? D_H[9:0]  : H_H[9:0];
  wire [5:0] bw = docked ? 6'd48 : 6'd40;      // colour bar width

  // Moving bar position (advances 1 px per frame)
  reg [8:0] bar_x = 0;
  reg [7:0] frame_cnt = 0;

  always @(posedge clk) begin
    if (frame_start) begin
      docked    <= docked_req;
      frame_cnt <= frame_cnt + 1'd1;
      bar_x     <= (bar_x >= w - 2) ? 9'd0 : bar_x + 1'd1;
    end
  end

  // ---------------------------------------------------------------------------
  // Pipeline (timing): every pixel lasts at least 5 clocks.
  //  sub 0 edge: stage A registers the pixel position (x, y, de, hs, vs) and
  //              steps small counters that replace x/10 and x/bar_width.
  //  next edge : stage B registers the comparison flags.
  //  next edge : stage C registers the pattern colour.
  //  sub 3 edge: outputs (de, hs, vs, rgb) all change together and then hold
  //              for the whole pixel, so the 13.42 MHz clock samples each once.
  // Every register-to-register path is a normal single-cycle path.
  // ---------------------------------------------------------------------------

  // Stage A
  reg       a_de, a_hs, a_vs;
  reg [8:0] a_x, a_y;
  reg [5:0] a_q10;            // x / 10
  reg [3:0] a_r10;            // x % 10
  reg [2:0] a_bar;            // x / bar width
  reg [5:0] a_barr;           // x % bar width
  wire      in_x = (px >= x0) && (px < x0 + w);
  wire      in_y = (ln >= y0) && (ln < y0 + h);

  always @(posedge clk) begin
    if (sub == 3'd0) begin
      a_de <= in_x && in_y;
      a_hs <= (px == HS_PX);
      a_vs <= (ln == 0) && (px == 0);
      a_x  <= px - x0;
      a_y  <= ln - y0;
      if (px == x0) begin
        a_q10 <= 0; a_r10 <= 0; a_bar <= 0; a_barr <= 0;
      end else begin
        if (a_r10 == 4'd9) begin a_r10 <= 0; a_q10 <= a_q10 + 1'd1; end
        else a_r10 <= a_r10 + 1'd1;
        if (a_barr == bw - 1) begin a_barr <= 0; a_bar <= a_bar + 1'd1; end
        else a_barr <= a_barr + 1'd1;
      end
    end
  end

  // Stage B: flags
  wire [8:0] cx0 = (w - 9'd160) >> 1;    // where the 160x144 game sits
  wire [8:0] cy0 = (h[8:0] - 9'd144) >> 1;
  wire [8:0] x = a_x, y = a_y;

  reg b_checker, b_outline, b_mode, b_dock, b_menu1, b_menu0;
  reg b_row1, b_row2, b_row3, b_box, b_fine, b_fine_on, b_bars, b_movbar, b_border;
  reg [2:0] b_bbit, b_bar;

  always @(posedge clk) begin
    b_checker <= x[3] ^ y[3];
    b_outline <= (((x == cx0 - 1) || (x == cx0 + 160)) && (y >= cy0 - 1) && (y <= cy0 + 144)) ||
                 (((y == cy0 - 1) || (y == cy0 + 144)) && (x >= cx0 - 1) && (x <= cx0 + 160));
    b_mode    <= (x >= 8)  && (x < 40)  && (y >= 8) && (y < 40);
    b_dock    <= (x >= 48) && (x < 80)  && (y >= 8) && (y < 40);
    b_menu1   <= (y >= 8)  && (y < 16)  && (x >= 88) && (x < 96);
    b_menu0   <= (y >= 8)  && (y < 16)  && (x >= 98) && (x < 106);
    // bit boxes: 8 boxes of 8 px, 10 px apart, starting at x = 10
    b_box     <= (a_q10 >= 1) && (a_q10 <= 8) && (a_r10 < 8);
    b_bbit    <= 3'd7 - (a_q10[2:0] - 3'd1);
    b_row1    <= (y >= 48) && (y < 56);
    b_row2    <= (y >= 60) && (y < 68);
    b_row3    <= (y >= 72) && (y < 80);
    b_fine    <= (x >= w - 72) && (x < w - 8) && (y >= 8) && (y < 40);
    b_fine_on <= x[0] ^ y[0];
    b_bars    <= (y >= h[8:0] - 24) && (y < h[8:0] - 6);
    b_bar     <= a_bar;
    b_movbar  <= (y >= h[8:0] - 44) && (y < h[8:0] - 28) && ((x == bar_x) || (x == bar_x + 1));
    b_border  <= (x == 0) || (x == w - 1) || (y == 0) || (y == h[8:0] - 1);
  end

  // Stage C: colour
  localparam [23:0] WHITE = 24'hFFFFFF, BLACK = 24'h000000, YELLOW = 24'hFFFF00,
                    CYAN = 24'h00FFFF, GREEN = 24'h00FF00, MAGENTA = 24'hFF00FF,
                    RED = 24'hFF0000, BLUE = 24'h0000FF, DGREY = 24'h303030,
                    MGREY = 24'h505050, DRED = 24'h600000;

  function [23:0] bar_colour(input [2:0] i);
    case (i)
      3'd0: bar_colour = WHITE;   3'd1: bar_colour = YELLOW;
      3'd2: bar_colour = CYAN;    3'd3: bar_colour = GREEN;
      3'd4: bar_colour = MAGENTA; 3'd5: bar_colour = RED;
      3'd6: bar_colour = BLUE;    default: bar_colour = BLACK;
    endcase
  endfunction

  reg [23:0] c_pat;
  always @(posedge clk) begin
    if      (b_border)            c_pat <= WHITE;                         // 1-px frame
    else if (b_movbar)            c_pat <= RED;                           // moving bar
    else if (b_bars)              c_pat <= bar_colour(b_bar);             // colour bars
    else if (b_fine)              c_pat <= b_fine_on ? WHITE : BLACK;     // 1-px checkerboard
    else if (b_row3 && b_box)     c_pat <= frame_cnt[b_bbit]  ? GREEN : BLACK;
    else if (b_row2 && b_box)     c_pat <= dock_raw[b_bbit]   ? CYAN  : BLACK;
    else if (b_row1 && b_box)     c_pat <= dock_count[b_bbit] ? WHITE : BLACK;
    else if (b_menu0)             c_pat <= menu_mode[0] ? WHITE : BLACK;
    else if (b_menu1)             c_pat <= menu_mode[1] ? WHITE : BLACK;
    else if (b_dock)              c_pat <= dock_state ? WHITE : DRED;     // white = docked
    else if (b_mode)              c_pat <= docked ? BLUE : GREEN;         // blue = 384x216
    else if (b_outline)           c_pat <= YELLOW;                        // game area
    else                          c_pat <= b_checker ? MGREY : DGREY;
  end

  // Outputs
  always @(posedge clk) begin
    if (sub == 3'd3) begin
      de  <= a_de;
      hs  <= a_hs;
      vs  <= a_vs;
      rgb <= a_de ? c_pat : 24'h0;
    end
  end

endmodule
