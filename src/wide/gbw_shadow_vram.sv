// gbw_shadow_vram.sv - copy of VRAM for the wide-mode margin renderer
// GPL-3.0-or-later. Part of the PocketVistaGB wide-mode extension.
//
// Port A takes exactly the write signals of the real VRAM port A (same gated
// clk_cpu, address, data and write enables), so it always holds what VRAM
// holds. Savestate loads (real VRAM port B) are mirrored on port B. Port B is
// otherwise the renderer's read port (1-cycle latency, like the real VRAM).

module gbw_shadow_vram (
  input  wire        clk_cpu,
  input  wire [12:0] vram_addr,
  input  wire [7:0]  vram_di,
  input  wire        vram_wren,
  input  wire        vram1_wren,

  input  wire        clk_sys,
  input  wire [13:0] ss_addr,       // Savestate_RAMAddr[13:0]
  input  wire        ss_wren,       // Savestate_RAMRWrEn[1]
  input  wire [7:0]  ss_data,

  input  wire [12:0] rd_addr,
  output wire [7:0]  rd_q0,
  output wire [7:0]  rd_q1
);
  wire [12:0] b_addr = ss_wren ? ss_addr[12:0] : rd_addr;

  dpram #(13) shadow0 (
    .clock_a   (clk_cpu),   .address_a (vram_addr), .wren_a (vram_wren),  .data_a (vram_di), .q_a (),
    .clock_b   (clk_sys),   .address_b (b_addr),    .wren_b (ss_wren & ~ss_addr[13]), .data_b (ss_data), .q_b (rd_q0)
  );
  dpram #(13) shadow1 (
    .clock_a   (clk_cpu),   .address_a (vram_addr), .wren_a (vram1_wren), .data_a (vram_di), .q_a (),
    .clock_b   (clk_sys),   .address_b (b_addr),    .wren_b (ss_wren &  ss_addr[13]), .data_b (ss_data), .q_b (rd_q1)
  );
endmodule
