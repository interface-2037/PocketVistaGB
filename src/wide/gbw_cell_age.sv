// gbw_cell_age.sv - which BG map cell_mem hold current scenery (wide mode filter)
// GPL-3.0-or-later. Part of the PocketVistaGB wide-mode extension.
//
// Generic wide mode shows whatever the 2 x 32x32 BG maps hold around the
// camera. Cells the game has not touched for a while are left over from an
// earlier part of the level (or never written at all), and look like junk.
// This module keeps, for each of the 2048 map cell_mem, when it was last on the
// real screen or last written by the game. The renderer shows a margin cell
// only if it was on screen within SHOW_UNITS, or written within WRITE_UNITS.
//
// Cell word (9 bits): [8] valid, [7] last event was a game write, [6:0] time
// of that event in units of 2 frames (7-bit wrap = 4.3 s). A scrubber sweeps
// all cell_mem continuously and clears 'valid' once a cell has expired, so the
// 7-bit time never wraps into a false "recent".

module gbw_cell_age #(
  parameter [6:0] SHOW_UNITS  = 7'd60,   // 2 s after it was last on screen
  parameter [6:0] WRITE_UNITS = 7'd120   // 4 s after the game wrote it
)(
  input  logic        clk,               // clk_sys
  input  logic        ce,                // video.v ce
  input  logic        lcd_on,
  input  logic        cgb,               // isGBC & isGBC_mode (BG always on)
  input  logic [7:0]  ly,

  // one pulse per drawn line (from gbw_line_regs), with that line's registers
  input  logic        line_done,
  input  logic [7:0]  line_ly,
  input  logic [7:0]  line_scx, line_scy, line_lcdc, line_ws,

  // game write to the map area (gb.v tap, already qualified with ce_cpu)
  input  logic        map_wr,
  input  logic [10:0] map_addr,          // {map, row, col}

  // renderer query, 1-cycle latency
  input  logic [10:0] rd_addr,
  output logic        rd_ok
);
  logic [8:0] cell_mem [0:2047];
  initial for (int i = 0; i < 2048; i++) cell_mem[i] = 9'd0;

  // frame clock: +1 at the start of each vblank, time unit = 2 frames
  logic [7:0] frame = 8'd0;
  logic [7:0] ly_d  = 8'd0;
  always_ff @(posedge clk) if (ce) begin
    ly_d <= ly;
    if (ly == 8'd144 && ly_d != 8'd144) frame <= frame + 8'd1;
  end
  wire [6:0] now = frame[7:1];

  function automatic logic fresh(input logic [8:0] c, input logic [6:0] t);
    logic [6:0] age;
    age   = t - c[6:0];
    fresh = c[8] & (age < (c[7] ? WRITE_UNITS : SHOW_UNITS));
  endfunction

  // ---- port B: renderer
  logic [8:0] qb;
  always_ff @(posedge clk) qb <= cell_mem[rd_addr];
  assign rd_ok = fresh(qb, now);

  // ---- port A: game writes > screen marks > scrubber
  logic        wr_pend = 1'b0;
  logic [10:0] wr_addr;

  logic        mk_act = 1'b0;      // marking the cell_mem shown on one line
  logic        mk_map;
  logic [4:0]  mk_row, mk_col;
  logic [5:0]  mk_left;

  logic [10:0] sc_addr = 11'd0;
  logic        sc_chk  = 1'b0;     // a scrub read is in flight
  logic [8:0]  qa;

  // cell_mem shown on a finished line: columns covering screen x 0..w-1
  wire        l_bg  = lcd_on & (cgb | line_lcdc[0]);
  wire [7:0]  l_w   = (line_ws == 8'hFF) ? 8'd160 : line_ws;
  wire [7:0]  l_row = line_ly + line_scy;
  wire [7:0]  l_end = line_scx + l_w - 8'd1;
  wire [4:0]  l_n   = l_end[7:3] - line_scx[7:3];          // cell_mem - 1 (mod 32)

  wire do_wr = wr_pend;
  wire do_mk = ~do_wr & mk_act;
  wire port_free = ~do_wr & ~do_mk;

  // one address for port A, so the table is a true dual-port RAM (2 M10K)
  wire [10:0] a_addr  = do_wr ? wr_addr : do_mk ? {mk_map, mk_row, mk_col} : sc_addr;
  wire        sc_clr  = port_free & sc_chk & qa[8] & ~fresh(qa, now);
  wire        a_we    = do_wr | do_mk | sc_clr;
  wire [8:0]  a_data  = do_wr ? {1'b1, 1'b1, now} : do_mk ? {1'b1, 1'b0, now} : 9'd0;

  always_ff @(posedge clk) begin
    if (a_we) cell_mem[a_addr] <= a_data;
    qa <= cell_mem[a_addr];
  end

  always_ff @(posedge clk) begin
    if (map_wr) begin wr_pend <= 1'b1; wr_addr <= map_addr; end
    else if (do_wr) wr_pend <= 1'b0;

    if (line_done & l_bg & (l_w != 8'd0) & line_ly < 8'd144) begin
      mk_act  <= 1'b1;
      mk_map  <= line_lcdc[3];
      mk_row  <= l_row[7:3];
      mk_col  <= line_scx[7:3];
      mk_left <= {1'b0, l_n};
    end else if (do_mk) begin
      mk_col  <= mk_col + 5'd1;
      mk_left <= mk_left - 6'd1;
      if (mk_left == 6'd0) mk_act <= 1'b0;
    end

    // scrubber: read a cell on a free cycle, clear it on the next free cycle if expired
    if (port_free) begin
      if (!sc_chk) sc_chk <= 1'b1;
      else begin sc_chk <= 1'b0; sc_addr <= sc_addr + 11'd1; end
    end else sc_chk <= 1'b0;   // port taken: read the same cell again
  end
endmodule
