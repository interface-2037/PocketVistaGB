`timescale 1ns/1ps
module tb_bg_render;
  parameter N = 400;
  logic clk = 0, reset = 1, start = 0;
  always #5 clk = ~clk;
  logic [7:0] vram0[0:8191], vram1[0:8191], bgpd[0:63];
  logic [63:0] cases[0:N-1];
  logic [3:0]  f_isgbc[0:N-1];
  integer fd, i, k, cnt;
  logic [15:0] lb[0:383];
  logic signed [9:0] y; logic [8:0] width; logic [7:0] ox;
  logic isGBC, cgbm, duck;
  logic [7:0] scx, scy, lcdc, bgp, ws; logic valid;
  logic [7:0] lt_addr; logic [12:0] vram_addr; logic [7:0] q0, q1;
  logic [511:0] bgpd_flat;
  logic lb_we; logic [8:0] lb_addr; logic [15:0] lb_data; logic busy;
  logic [7:0] exp_src;
  logic cellbits[0:2047]; logic cell_q;
  initial $readmemh("build/cells.hex", cellbits);
  always_ff @(posedge clk) cell_q <= cellbits[vram_addr[10:0]];

  gbw_bg_render dut (.clk, .reset, .start, .y, .width, .ox, .busy,
    .isGBC, .isGBC_mode(cgbm), .megaduck(duck),
    .lt_addr, .lt_scx(scx), .lt_scy(scy), .lt_lcdc(lcdc), .lt_bgp(bgp), .lt_ws(ws), .lt_valid(valid),
    .vram_addr, .vram_q0(q0), .vram_q1(q1), .bgpd_flat, .cell_ok(cell_q), .lb_we, .lb_addr, .lb_data);

  always_ff @(posedge clk) begin q0 <= vram0[vram_addr]; q1 <= vram1[vram_addr]; end
  always_ff @(posedge clk) if (lb_we) lb[lb_addr] <= lb_data;

  initial begin
    $readmemh("build/vram0.hex", vram0);
    $readmemh("build/vram1.hex", vram1);
    $readmemh("build/bgpd.hex", bgpd);
    for (k = 0; k < 64; k = k + 1) bgpd_flat[8*k +: 8] = bgpd[k];
    fd = $fopen("build/cases.hex", "r");
    repeat (3) @(posedge clk); reset = 0;
    for (i = 0; i < N; i = i + 1) begin
      cnt = $fscanf(fd, "%h %h %h %h %h %h %h %h %h %h %h %h\n", isGBC, cgbm, duck, width, ox, y, scx, scy, lcdc, bgp, ws, valid);
      for (k = 0; k < 384; k = k + 1) lb[k] = 16'hFFFF;
      @(posedge clk); start <= 1; @(posedge clk); start <= 0;
      exp_src = (y < 0) ? 8'd0 : (y > 143) ? 8'd143 : y[7:0];
      @(posedge clk);
      if (lt_addr !== exp_src) $display("FAIL lt_addr case %0d: %0d vs %0d", i, lt_addr, exp_src);
      while (busy) @(posedge clk);
      @(posedge clk);
      for (k = 0; k < 384; k = k + 1) $fdisplay(fo, "%04h", lb[k]);
    end
    $fclose(fo);
    $finish;
  end
  integer fo; initial fo = $fopen("build/out.hex", "w");
endmodule
