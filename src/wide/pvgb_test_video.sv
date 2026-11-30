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

  // Active-area coordinates of the pixel that starts on the next clock edge
  wire       in_x = (px >= x0) && (px < x0 + w);
  wire       in_y = (ln >= y0) && (ln < y0 + h);
  wire [8:0] x    = px - x0;
  wire [8:0] y    = ln - y0;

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

  // Test pattern
  localparam [23:0] WHITE = 24'hFFFFFF, BLACK = 24'h000000, YELLOW = 24'hFFFF00,
                    CYAN = 24'h00FFFF, GREEN = 24'h00FF00, MAGENTA = 24'hFF00FF,
                    RED = 24'hFF0000, BLUE = 24'h0000FF, DGREY = 24'h303030,
                    MGREY = 24'h505050, DRED = 24'h600000;

  wire [8:0] cx0 = (w - 9'd160) >> 1;    // where the 160x144 game sits
  wire [8:0] cy0 = (h[8:0] - 9'd144) >> 1;

  function [23:0] bar_colour(input [2:0] i);
    case (i)
      3'd0: bar_colour = WHITE;   3'd1: bar_colour = YELLOW;
      3'd2: bar_colour = CYAN;    3'd3: bar_colour = GREEN;
      3'd4: bar_colour = MAGENTA; 3'd5: bar_colour = RED;
      3'd6: bar_colour = BLUE;    default: bar_colour = BLACK;
    endcase
  endfunction

  // bit boxes: 8 boxes of 8 px with a 2 px gap, starting at x = 8
  wire [8:0] bx   = x - 9'd8;
  wire [8:0] bsel = bx / 10;            // constant divide, small
  wire       bgap = (bx % 10) >= 8;
  wire       brow_ok = (x >= 8) && (bsel < 8) && !bgap;
  wire [2:0] bbit = 3'd7 - bsel[2:0];

  // colour bars: 8 equal bars across the width
  wire [2:0] bar_i = docked ? (x / 48) : (x / 40);

  reg [23:0] pat;
  always @(*) begin
    // background: 8x8 checker of two greys
    pat = (x[3] ^ y[3]) ? MGREY : DGREY;

    // centre 160x144 outline (yellow)
    if (((x == cx0 - 1) || (x == cx0 + 160)) && (y >= cy0 - 1) && (y <= cy0 + 144)) pat = YELLOW;
    if (((y == cy0 - 1) || (y == cy0 + 144)) && (x >= cx0 - 1) && (x <= cx0 + 160)) pat = YELLOW;

    // mode block: green = handheld 320x288, blue = docked 384x216
    if (x >= 8 && x < 40 && y >= 8 && y < 40) pat = docked ? BLUE : GREEN;
    // dock state block: white = docked (0x00B2 bit 0 = 1), dark red = not docked
    if (x >= 48 && x < 80 && y >= 8 && y < 40) pat = dock_state ? WHITE : DRED;
    // menu value: 2 boxes, white = bit set (msb first)
    if (y >= 8 && y < 16 && x >= 88 && x < 96)  pat = menu_mode[1] ? WHITE : BLACK;
    if (y >= 8 && y < 16 && x >= 98 && x < 106) pat = menu_mode[0] ? WHITE : BLACK;

    // row 1: number of 0x00B2 commands received (binary, msb left)
    if (y >= 48 && y < 56 && brow_ok) pat = dock_count[bbit] ? WHITE : BLACK;
    // row 2: last 0x00B2 parameter bits 7:0 (msb left)
    if (y >= 60 && y < 68 && brow_ok) pat = dock_raw[bbit] ? CYAN : BLACK;
    // row 3: frame counter (should count steadily)
    if (y >= 72 && y < 80 && brow_ok) pat = frame_cnt[bbit] ? GREEN : BLACK;

    // 1-pixel checkerboard, 64x32, top right: should look like even grey stripes-free texture
    if (x >= w - 72 && x < w - 8 && y >= 8 && y < 40) pat = (x[0] ^ y[0]) ? WHITE : BLACK;

    // colour bars along the bottom
    if (y >= h - 24 && y < h - 6) pat = bar_colour(bar_i);

    // moving red bar, 2 px wide, above the colour bars
    if (y >= h - 44 && y < h - 28 && (x == bar_x || x == bar_x + 1)) pat = RED;

    // 1-pixel white frame around the whole picture
    if (x == 0 || x == w - 1 || y == 0 || y == h[8:0] - 1) pat = WHITE;
  end

  // Registered outputs. They change only at the end of the first clock of each
  // pixel and then hold for the whole pixel (5 clocks, 8 for the last one), so
  // the 13.42 MHz video clock samples every pixel exactly once.
  always @(posedge clk) begin
    if (sub == 3'd0) begin
      de  <= in_x && in_y;
      hs  <= (px == HS_PX);
      vs  <= (ln == 0) && (px == 0);
      rgb <= (in_x && in_y) ? pat : 24'h0;
    end
  end

endmodule
