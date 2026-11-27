// SPDX-License-Identifier: MIT
// Keep the board IP port contract. Radio DMA passes through this wrapper.
// The ARM exchanges packet bytes and modem I/Q through the AXI-Lite port.
`default_nettype none
module aircomp_core_wrap (
    input wire aclk,aresetn,clk_fast,
    input wire [31:0] s_fifo_wr_rx_data,
    input wire s_fifo_wr_rx_en,
    output wire s_fifo_wr_rx_overflow,
    output wire [31:0] m_fifo_wr_rx_data,
    output wire m_fifo_wr_rx_en,
    input wire m_fifo_wr_rx_overflow,rx_dma_ready,rx_dma_source_resetn,rx_dma_desc_start,
    input wire s_axis_tx_dma_tvalid,
    input wire [31:0] s_axis_tx_dma_tdata,
    output wire s_axis_tx_dma_tready,
    input wire s_axis_tx_dma_tlast,
    output wire m_axis_tx_dac_tvalid,
    output wire [31:0] m_axis_tx_dac_tdata,
    input wire m_axis_tx_dac_tready,
    output wire m_axis_tx_dac_tlast,
    input wire [7:0] s_axi_lite_awaddr,
    input wire s_axi_lite_awvalid,
    output wire s_axi_lite_awready,
    input wire [31:0] s_axi_lite_wdata,
    input wire [3:0] s_axi_lite_wstrb,
    input wire s_axi_lite_wvalid,
    output wire s_axi_lite_wready,
    output wire [1:0] s_axi_lite_bresp,
    output wire s_axi_lite_bvalid,
    input wire s_axi_lite_bready,
    input wire [7:0] s_axi_lite_araddr,
    input wire s_axi_lite_arvalid,
    output wire s_axi_lite_arready,
    output wire [31:0] s_axi_lite_rdata,
    output wire [1:0] s_axi_lite_rresp,
    output wire s_axi_lite_rvalid,
    input wire s_axi_lite_rready,
    output wire irq_out,dma_enable_rx,dma_enable_tx
);
    // A gated-off input beat is lost. Preserve that indication upstream;
    // the DMA's own overflow cannot see a write which we suppressed.
    assign s_fifo_wr_rx_overflow=m_fifo_wr_rx_overflow||
        (s_fifo_wr_rx_en&&aresetn&&!(rx_dma_ready&&rx_dma_source_resetn));
    assign m_fifo_wr_rx_data=s_fifo_wr_rx_data;
    assign m_fifo_wr_rx_en=s_fifo_wr_rx_en&&rx_dma_ready&&rx_dma_source_resetn&&aresetn;
    assign m_axis_tx_dac_tdata=s_axis_tx_dma_tdata;
    assign m_axis_tx_dac_tvalid=s_axis_tx_dma_tvalid&&aresetn;
    assign s_axis_tx_dma_tready=m_axis_tx_dac_tready&&aresetn;
    assign m_axis_tx_dac_tlast=s_axis_tx_dma_tlast;
    assign irq_out=1'b0;
    assign dma_enable_rx=aresetn;
    assign dma_enable_tx=aresetn;
    hw_modem_port modem_port (
        .aclk(aclk),.aresetn(aresetn),
        .s_axi_lite_awaddr(s_axi_lite_awaddr),.s_axi_lite_awvalid(s_axi_lite_awvalid),
        .s_axi_lite_awready(s_axi_lite_awready),.s_axi_lite_wdata(s_axi_lite_wdata),
        .s_axi_lite_wstrb(s_axi_lite_wstrb),.s_axi_lite_wvalid(s_axi_lite_wvalid),
        .s_axi_lite_wready(s_axi_lite_wready),.s_axi_lite_bresp(s_axi_lite_bresp),
        .s_axi_lite_bvalid(s_axi_lite_bvalid),.s_axi_lite_bready(s_axi_lite_bready),
        .s_axi_lite_araddr(s_axi_lite_araddr),.s_axi_lite_arvalid(s_axi_lite_arvalid),
        .s_axi_lite_arready(s_axi_lite_arready),.s_axi_lite_rdata(s_axi_lite_rdata),
        .s_axi_lite_rresp(s_axi_lite_rresp),.s_axi_lite_rvalid(s_axi_lite_rvalid),
        .s_axi_lite_rready(s_axi_lite_rready));
endmodule
`default_nettype wire
