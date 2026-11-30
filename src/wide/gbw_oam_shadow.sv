// gbw_oam_shadow.sv - copy of OAM for the wide-mode sprite pass
// GPL-3.0-or-later. Part of the PocketVistaGB wide-mode extension.
//
// "live" mirrors every OAM write (CPU and DMA, the same strobe sprites.v uses).
// At the start of each frame (LY 0) live is copied into "snap", which the
// margin renderer reads: the bottom margin rows are drawn during the next
// vblank, after the game's OAM DMA, and must still show the OAM that drew the
// frame. Entries are stored as 40 x {attr, tile, x, y} so one read gives a
// whole sprite. Small RAMs, meant for MLABs.

module gbw_oam_shadow (
  input  wire        clk,
  input  wire        oam_we,       // already qualified with ce
  input  wire [7:0]  oam_addr,
  input  wire [7:0]  oam_di,
  input  wire        frame_start,  // 1-cycle pulse at LY 0
  input  wire [5:0]  rd_idx,
  output reg  [31:0] rd_q          // {attr, tile, x, y}, 1-cycle latency
);
  (* ramstyle = "MLAB, no_rw_check" *) reg [7:0] live0 [0:39];
  (* ramstyle = "MLAB, no_rw_check" *) reg [7:0] live1 [0:39];
  (* ramstyle = "MLAB, no_rw_check" *) reg [7:0] live2 [0:39];
  (* ramstyle = "MLAB, no_rw_check" *) reg [7:0] live3 [0:39];
  (* ramstyle = "MLAB, no_rw_check" *) reg [31:0] snap [0:39];

  wire [5:0] widx = oam_addr[7:2];
  always @(posedge clk) begin
    if (oam_we && oam_addr < 8'd160) begin
      case (oam_addr[1:0])
        2'd0: live0[widx] <= oam_di;
        2'd1: live1[widx] <= oam_di;
        2'd2: live2[widx] <= oam_di;
        2'd3: live3[widx] <= oam_di;
      endcase
    end
  end

  // copy: 40 reads, each written one clock later
  reg        copying = 1'b0, cp_we = 1'b0;
  reg [5:0]  cp_idx = 6'd0, cp_widx;
  reg [31:0] cp_q;
  always @(posedge clk) begin
    cp_q    <= {live3[cp_idx], live2[cp_idx], live1[cp_idx], live0[cp_idx]};
    cp_we   <= copying;
    cp_widx <= cp_idx;
    if (frame_start) begin
      copying <= 1'b1;
      cp_idx  <= 6'd0;
    end else if (copying) begin
      if (cp_idx == 6'd39) copying <= 1'b0;
      else cp_idx <= cp_idx + 6'd1;
    end
    if (cp_we) snap[cp_widx] <= cp_q;
    rd_q <= snap[rd_idx];
  end
endmodule
