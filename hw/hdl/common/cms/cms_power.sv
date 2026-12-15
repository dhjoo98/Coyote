/**
 * cms_power: Alveo card-management subsystem in the Coyote shell, reachable from the host through the top 4 KB
 * of vFPGA 0's user control window (see cms_shim for the register layout and the host tool for the sequence).
 *
 * The CMS MicroBlaze talks to the board's satellite controller (MSP432) over a UART on BH42 / BJ42 (the pins of
 * AMD's U55C XRT shell; not the board file's FPGA_TXD_MSP / FPGA_RXD_MSP); the satellite controller owns the power
 * monitors, so this gives the same whole-card readings as xbutil. HBM temperatures come from the HBM IP (cms16p).
 * CMS runs at 50 MHz (its UART divisors assume it): BUFGCE_DIV /2 of the shell's free-running 100 MHz dclk.
 */
import lynxTypes::*;

module axil_split_cms (
    input  logic aclk,
    input  logic aresetn,
    AXI4L.s      s_axi,
    AXI4L.m      m_app,
    AXI4L.m      m_cms
);
    logic [AXI_ADDR_BITS-1:0]    m_awaddr  [2];
    logic [2:0]                  m_awprot  [2];
    logic                        m_awvalid [2], m_awready [2];
    logic [AXIL_DATA_BITS-1:0]   m_wdata   [2];
    logic [AXIL_DATA_BITS/8-1:0] m_wstrb   [2];
    logic                        m_wvalid  [2], m_wready [2];
    logic [1:0]                  m_bresp   [2];
    logic                        m_bvalid  [2], m_bready [2];
    logic [AXI_ADDR_BITS-1:0]    m_araddr  [2];
    logic [2:0]                  m_arprot  [2];
    logic                        m_arvalid [2], m_arready [2];
    logic [AXIL_DATA_BITS-1:0]   m_rdata   [2];
    logic [1:0]                  m_rresp   [2];
    logic                        m_rvalid  [2], m_rready [2];

    axil_split2 #(.AW(AXI_ADDR_BITS), .DW(AXIL_DATA_BITS), .SEL_LO(12), .SEL_HI(15), .SEL_VAL(15)) inst_split (
        .aclk(aclk), .aresetn(aresetn),
        .s_awaddr(s_axi.awaddr), .s_awprot(s_axi.awprot), .s_awvalid(s_axi.awvalid), .s_awready(s_axi.awready),
        .s_wdata(s_axi.wdata), .s_wstrb(s_axi.wstrb), .s_wvalid(s_axi.wvalid), .s_wready(s_axi.wready),
        .s_bresp(s_axi.bresp), .s_bvalid(s_axi.bvalid), .s_bready(s_axi.bready),
        .s_araddr(s_axi.araddr), .s_arprot(s_axi.arprot), .s_arvalid(s_axi.arvalid), .s_arready(s_axi.arready),
        .s_rdata(s_axi.rdata), .s_rresp(s_axi.rresp), .s_rvalid(s_axi.rvalid), .s_rready(s_axi.rready),
        .m_awaddr(m_awaddr), .m_awprot(m_awprot), .m_awvalid(m_awvalid), .m_awready(m_awready),
        .m_wdata(m_wdata), .m_wstrb(m_wstrb), .m_wvalid(m_wvalid), .m_wready(m_wready),
        .m_bresp(m_bresp), .m_bvalid(m_bvalid), .m_bready(m_bready),
        .m_araddr(m_araddr), .m_arprot(m_arprot), .m_arvalid(m_arvalid), .m_arready(m_arready),
        .m_rdata(m_rdata), .m_rresp(m_rresp), .m_rvalid(m_rvalid), .m_rready(m_rready)
    );

    // port 0 -> vFPGA
    assign m_app.awaddr  = m_awaddr[0];  assign m_app.awprot = m_awprot[0];  assign m_app.awvalid = m_awvalid[0];
    assign m_awready[0]  = m_app.awready;
    assign m_app.wdata   = m_wdata[0];   assign m_app.wstrb  = m_wstrb[0];   assign m_app.wvalid  = m_wvalid[0];
    assign m_wready[0]   = m_app.wready;
    assign m_bresp[0]    = m_app.bresp;  assign m_bvalid[0]  = m_app.bvalid; assign m_app.bready  = m_bready[0];
    assign m_app.araddr  = m_araddr[0];  assign m_app.arprot = m_arprot[0];  assign m_app.arvalid = m_arvalid[0];
    assign m_arready[0]  = m_app.arready;
    assign m_rdata[0]    = m_app.rdata;  assign m_rresp[0]   = m_app.rresp;  assign m_rvalid[0]   = m_app.rvalid;
    assign m_app.rready  = m_rready[0];

    // port 1 -> CMS
    assign m_cms.awaddr  = m_awaddr[1];  assign m_cms.awprot = m_awprot[1];  assign m_cms.awvalid = m_awvalid[1];
    assign m_awready[1]  = m_cms.awready;
    assign m_cms.wdata   = m_wdata[1];   assign m_cms.wstrb  = m_wstrb[1];   assign m_cms.wvalid  = m_wvalid[1];
    assign m_wready[1]   = m_cms.wready;
    assign m_bresp[1]    = m_cms.bresp;  assign m_bvalid[1]  = m_cms.bvalid; assign m_cms.bready  = m_bready[1];
    assign m_cms.araddr  = m_araddr[1];  assign m_cms.arprot = m_arprot[1];  assign m_cms.arvalid = m_arvalid[1];
    assign m_arready[1]  = m_cms.arready;
    assign m_rdata[1]    = m_cms.rdata;  assign m_rresp[1]   = m_cms.rresp;  assign m_rvalid[1]   = m_cms.rvalid;
    assign m_cms.rready  = m_rready[1];
endmodule


module cms_power (
    input  logic       aclk,
    input  logic       aresetn,
    input  logic       dclk,          // 100 MHz free-running (static clk_wiz_0/clk_out2)
    AXI4L.s            s_axi,         // aclk domain, from axil_split_cms port 1
    output logic       sat_uart_txd,
    input  logic       sat_uart_rxd,
    input  logic [3:0] sat_gpio,
    // HBM stack temperatures (°C) and catastrophic-temperature flag from the HBM IP (DRAM_0/1_STAT_TEMP,
    // DRAM_STAT_CATTRIP of design_hbm), dclk domain (the HBM APB clock); 0 on shells without HBM
    input  logic [6:0] hbm_temp_0,
    input  logic [6:0] hbm_temp_1,
    input  logic       hbm_cattrip
);
    // 50 MHz CMS clock
    logic cclk;
    BUFGCE_DIV #(.BUFGCE_DIVIDE(2)) inst_cclk_div (.I(dclk), .CE(1'b1), .CLR(1'b0), .O(cclk));

    // HBM temperatures into the CMS clock domain (11/26, cms16p). cclk is dclk / 2 from the same buffer, so the
    // crossing is timed; the values are registered in dclk, then taken in cclk only when two successive cclk samples
    // agree, so a CMS read never sees a half-updated 7-bit value. The cattrip flag is registered the same way.
    logic [14:0] hbm_d, hbm_c0, hbm_c1;
    logic [14:0] hbm_c = '0;
    always_ff @(posedge dclk) hbm_d <= {hbm_cattrip, hbm_temp_1, hbm_temp_0};
    always_ff @(posedge cclk) begin
        hbm_c0 <= hbm_d;
        hbm_c1 <= hbm_c0;
        if (hbm_c0 == hbm_c1) hbm_c <= hbm_c1;
    end

    // reset into the CMS domain
    (* ASYNC_REG = "TRUE" *) logic [3:0] crst_sync = 4'b0;
    always_ff @(posedge cclk) crst_sync <= {crst_sync[2:0], aresetn};
    logic cresetn;
    assign cresetn = crst_sync[3];

    AXI4L axi_c ();
    axil_ccross inst_ccross (
        .s_aclk(aclk), .s_aresetn(aresetn), .m_aclk(cclk), .m_aresetn(cresetn),
        .s_axi(s_axi), .m_axi(axi_c)
    );
    logic [17:0] c_awaddr, c_araddr;
    logic        c_awvalid, c_awready, c_wvalid, c_wready, c_bvalid, c_bready;
    logic        c_arvalid, c_arready, c_rvalid, c_rready;
    logic [31:0] c_wdata, c_rdata;
    logic [3:0]  c_wstrb;
    logic [1:0]  c_bresp, c_rresp;

    cms_shim #(.AW(AXI_ADDR_BITS), .DW(AXIL_DATA_BITS), .CAW(18)) inst_shim (
        .aclk(cclk), .aresetn(cresetn),
        .s_awaddr(axi_c.awaddr), .s_awvalid(axi_c.awvalid), .s_awready(axi_c.awready),
        .s_wdata(axi_c.wdata), .s_wstrb(axi_c.wstrb), .s_wvalid(axi_c.wvalid), .s_wready(axi_c.wready),
        .s_bresp(axi_c.bresp), .s_bvalid(axi_c.bvalid), .s_bready(axi_c.bready),
        .s_araddr(axi_c.araddr), .s_arvalid(axi_c.arvalid), .s_arready(axi_c.arready),
        .s_rdata(axi_c.rdata), .s_rresp(axi_c.rresp), .s_rvalid(axi_c.rvalid), .s_rready(axi_c.rready),
        .m_awaddr(c_awaddr), .m_awvalid(c_awvalid), .m_awready(c_awready),
        .m_wdata(c_wdata), .m_wstrb(c_wstrb), .m_wvalid(c_wvalid), .m_wready(c_wready),
        .m_bresp(c_bresp), .m_bvalid(c_bvalid), .m_bready(c_bready),
        .m_araddr(c_araddr), .m_arvalid(c_arvalid), .m_arready(c_arready),
        .m_rdata(c_rdata), .m_rresp(c_rresp), .m_rvalid(c_rvalid), .m_rready(c_rready)
    );

    cms_subsystem_0 inst_cms (
        .aclk_ctrl(cclk),
        .aresetn_ctrl(cresetn),
        .interrupt_host(),
        .interrupt_hbm_cattrip(hbm_c[14]),   // as AMD's shells: HBM catastrophic temperature
        .hbm_temp_1(hbm_c[6:0]),             // HBM stack 0 -> register map 0x260 (XRT "HBM temp")
        .hbm_temp_2(hbm_c[13:7]),            // HBM stack 1 -> register map 0x2B4
        .satellite_gpio(sat_gpio),
        .satellite_uart_rxd(sat_uart_rxd),
        .satellite_uart_txd(sat_uart_txd),
        .s_axi_ctrl_awaddr({14'd0, c_awaddr}),
        .s_axi_ctrl_awprot(3'b000),
        .s_axi_ctrl_awvalid(c_awvalid),
        .s_axi_ctrl_awready(c_awready),
        .s_axi_ctrl_wdata(c_wdata),
        .s_axi_ctrl_wstrb(c_wstrb),
        .s_axi_ctrl_wvalid(c_wvalid),
        .s_axi_ctrl_wready(c_wready),
        .s_axi_ctrl_bresp(c_bresp),
        .s_axi_ctrl_bvalid(c_bvalid),
        .s_axi_ctrl_bready(c_bready),
        .s_axi_ctrl_araddr({14'd0, c_araddr}),
        .s_axi_ctrl_arprot(3'b000),
        .s_axi_ctrl_arvalid(c_arvalid),
        .s_axi_ctrl_arready(c_arready),
        .s_axi_ctrl_rdata(c_rdata),
        .s_axi_ctrl_rresp(c_rresp),
        .s_axi_ctrl_rvalid(c_rvalid),
        .s_axi_ctrl_rready(c_rready)
    );
endmodule
