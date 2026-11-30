`timescale 1ns/1ps
// gbw_patcher in the Pocket's boot order: the ROM downloads (menu value not
// yet written), then the menu value arrives, then reset is released. Models
// the SDRAM (download writes + the patcher's masked writes) and dumps it;
// run_patcher.sh compares it with the IPS-patched or the base ROM.
module tb_patcher;
  logic clk = 0; always #5 clk = ~clk;
  logic ce = 0; integer cc = 0;
  always @(posedge clk) begin cc <= cc + 1; ce <= (cc % 8 == 7); end
  logic enable = 0, run = 0, dl = 0, wr = 0; logic [24:0] addr; logic [15:0] data;
  integer en_final;
  wire hold, fact, fwe; wire [22:0] fa; wire [15:0] fd; wire [1:0] fds; wire [3:0] game;
  gbw_patcher dut (.clk, .ce, .enable, .run, .cart_download(dl), .wr_in(wr), .addr_in(addr), .data_in(data),
                   .hold, .fix_act(fact), .fix_we(fwe), .fix_addr(fa), .fix_data(fd), .fix_ds(fds), .game);
  logic [7:0] rom [0:524287];
  logic [7:0] mem [0:524287];
  integer i, fo, nwr = 0, t0, t1;
  always @(posedge clk) begin
    if (dl && wr) begin mem[addr] <= data[7:0]; mem[addr+1] <= data[15:8]; end
    if (fact && fwe && ce) begin                  // one SDRAM write per held strobe
      nwr = nwr + 1;
      if (fds[0]) mem[{fa,1'b0}]   <= fd[7:0];
      if (fds[1]) mem[{fa,1'b0}+1] <= fd[15:8];
    end
  end
  initial begin
    if (!$value$plusargs("en=%d", en_final)) en_final = 1;
    $readmemh("build/rom.hex", rom);
    repeat (4) @(posedge clk); dl <= 1; enable <= !en_final;   // stale value during the download
    repeat (4) @(posedge clk);
    for (i = 0; i < 524288; i = i + 2) begin
      addr <= i; data <= {rom[i+1], rom[i]}; wr <= 1; @(posedge clk); wr <= 0;
      repeat (6 + (i % 5)) @(posedge clk);
    end
    repeat (8) @(posedge clk); dl <= 0;
    repeat (50) @(posedge clk);
    if (game != 0) $display("FAIL: game set before reset exit");
    $display("hold after download %0d", hold);
    enable <= en_final[0];                                      // menu values written
    repeat (50) @(posedge clk); run <= 1; t0 = $time;          // reset exit
    while (hold) @(posedge clk);
    t1 = $time;
    $display("game %0d, %0d patch writes, hold released %0d us after reset exit", game, nwr, (t1 - t0) / 1000);
    fo = $fopen("build/rom_out.hex", "w");
    for (i = 0; i < 524288; i = i + 1) $fdisplay(fo, "%02h", mem[i]);
    $fclose(fo); $finish;
  end
endmodule
