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

  // per-game options (0 = generic mode: BG only)
  input  logic              hud_en,       // draw window map row 0 as a HUD strip
  input  logic signed [9:0] hud_y,        // first HUD row (centre coordinates), x 0..159
  input  logic              spr_en,       // draw sprites into the margins
  input  logic              hide_y0,      // OAM Y 0 = parked sprite, never drawn
  input  logic [7:0]        obp0,
  input  logic [7:0]        obp1,
  input  logic [511:0]      obpd_flat,    // GBC OBJ palette RAM
  output logic [5:0]        oam_idx,      // OAM snapshot read, 1-cycle latency
  input  logic [31:0]       oam_q,        // {attr, tile, x, y}

  output logic              lb_we,
  output logic [8:0]        lb_addr,
  output logic [15:0]       lb_data
);

  typedef enum logic [3:0] {S_IDLE, S_LT, S_LTL, S_PIX, S_MAP, S_LO, S_HI, S_HIL,
                            S_SRD, S_SCHK, S_SMAP, S_SLO, S_SHI, S_SPX} state_t;
  state_t st;

  // latched line state
  logic signed [9:0] yl;
  logic [7:0] scx, row, lcdc, bgp, ws;
  logic       valid, in_rows;
  logic [8:0] xw;

  // tile cache
  logic       cache_ok, cache_hud;
  logic [4:0] cache_col;
  logic [7:0] tile, attr, lo, hi;
  logic       bank;

  // LCDC fields (megaduck remaps bits, as in video.v)
  wire map_sel      = megaduck ? lcdc[2] : lcdc[3];
  wire data_sel     = lcdc[4];
  wire bg_ena       = (megaduck ? lcdc[6] : lcdc[0]) | (isGBC & isGBC_mode);
  wire cgb          = isGBC & isGBC_mode;

  // current pixel
  wire signed [9:0] x = $signed({1'b0, xw}) - $signed({2'b0, ox});
  wire in_centre    = in_rows & (x >= 0) & (x < 160);
  wire hud_row      = hud_en & (yl >= hud_y) & (yl < hud_y + 10'sd8);
  wire is_hud       = hud_row & (x >= 0) & (x < 160);
  wire [7:0] hrow   = yl[7:0] - hud_y[7:0];
  wire [7:0] col    = is_hud ? x[7:0] : x[7:0] + scx;
  wire [7:0] erow   = is_hud ? hrow : row;
  wire emap         = is_hud ? lcdc[6] : map_sel;
  wire masked_win   = (ws != 8'hFF) & ((ws == 8'd0) | (x >= $signed({2'b0, ws})));
  wire masked       = ~valid | (masked_win & ~is_hud);

  // tile fetch addresses (same layout as video.v vram_addr)
  wire [2:0] tline_q  = (cgb & vram_q1[6]) ? ~erow[2:0] : erow[2:0];  // during S_LO, attr = vram_q1
  wire [2:0] tline    = (cgb & attr[6])    ? ~erow[2:0] : erow[2:0];
  wire       a12_q    = ~data_sel & ~vram_q0[7];
  wire       a12      = ~data_sel & ~tile[7];

  // ---------------------------------------------------------------- sprites
  // OAM coordinates: X >= 200 / Y >= 200 are taken as negative (left of / above
  // the screen); the wide patches never use 188..236 (X) or 178..238 (Y).
  logic [5:0]  sidx;
  logic [4:0]  shits;
  logic [7:0]  s_tile, s_attr;
  logic signed [9:0] s_x;
  logic [3:0]  s_line;
  logic [2:0]  s_c;
  logic        bg_nz [0:383];     // BG colour index != 0 (OBJ-behind-BG priority)
  logic        spr_ok [0:383];    // margin pixel that sprites may cover (not masked, not HUD)

  wire [7:0] q_y = oam_q[7:0], q_x = oam_q[15:8], q_t = oam_q[23:16], q_a = oam_q[31:24];
  wire signed [9:0] q_sy = $signed({2'b0, q_y}) - 10'sd16 - ((q_y >= 8'd200) ? 10'sd256 : 10'sd0);
  wire signed [9:0] q_sx = $signed({2'b0, q_x}) - 10'sd8  - ((q_x >= 8'd200) ? 10'sd256 : 10'sd0);
  wire        size16  = lcdc[2];
  wire signed [9:0] q_line = yl - q_sy;
  wire        q_hit_y = (q_line >= 0) & (q_line < (size16 ? 10'sd16 : 10'sd8)) & ~(hide_y0 & (q_y == 8'd0));
  wire signed [9:0] vx0 = -$signed({2'b0, ox});
  wire signed [9:0] vx1 = $signed({1'b0, width}) - $signed({2'b0, ox});
  wire        q_in_view = (q_sx + 10'sd8 > vx0) & (q_sx < vx1);
  wire        q_all_centre = in_rows & (q_sx >= 0) & (q_sx + 10'sd8 <= 10'sd160);
  wire [3:0]  q_r     = q_a[6] ? ((size16 ? 4'd15 : 4'd7) - q_line[3:0]) : q_line[3:0];
  wire [3:0]  s_r     = s_attr[6] ? ((size16 ? 4'd15 : 4'd7) - s_line) : s_line;
  wire [7:0]  s_tidx  = size16 ? {s_tile[7:1], s_r[3]} : s_tile;
  wire        s_bank  = cgb & s_attr[3];

  // current sprite pixel
  wire signed [9:0] sp_x  = s_x + $signed({7'd0, s_c});
  wire signed [9:0] sp_xw = sp_x + $signed({2'b0, ox});
  wire [8:0]  sp_xwu      = sp_xw[8:0];
  wire        sp_in_view  = (sp_xw >= 0) & (sp_xw < $signed({1'b0, width}));
  wire        sp_centre   = in_rows & (sp_x >= 0) & (sp_x < 160);
  wire [2:0]  sbit        = s_attr[5] ? s_c : 3'd7 - s_c;
  wire [1:0]  scidx       = {hi[sbit], lo[sbit]};
  wire [7:0]  sobp        = s_attr[4] ? obp1 : obp0;
  wire [1:0]  sshade      = (scidx == 2'd0) ? sobp[1:0] : (scidx == 2'd1) ? sobp[3:2] :
                            (scidx == 2'd2) ? sobp[5:4] : sobp[7:6];
  wire [5:0]  spi         = isGBC_mode ? {s_attr[2:0], scidx, 1'b0} : {2'd0, s_attr[4], sshade, 1'b0};
  wire [7:0]  spal_lo     = obpd_flat[{spi, 3'b000} +: 8];
  wire [7:0]  spal_hi     = obpd_flat[{spi | 6'd1, 3'b000} +: 8];
  wire [14:0] spix        = isGBC ? {spal_hi[6:0], spal_lo} : {13'd0, sshade};
  wire        sp_draw     = sp_in_view & ~sp_centre && spr_ok[sp_xwu] && (scidx != 2'd0) &&
                            !(s_attr[7] && bg_nz[sp_xwu]);

  always_comb begin
    case (st)
      S_LO:    vram_addr = {a12_q, vram_q0, tline_q, 1'b0};
      S_HI:    vram_addr = {a12,   tile,    tline,   1'b1};
      S_SMAP:  vram_addr = {1'b0, s_tidx, s_r[2:0], 1'b0};
      S_SLO:   vram_addr = {1'b0, s_tidx, s_r[2:0], 1'b1};
      default: vram_addr = {2'b11, emap, erow[7:3], col[7:3]};
    endcase
  end
  assign oam_idx = sidx;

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
            sidx  <= 6'd39;
            shits <= 5'd0;
            st    <= (spr_en & lcdc[1]) ? S_SRD : S_IDLE;
          end else if (in_centre) begin
            xw <= {1'b0, ox} + 9'd160;           // skip the real screen
          end else if (masked) begin
            lb_we   <= 1'b1;                     // no fetch needed
            lb_addr <= xw;
            lb_data <= 16'h8000;
            spr_ok[xw] <= 1'b0;
            xw      <= xw + 9'd1;
          end else if (!cache_ok || cache_col != col[7:3] || cache_hud != is_hud) begin
            st <= S_MAP;
          end else begin
            lb_we   <= 1'b1;
            lb_addr <= xw;
            lb_data <= {1'b0, pix};
            bg_nz[xw]  <= (cidx != 2'd0);
            spr_ok[xw] <= ~is_hud;
            xw      <= xw + 9'd1;
          end
        end
        S_MAP: st <= S_LO;                       // map + attribute read in flight
        S_LO: begin
          tile <= vram_q0;
          attr <= cgb ? vram_q1 : 8'd0;
          bank <= cgb & vram_q1[3];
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
          cache_hud <= is_hud;
          st        <= S_PIX;
        end
        // ---- sprite pass: OAM 39 down to 0, so lower indexes end on top
        S_SRD: st <= S_SCHK;                     // snapshot read in flight
        S_SCHK: begin
          if (q_hit_y & q_in_view & ~q_all_centre & (shits != 5'd16)) begin
            s_tile <= q_t;
            s_attr <= q_a;
            s_x    <= q_sx;
            s_line <= q_line[3:0];
            shits  <= shits + 5'd1;
            st     <= S_SMAP;
          end else if (sidx == 6'd0) begin
            st <= S_IDLE;
          end else begin
            sidx <= sidx - 6'd1;
            st   <= S_SRD;
          end
        end
        S_SMAP: st <= S_SLO;                     // low byte read in flight
        S_SLO: begin
          lo <= s_bank ? vram_q1 : vram_q0;
          st <= S_SHI;
        end
        S_SHI: begin
          hi  <= s_bank ? vram_q1 : vram_q0;
          s_c <= 3'd0;
          st  <= S_SPX;
        end
        S_SPX: begin
          if (sp_draw) begin
            lb_we   <= 1'b1;
            lb_addr <= sp_xwu;
            lb_data <= {1'b0, spix};
          end
          if (s_c == 3'd7) begin
            if (sidx == 6'd0) st <= S_IDLE;
            else begin sidx <= sidx - 6'd1; st <= S_SRD; end
          end
          s_c <= s_c + 3'd1;
        end
        default: st <= S_IDLE;
      endcase
    end
  end

endmodule
