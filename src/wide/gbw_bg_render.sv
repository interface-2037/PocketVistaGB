// gbw_bg_render.sv - wide-mode margin background renderer
//
// Part of the Game Boy wide-mode extension. GPL-3.0-or-later, like the core
// it extends (budude2/openfpga-GBC, from MiSTer Gameboy by Till Harbaum et al.).
//
// Renders one output row of the wide frame into a line buffer, but only the
// pixels the real PPU does not draw (everything outside the 160x144 centre).
// It reads a shadow copy of VRAM and the per-line register table, so it
// never touches the CPU-visible PPU, its timing or its VRAM port.
//
// Coordinates: x, y are "centre coordinates": the real screen is x 0..159,
// y 0..143. The wide frame column xw maps to x = xw - ox.
// Rows above the screen use line 0's registers, rows below use line 143's.
// The 256x256 BG map wraps naturally (8-bit row and column arithmetic).
//
// Line buffer word: [15] = masked (draw mask colour), [14:0] = pixel in the
// same format as video.v's lcd_data (DMG: 2-bit shade, GBC: RGB555).

module gbw_bg_render (
  input  logic              clk,
  input  logic              reset,
  input  logic              start,        // 1-cycle pulse: render row `y`
  input  logic signed [9:0] y,            // row in centre coordinates
  input  logic [8:0]        width,        // wide frame width (<= 384)
  input  logic [7:0]        ox,           // wide column of centre x = 0
  output logic              busy,

  input  logic              isGBC,
  input  logic              isGBC_mode,
  input  logic              megaduck,

  // per-line register table, 1-cycle read latency
  output logic [7:0]        lt_addr,
  input  logic [7:0]        lt_scx,
  input  logic [7:0]        lt_scy,
  input  logic [7:0]        lt_lcdc,
  input  logic [7:0]        lt_bgp,
  input  logic [7:0]        lt_ws,        // window start x on that line, 8'hFF = none
  input  logic              lt_valid,     // line was drawn with the LCD on

  // shadow VRAM, 1-cycle read latency, both banks at the same address
  output logic [12:0]       vram_addr,
  input  logic [7:0]        vram_q0,
  input  logic [7:0]        vram_q1,

  input  logic [511:0]      bgpd_flat,    // GBC BG palette RAM, byte i at [8*i +: 8]

  // map cell filter (gbw_cell_age): queried with vram_addr[10:0] in S_MAP,
  // answer valid in S_LO. A stale cell is drawn in the mask colour.
  input  logic              cell_ok,

  output logic              lb_we,
  output logic [8:0]        lb_addr,
  output logic [15:0]       lb_data
);

  typedef enum logic [2:0] {S_IDLE, S_LT, S_LTL, S_PIX, S_MAP, S_LO, S_HI, S_HIL} state_t;
  state_t st;

  // latched line state
  logic signed [9:0] yl;
  logic [7:0] scx, row, lcdc, bgp, ws;
  logic       valid, in_rows;
  logic [8:0] xw;

  // tile cache
  logic       cache_ok;
  logic [4:0] cache_col;
  logic [7:0] tile, attr, lo, hi;
  logic       bank, cache_stale;

  // LCDC fields (megaduck remaps bits, as in video.v)
  wire map_sel      = megaduck ? lcdc[2] : lcdc[3];
  wire data_sel     = lcdc[4];
  wire bg_ena       = (megaduck ? lcdc[6] : lcdc[0]) | (isGBC & isGBC_mode);
  wire cgb          = isGBC & isGBC_mode;

  // current pixel
  wire signed [9:0] x = $signed({1'b0, xw}) - $signed({2'b0, ox});
  wire in_centre    = in_rows & (x >= 0) & (x < 160);
  wire [7:0] col    = x[7:0] + scx;
  wire masked_win   = (ws != 8'hFF) & ((ws == 8'd0) | (x >= $signed({2'b0, ws})));
  wire masked       = ~valid | masked_win;

  // tile fetch addresses (same layout as video.v vram_addr)
  wire [2:0] tline_q  = (cgb & vram_q1[6]) ? ~row[2:0] : row[2:0];   // during S_LO, attr = vram_q1
  wire [2:0] tline    = (cgb & attr[6])    ? ~row[2:0] : row[2:0];
  wire       a12_q    = ~data_sel & ~vram_q0[7];
  wire       a12      = ~data_sel & ~tile[7];

  always_comb begin
    case (st)
      S_LO:    vram_addr = {a12_q, vram_q0, tline_q, 1'b0};
      S_HI:    vram_addr = {a12,   tile,    tline,   1'b1};
      default: vram_addr = {2'b11, map_sel, row[7:3], col[7:3]};
    endcase
  end

  // pixel colour
  wire [2:0] px     = col[2:0];
  wire [2:0] bitn   = (cgb & attr[5]) ? px : 3'd7 - px;
  wire [1:0] cidx   = {hi[bitn], lo[bitn]};
  wire [1:0] shade  = (~bg_ena | cidx == 2'd0) ? bgp[1:0] :
                      (cidx == 2'd1) ? bgp[3:2] :
                      (cidx == 2'd2) ? bgp[5:4] : bgp[7:6];
  wire [5:0] pi     = isGBC_mode ? {attr[2:0], cidx, 1'b0} : {3'd0, shade, 1'b0};
  wire [7:0] pal_lo = bgpd_flat[{pi, 3'b000} +: 8];
  wire [7:0] pal_hi = bgpd_flat[{pi | 6'd1, 3'b000} +: 8];
  wire [14:0] pix   = isGBC ? {pal_hi[6:0], pal_lo} : {13'd0, shade};

  assign busy = (st != S_IDLE);

  always_ff @(posedge clk) begin
    lb_we <= 1'b0;
    if (reset) begin
      st <= S_IDLE;
    end else begin
      case (st)
        S_IDLE: if (start) begin
          yl      <= y;
          lt_addr <= (y < 0) ? 8'd0 : (y > 143) ? 8'd143 : y[7:0];
          st      <= S_LT;
        end
        S_LT: st <= S_LTL;                       // table read in flight
        S_LTL: begin
          scx      <= lt_scx;
          row      <= yl[7:0] + lt_scy;
          lcdc     <= lt_lcdc;
          bgp      <= lt_bgp;
          ws       <= lt_ws;
          valid    <= lt_valid;
          in_rows  <= (yl >= 0) & (yl < 144);
          xw       <= 9'd0;
          cache_ok <= 1'b0;
          st       <= S_PIX;
        end
        S_PIX: begin
          if (xw >= width) begin
            st <= S_IDLE;
          end else if (in_centre) begin
            xw <= {1'b0, ox} + 9'd160;           // skip the real screen
          end else if (masked) begin
            lb_we   <= 1'b1;                     // no fetch needed
            lb_addr <= xw;
            lb_data <= 16'h8000;
            xw      <= xw + 9'd1;
          end else if (!cache_ok || cache_col != col[7:3]) begin
            st <= S_MAP;
          end else begin
            lb_we   <= 1'b1;
            lb_addr <= xw;
            lb_data <= cache_stale ? 16'h8000 : {1'b0, pix};
            xw      <= xw + 9'd1;
          end
        end
        S_MAP: st <= S_LO;                       // map + attribute read in flight
        S_LO: begin
          tile <= vram_q0;
          attr <= cgb ? vram_q1 : 8'd0;
          bank <= cgb & vram_q1[3];
          cache_stale <= ~cell_ok;
          st   <= S_HI;
        end
        S_HI: begin
          lo <= bank ? vram_q1 : vram_q0;
          st <= S_HIL;
        end
        S_HIL: begin
          hi        <= bank ? vram_q1 : vram_q0;
          cache_ok  <= 1'b1;
          cache_col <= col[7:3];
          st        <= S_PIX;
        end
        default: st <= S_IDLE;
      endcase
    end
  end

endmodule
