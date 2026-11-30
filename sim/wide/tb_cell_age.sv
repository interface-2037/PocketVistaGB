`timescale 1ns/1ps
// gbw_cell_age against a reference model with true (non-wrapping) ages.
// 400 frames, so cells left alone for > 256 frames must not alias back to "fresh"
// (that is the scrubber's job). Prints PASS or FAIL.
module tb_cell_age;
  reg clk = 0; always #5 clk = ~clk;
  reg ce = 0; always @(posedge clk) ce <= ~ce;

  reg [7:0] ly = 0; reg line_done = 0; reg [7:0] l_ly, l_scx, l_scy, l_lcdc, l_ws;
  reg map_wr = 0; reg [10:0] map_addr = 0; reg [10:0] rd_addr = 0; wire rd_ok;

  gbw_cell_age dut (.clk, .ce, .lcd_on(1'b1), .cgb(1'b0), .ly,
    .line_done, .line_ly(l_ly), .line_scx(l_scx), .line_scy(l_scy), .line_lcdc(l_lcdc), .line_ws(l_ws),
    .map_wr, .map_addr, .rd_addr, .rd_ok);

  integer last[0:2047]; reg kindw[0:2047];
  integer qs; integer frame = 0, f, l, c, i, n, cid, errs = 0, checks = 0, okcount = 0, seed = 5;
  integer scx = 0, scy = 0, lcdc = 8'h91, ws;

  task tick; begin @(posedge clk); end endtask
  task wait_ce; begin @(posedge clk); while (!ce) @(posedge clk); end endtask

  // reference: frame counter as the DUT sees it (+1 when ly becomes 144)
  function ref_ok(input integer cl);
    integer age, thr;
    begin
      if (last[cl] < 0) ref_ok = 0;
      else begin
        age = (frame >> 1) - (last[cl] >> 1);
        thr = kindw[cl] ? 120 : 60;
        ref_ok = age < thr;
      end
    end
  endfunction

  initial begin
    for (i = 0; i < 2048; i = i + 1) begin last[i] = -1; kindw[i] = 0; end
    for (f = 0; f < 400; f = f + 1) begin
      // camera: moves in bursts, sits still for long stretches
      if (f % 97 < 30) scx = (scx + 3) & 255;
      if (f % 131 < 10) scy = (scy + 2) & 255;
      if (f == 200) lcdc = 8'h99;                 // switch BG map half-way
      for (l = 0; l < 154; l = l + 1) begin
        ly = l;
        if (l == 144) begin wait_ce; frame = frame + 1; end
        if (l < 144) begin
          repeat (20) tick;
          // a few game writes to random cells
          if ($urandom(seed) % 23 == 0) begin
            seed = seed + 1;
            cid = $urandom(seed) % 2048;
            @(negedge clk); map_wr = 1; map_addr = cid; @(negedge clk); map_wr = 0;
            last[cid] = frame; kindw[cid] = 1;
          end
          repeat (20) tick;
          // line finished: window on lines 120+ from x 100
          ws = (l >= 120) ? 100 : 255;
          @(negedge clk); line_done = 1; l_ly = l; l_scx = scx; l_scy = scy; l_lcdc = lcdc; l_ws = ws;
          @(negedge clk); line_done = 0;
          n = ((scx + ((ws == 255) ? 160 : ws) - 1) & 255) / 8 - scx / 8;
          if (n < 0) n = n + 32;
          for (c = 0; c <= n; c = c + 1) begin
            cid = lcdc[3] * 1024 + (((l + scy) & 255) >> 3) * 32 + (((scx >> 3) + c) & 31);
            last[cid] = frame; kindw[cid] = 0;
          end
          repeat (60) tick;                        // marking finishes well inside this
        end else if (l == 150) begin
          // query 1000 random cells while nothing else happens
          for (i = 0; i < 1000; i = i + 1) begin
            qs = seed + i * 7; cid = $urandom(qs) % 2048;
            @(negedge clk); rd_addr = cid; @(posedge clk); #1;
            checks = checks + 1; if (ref_ok(cid)) okcount = okcount + 1;
            if (rd_ok !== ref_ok(cid)) begin
              errs = errs + 1;
              if (errs < 5) $display("frame %0d cid %0d: dut %b ref %b (last %0d kindw %0d)", frame, cid, rd_ok, ref_ok(cid), last[cid], kindw[cid]);
            end
          end
          seed = seed + 3;
        end else repeat (300) tick;
      end
    end
    $display("%0d checks, %0d fresh", checks, okcount);
    if (errs == 0) $display("PASS"); else $display("FAIL (%0d mismatches)", errs);
    $finish;
  end
endmodule
