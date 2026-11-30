`timescale 1ns/1ps
// Streams a ROM through gbw_patcher like data_loader does and writes what
// comes out; run_patcher.sh compares it with the IPS-patched ROM.
module tb_patcher;
  logic clk = 0; always #5 clk = ~clk;
  logic enable, dl = 0, wr = 0; logic [24:0] addr; logic [15:0] data;
  wire wr_o; wire [24:0] addr_o; wire [15:0] data_o; wire [3:0] game;
  gbw_patcher dut (.clk, .enable, .cart_download(dl), .wr_in(wr), .addr_in(addr), .data_in(data),
                   .wr_out(wr_o), .addr_out(addr_o), .data_out(data_o), .game);
  logic [7:0] rom [0:524287];
  logic [7:0] outm [0:524287];
  integer i, fo, n;
  always @(posedge clk) if (wr_o) begin outm[addr_o] <= data_o[7:0]; outm[addr_o+1] <= data_o[15:8]; end
  initial begin
    if (!$value$plusargs("en=%d", enable)) enable = 1;
    $readmemh("build/rom.hex", rom);
    repeat (4) @(posedge clk); dl <= 1;
    repeat (4) @(posedge clk);
    for (i = 0; i < 524288; i = i + 2) begin
      addr <= i; data <= {rom[i+1], rom[i]}; wr <= 1; @(posedge clk); wr <= 0;
      repeat (6 + (i % 5)) @(posedge clk);
    end
    repeat (8) @(posedge clk); dl <= 0;
    repeat (4) @(posedge clk);
    $display("game %0d", game);
    fo = $fopen("build/rom_out.hex", "w");
    for (i = 0; i < 524288; i = i + 1) $fdisplay(fo, "%02h", outm[i]);
    $fclose(fo); $finish;
  end
endmodule
