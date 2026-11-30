// gbw_line_regs.sv - per-line PPU register table for wide mode
// GPL-3.0-or-later. Part of the Game Boy wide-mode extension.
//
// Records, for each visible line 0..143, the registers the margin renderer
// needs: SCX, SCY, LCDC and BGP as they were when mode 3 started on that line
// (the point where the PPU latches them), and the x where the window started
// on that line (8'hFF if it never did). Only reads PPU signals; never drives
// anything back into the PPU. While the LCD is off the output stage masks
// the whole margin, so stale entries from before are never shown.

module gbw_line_regs (
  input  logic       clk,         // clk_sys, same as video.v
  input  logic       ce,          // video.v ce
  input  logic       lcd_on,
  input  logic [7:0] ly,
  input  logic       mode3,
  input  logic       window_ena,
  input  logic [7:0] scx, scy, lcdc, bgp, wx,

  input  logic [7:0] rd_addr,     // 1-cycle read latency
  output logic [7:0] rd_scx, rd_scy, rd_lcdc, rd_bgp, rd_ws,
  output logic       rd_valid,

  // one pulse per committed line, with the values just stored (for gbw_cell_age)
  output logic       done,
  output logic [7:0] done_ly, done_scx, done_scy, done_lcdc, done_ws
);
  logic [39:0] table_mem [0:143];
  logic        valid_mem [0:143];
  logic        mode3_d, win_d, win_seen;
  logic [7:0]  cap_scx, cap_scy, cap_lcdc, cap_bgp, cap_ws;

  initial for (int i = 0; i < 144; i++) valid_mem[i] = 1'b0;

  wire [7:0] ws_now = (wx < 8'd7) ? 8'd0 : wx - 8'd7;

  always_ff @(posedge clk) begin
    done <= 1'b0;
    if (ce) begin
      mode3_d <= mode3;
      win_d   <= window_ena;
      if (mode3 & ~mode3_d) begin                 // mode 3 starts
        {cap_scx, cap_scy, cap_lcdc, cap_bgp} <= {scx, scy, lcdc, bgp};
        cap_ws   <= 8'hFF;
        win_seen <= 1'b0;
      end else if (mode3 & window_ena & ~win_d & ~win_seen) begin
        cap_ws   <= ws_now;                       // first window start on this line
        win_seen <= 1'b1;
      end
      if (~mode3 & mode3_d & ly < 8'd144) begin   // mode 3 ends: commit
        table_mem[ly] <= {cap_scx, cap_scy, cap_lcdc, cap_bgp, cap_ws};
        valid_mem[ly] <= lcd_on;
        done      <= 1'b1;
        done_ly   <= ly;
        {done_scx, done_scy, done_lcdc, done_ws} <= {cap_scx, cap_scy, cap_lcdc, cap_ws};
      end
    end
  end

  logic [39:0] q;
  logic        qv;
  always_ff @(posedge clk) begin
    q  <= table_mem[rd_addr];
    qv <= valid_mem[rd_addr];
  end
  assign {rd_scx, rd_scy, rd_lcdc, rd_bgp, rd_ws} = q;
  assign rd_valid = qv;
endmodule
