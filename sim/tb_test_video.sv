// Testbench for the PocketVistaGB video test build.
// 1. pvgb_test_video: sampled at clk_ram/5, every line has 425 or 426 samples,
//    320/384 DE samples per active line, 288/216 active lines, 528 lines per frame,
//    each active pixel seen exactly once (x ramp check on a debug copy).
// 2. Native path: an LCD-style 10-cycle pixel stream (with lcd.v's 16-cycle long
//    pixel) sampled at clk_ram/5 with video_skip from lcd_pix_age gives each of the
//    160 pixels exactly once per line, in order, on every line (all phases).
`timescale 1ns/1ps
module tb_test_video;
  reg clk_ram = 0, clk_vid = 0;
  always #5  clk_ram = ~clk_ram;
  always #25 clk_vid = ~clk_vid;
  integer errors = 0;

  // ---------------- LCD-like source (copy of lcd.v pixel divider) -------------
  reg [3:0] pix_div_cnt = 0;
  reg ce_pix = 0;
  reg [8:0] h_cnt = 0, v_cnt = 0;
  wire h_end = (h_cnt == 9'd424);
  always @(posedge clk_ram) begin
    pix_div_cnt <= pix_div_cnt + 1'd1;
    if (~h_end && pix_div_cnt == 4'd9) pix_div_cnt <= 0;
    ce_pix <= !pix_div_cnt;
  end
  always @(posedge clk_ram) if (ce_pix) begin
    h_cnt <= h_end ? 9'd0 : h_cnt + 1'd1;
    if (h_end) v_cnt <= (v_cnt == 263) ? 9'd0 : v_cnt + 1'd1;
  end
  // outputs registered on ce_pix like lcd.v (2-stage, value = pixel index)
  reg [8:0] x_l, x_o; reg hb_l, hb_o, vb_l, vb_o;
  wire gb_hb = !(h_cnt >= 57 && h_cnt < 217);
  wire gb_vb = !(v_cnt >= 105 && v_cnt < 249);
  always @(posedge clk_ram) if (ce_pix) begin
    x_l <= h_cnt - 9'd57; x_o <= x_l;
    hb_l <= gb_hb; hb_o <= hb_l; vb_l <= gb_vb; vb_o <= vb_l;
  end
  wire lcd_vs = (v_cnt == 37);

  // ---------------- skip logic (same as core_top.sv) ----------------
  reg [3:0] lcd_pix_age = 4'd15;
  always @(posedge clk_ram) begin
    if (ce_pix)                 lcd_pix_age <= 4'd0;
    else if (lcd_pix_age != 15) lcd_pix_age <= lcd_pix_age + 4'd1;
  end
  wire lcd_pix_fresh = (lcd_pix_age < 4'd5);

  reg n_de, n_skip; reg [8:0] n_x;
  always @(posedge clk_vid) begin
    n_de <= ~(hb_o | vb_o);
    n_skip <= ~(hb_o | vb_o) & ~lcd_pix_fresh;
    n_x <= x_o;
  end
  integer nx_expect = 0, n_lines = 0, n_prev_de = 0;
  always @(posedge clk_vid) begin
    if (n_de && !n_skip) begin
      if (n_x != nx_expect) begin errors = errors + 1;
        if (errors < 10) $display("NATIVE: line %0d got x %0d expected %0d", n_lines, n_x, nx_expect); end
      nx_expect = nx_expect + 1;
    end
    if (n_prev_de && !n_de) begin
      if (nx_expect != 160) begin errors = errors + 1; $display("NATIVE: line %0d had %0d pixels", n_lines, nx_expect); end
      nx_expect = 0; n_lines = n_lines + 1;
    end
    n_prev_de = n_de;
  end

  // ---------------- wide generator ----------------
  reg docked_req = 0;
  wire fs, docked, de, hs, vs; wire [23:0] rgb;
  pvgb_test_video dut (.clk(clk_ram), .sync_vs(lcd_vs), .docked_req(docked_req),
    .dock_state(1'b1), .dock_count(8'h5A), .dock_raw(8'h01), .menu_mode(2'd1),
    .frame_start(fs), .docked(docked), .de(de), .hs(hs), .vs(vs), .rgb(rgb));

  reg s_de, s_hs, s_vs, s_docked; reg [23:0] s_rgb;
  always @(posedge clk_vid) begin s_de <= de; s_hs <= hs; s_vs <= vs; s_docked <= docked; s_rgb <= rgb; end
  // dump frames 2 (handheld) and 5 (docked) as hex words for sim/frames.py
  integer fd;
  initial fd = $fopen("build/frames.hex", "w");

  integer line_samples = 0, de_samples = 0, active_lines = 0, lines = 0, frames = 0;
  integer prev_hs = 0, hs_vs_same = 0;
  integer exp_w, exp_h, frame_docked = 0;
  always @(posedge clk_vid) begin
    if (s_hs && s_vs) hs_vs_same = hs_vs_same + 1;
    if (s_hs && !prev_hs) begin
      if (lines > 1 && frames > 0 && line_samples != 425 && line_samples != 426) begin
        errors = errors + 1; $display("WIDE: line with %0d samples", line_samples); end
      if (de_samples != 0) begin
        if (active_lines == 0) frame_docked = s_docked;
        active_lines = active_lines + 1;
        exp_w = s_docked ? 384 : 320;
        if (de_samples != exp_w) begin errors = errors + 1; $display("WIDE: %0d DE samples, expected %0d", de_samples, exp_w); end
      end
      line_samples = 0; de_samples = 0; lines = lines + 1;
    end
    if (s_vs) begin
      if (frames > 1) begin  // frame 1 is the start-up partial frame before the first resync
        exp_h = frame_docked ? 216 : 288;
        $display("frame %0d: %0d lines, %0d active lines (docked=%0d)", frames, lines, active_lines, frame_docked);
        if (lines != 528) begin errors = errors + 1; $display("WIDE: frame of %0d lines", lines); end
        if (active_lines != exp_h) begin errors = errors + 1; $display("WIDE: %0d active lines, expected %0d", active_lines, exp_h); end
      end
      frames = frames + 1; lines = 0; active_lines = 0;
    end
    line_samples = line_samples + 1;
    if (s_de) de_samples = de_samples + 1;
    if (s_de && (frames == 2 || frames == 5)) $fwrite(fd, "%0d %06h\n", frames, s_rgb);
    prev_hs = s_hs;
  end

  initial begin
    // 4 frames handheld, then request docked (switch at next frame start), 3 more
    wait (frames == 3); docked_req = 1;
    wait (frames == 7);
    if (hs_vs_same) begin errors = errors + 1; $display("WIDE: hs and vs on the same sample"); end
    if (n_lines < 600) begin errors = errors + 1; $display("NATIVE: only %0d lines checked", n_lines); end
    $display("native lines checked: %0d", n_lines);
    if (errors == 0) $display("PASS"); else $display("FAIL (%0d errors)", errors);
    $finish;
  end
endmodule
