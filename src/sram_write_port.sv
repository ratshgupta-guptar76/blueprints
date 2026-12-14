// ==================================================================================
// sram_write_port.sv : registered write port between the weight front-end and dcim_array
// ==================================================================================
// Why this exists: before this module, w_buf drove the SRAM write bitlines (WBL/WBLB)
// straight from weight_load's shift register, and w_en/row_addr drove the
// combinational row_decoder. At the clock edge that ends a row write, wfull falls
// (word line turns off after the decoder and buffers) on the SAME edge that w_buf
// shifts in the next bit (bitlines change after one flop). The bitlines won the
// race by up to 1.8 ns (STA, signoff netlist + SPEF), and an extracted-array SPICE
// sim shows a cell takes the new bitline value with as little as 0.2-0.6 ns of
// overlap. The written row could capture its neighbour's bits.
//
// Fix: give the array its own write-data and address registers, and launch the
// word-line enable from the FALLING clock edge.
//
//   @ posedge clk, w_en = 1 : wr_data <- w_buf, wr_addr <- row_addr   (row is complete)
//   @ posedge clk           : wr_req  <- w_en                         (1-cycle pulse)
//   @ negedge clk           : wr_en   <- wr_req                       (word-line enable)
//
//   cycle:      E          E+1          E+2         E+3 ...    E+33
//   w_en     ___/^^^^^^^^^^\_____________________________________ (from control_fsm)
//   wr_data  ===X===========X old row  X=== new row, stable until the next w_en ===
//   wr_req   _____________/^^^^^^^^^^^^\______________________________
//   wr_en    ___________________/^^^^^^^^^^^^\________________________ (negedge launch)
//
// wr_data and wr_addr only change on rising edges, wr_en only on falling edges, so
// the word line rises and falls about half a period (20 ns at 25 MHz) away from any
// bitline or address change. That also removes the decoder glitch hazard: the
// address is never in motion while the enable switches. STA verifies the margin
// through the set_data_check constraints in librelane/chip_core.sdc.
//
// CONTRACT: w_en is a 1-cycle pulse (weight_load pulses wfull once per row, COLS
//   shifts apart). The row lands in the SRAM 1.5 cycles after w_en, long before
//   COMPUTE reads it (WRITE_A streams DW*ROWS activation bits first).
// ==================================================================================
`timescale 1ns / 1ps

module sram_write_port #(
    parameter int ROWS = dcim_pkg::ROWS,
    parameter int COLS = dcim_pkg::COLS
) (
    input  logic                    clk,
    input  logic                    rst_n,

    input  logic                    w_en,      // 1-cycle write request (control_fsm)
    input  logic [$clog2(ROWS)-1:0] row_addr,  // row to write, valid with w_en
    input  logic [COLS-1:0]         w_buf,     // assembled row, valid with w_en

    output logic                    wr_en,     // word-line enable to dcim_array
    output logic [$clog2(ROWS)-1:0] wr_addr,   // registered row address
    output logic [COLS-1:0]         wr_data    // registered write data (WBL)
);

logic wr_req;

always_ff @(posedge clk or negedge rst_n) begin : CAPTURE
    if (~rst_n) begin
        wr_data <= '0;
        wr_addr <= '0;
        wr_req  <= 1'b0;
    end else begin
        wr_req <= w_en;
        if (w_en) begin
            wr_data <= w_buf;
            wr_addr <= row_addr;
        end
    end
end

always_ff @(negedge clk or negedge rst_n) begin : WL_ENABLE
    if (~rst_n) begin
        wr_en <= 1'b0;
    end else begin
        wr_en <= wr_req;
    end
end

endmodule
