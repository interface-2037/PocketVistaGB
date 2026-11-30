// Behavioural stand-in for dpram_dif (VHDL in the core) used by gbw_output's colour LUT.
module dpram_dif #(parameter a=10, b=8, c=10, d=8, parameter f="")(
  input clock, input [a-1:0] address_a, output reg [b-1:0] q_a, input [c-1:0] address_b, output reg [d-1:0] q_b);
  reg [7:0] mem [0:1023];
  initial $readmemh("build/lut.hex", mem);
  always @(posedge clock) begin q_a <= mem[address_a]; q_b <= mem[address_b]; end
endmodule
