// axil_split2 + cms_shim in front of the REAL cms_subsystem_0 (gate-level sim netlists from a built EN_CMS shell), on one
// 50 MHz clock. Part 1 waits for every response (controls: firmware BRAM, build info, regmap, reset GPIO). Part 2
// replays cms_power_read's release sequence the way the host issues it (posted writes, the read not waiting for the
// writes' responses): PAGE = 0x20000, GPIO = 1, read GPIO. Run with run_tb_ip.sh <build dir>.
`timescale 1ns/1ps
module tb_cms_ip;
    localparam int AW = 64, DW = 64;
    localparam logic [63:0] SHIM_ID = 64'h434D_5350_0001_0002;
    localparam logic [63:0] A_PAGE = 64'hF000, A_ID = 64'hF008, A_LAST = 64'hF010, A_WIN = 64'hF800;
    logic clk = 0, rstn = 0;
    always #10 clk = ~clk;   // 50 MHz

    // host master
    logic [AW-1:0] awaddr = 0, araddr = 0; logic awvalid = 0, awready, wvalid = 0, wready, bvalid, bready = 1;
    logic arvalid = 0, arready, rvalid, rready = 0;
    logic [DW-1:0] wdata = 0, rdata; logic [7:0] wstrb = 8'hFF; logic [1:0] bresp, rresp;

    // splitter outputs
    logic [AW-1:0] m_awaddr [2], m_araddr [2]; logic [2:0] m_awprot [2], m_arprot [2];
    logic m_awvalid [2], m_awready [2], m_wvalid [2], m_wready [2], m_bvalid [2], m_bready [2];
    logic m_arvalid [2], m_arready [2], m_rvalid [2], m_rready [2];
    logic [DW-1:0] m_wdata [2], m_rdata [2]; logic [7:0] m_wstrb [2]; logic [1:0] m_bresp [2], m_rresp [2];

    axil_split2 #(.AW(AW), .DW(DW)) dut_split (
        .aclk(clk), .aresetn(rstn),
        .s_awaddr(awaddr), .s_awprot(3'b0), .s_awvalid(awvalid), .s_awready(awready),
        .s_wdata(wdata), .s_wstrb(wstrb), .s_wvalid(wvalid), .s_wready(wready),
        .s_bresp(bresp), .s_bvalid(bvalid), .s_bready(bready),
        .s_araddr(araddr), .s_arprot(3'b0), .s_arvalid(arvalid), .s_arready(arready),
        .s_rdata(rdata), .s_rresp(rresp), .s_rvalid(rvalid), .s_rready(rready),
        .m_awaddr(m_awaddr), .m_awprot(m_awprot), .m_awvalid(m_awvalid), .m_awready(m_awready),
        .m_wdata(m_wdata), .m_wstrb(m_wstrb), .m_wvalid(m_wvalid), .m_wready(m_wready),
        .m_bresp(m_bresp), .m_bvalid(m_bvalid), .m_bready(m_bready),
        .m_araddr(m_araddr), .m_arprot(m_arprot), .m_arvalid(m_arvalid), .m_arready(m_arready),
        .m_rdata(m_rdata), .m_rresp(m_rresp), .m_rvalid(m_rvalid), .m_rready(m_rready));
    // port 0 (the app) is not used here
    assign m_awready[0] = 1'b1; assign m_wready[0] = 1'b1; assign m_bvalid[0] = 1'b1; assign m_bresp[0] = 2'b00;
    assign m_arready[0] = 1'b1; assign m_rvalid[0] = 1'b1; assign m_rresp[0] = 2'b00; assign m_rdata[0] = '0;

    logic [17:0] c_awaddr, c_araddr; logic c_awvalid, c_awready, c_wvalid, c_wready, c_bvalid, c_bready;
    logic c_arvalid, c_arready, c_rvalid, c_rready; logic [31:0] c_wdata, c_rdata; logic [3:0] c_wstrb;
    logic [1:0] c_bresp, c_rresp;

    cms_shim #(.AW(AW), .DW(DW), .CAW(18)) dut_shim (
        .aclk(clk), .aresetn(rstn),
        .s_awaddr(m_awaddr[1]), .s_awvalid(m_awvalid[1]), .s_awready(m_awready[1]),
        .s_wdata(m_wdata[1]), .s_wstrb(m_wstrb[1]), .s_wvalid(m_wvalid[1]), .s_wready(m_wready[1]),
        .s_bresp(m_bresp[1]), .s_bvalid(m_bvalid[1]), .s_bready(m_bready[1]),
        .s_araddr(m_araddr[1]), .s_arvalid(m_arvalid[1]), .s_arready(m_arready[1]),
        .s_rdata(m_rdata[1]), .s_rresp(m_rresp[1]), .s_rvalid(m_rvalid[1]), .s_rready(m_rready[1]),
        .m_awaddr(c_awaddr), .m_awvalid(c_awvalid), .m_awready(c_awready),
        .m_wdata(c_wdata), .m_wstrb(c_wstrb), .m_wvalid(c_wvalid), .m_wready(c_wready),
        .m_bresp(c_bresp), .m_bvalid(c_bvalid), .m_bready(c_bready),
        .m_araddr(c_araddr), .m_arvalid(c_arvalid), .m_arready(c_arready),
        .m_rdata(c_rdata), .m_rresp(c_rresp), .m_rvalid(c_rvalid), .m_rready(c_rready));

    wire uart_txd; wire irq_host;
    cms_subsystem_0 dut_cms (
        .satellite_gpio(4'b0000), .aclk_ctrl(clk), .aresetn_ctrl(rstn), .interrupt_host(irq_host),
        .interrupt_hbm_cattrip(1'b0), .hbm_temp_1(7'd0), .hbm_temp_2(7'd0),
        .satellite_uart_rxd(1'b1), .satellite_uart_txd(uart_txd),
        .s_axi_ctrl_awaddr({14'd0, c_awaddr}), .s_axi_ctrl_awprot(3'b000), .s_axi_ctrl_awvalid(c_awvalid),
        .s_axi_ctrl_awready(c_awready), .s_axi_ctrl_wdata(c_wdata), .s_axi_ctrl_wstrb(c_wstrb),
        .s_axi_ctrl_wvalid(c_wvalid), .s_axi_ctrl_wready(c_wready), .s_axi_ctrl_bresp(c_bresp),
        .s_axi_ctrl_bvalid(c_bvalid), .s_axi_ctrl_bready(c_bready),
        .s_axi_ctrl_araddr({14'd0, c_araddr}), .s_axi_ctrl_arprot(3'b000), .s_axi_ctrl_arvalid(c_arvalid),
        .s_axi_ctrl_arready(c_arready), .s_axi_ctrl_rdata(c_rdata), .s_axi_ctrl_rresp(c_rresp),
        .s_axi_ctrl_rvalid(c_rvalid), .s_axi_ctrl_rready(c_rready));

    // CMS-side transaction log
    always @(posedge clk) begin
        if (c_arvalid && c_arready) $display("%t   AR 0x%05h", $time, c_araddr);
        if (c_rvalid && c_rready)   $display("%t   R  0x%08h resp %0d", $time, c_rdata, c_rresp);
        if (c_awvalid && c_awready) $display("%t   AW 0x%05h", $time, c_awaddr);
        if (c_wvalid && c_wready)   $display("%t   W  0x%08h", $time, c_wdata);
        if (c_bvalid && c_bready)   $display("%t   B  resp %0d", $time, c_bresp);
    end

    int errors = 0;
    // posted write: returns once AW and W are accepted (bready is held high, like a host bridge)
    task automatic host_post(input logic [63:0] a, input logic [63:0] d);
        @(posedge clk); awaddr <= a; wdata <= d; awvalid <= 1; wvalid <= 1;
        fork
            begin do @(posedge clk); while (!awready); awvalid <= 0; end
            begin do @(posedge clk); while (!wready);  wvalid  <= 0; end
        join
    endtask
    // write and wait for its response
    task automatic host_wr(input logic [63:0] a, input logic [63:0] d);
        int to = 0;
        host_post(a, d);
        while (!bvalid && to < 2000) begin @(posedge clk); to++; end
        if (to >= 2000) begin $display("TIMEOUT write 0x%h", a); errors++; end
        @(posedge clk);
    endtask
    task automatic host_rd(input logic [63:0] a, output logic [63:0] d, output logic [1:0] resp);
        int to = 0;
        @(posedge clk); araddr <= a; arvalid <= 1;
        do @(posedge clk); while (!arready); arvalid <= 0;
        rready <= 1; do begin @(posedge clk); to++; end while (!rvalid && to < 2000); d = rdata; resp = rresp; rready <= 0;
        if (to >= 2000) begin $display("TIMEOUT read 0x%h", a); errors++; d = 'x; end
    endtask
    task automatic cms_wr(input logic [17:0] a, input logic [31:0] d);
        host_wr(A_PAGE, {46'd0, a[17:10], 10'd0});
        host_wr(A_WIN + {a[9:2], 3'b000}, {32'd0, d});
    endtask
    task automatic cms_rd(input logic [17:0] a, output logic [31:0] d, output logic [1:0] resp);
        logic [63:0] v;
        host_wr(A_PAGE, {46'd0, a[17:10], 10'd0});
        host_rd(A_WIN + {a[9:2], 3'b000}, v, resp); d = v[31:0];
    endtask
    task automatic expect32(input string what, input logic [31:0] got, input logic [31:0] exp, input logic [1:0] resp);
        if (got !== exp || resp !== 2'b00) begin
            $display("FAIL %-44s got 0x%08h resp %0d, expected 0x%08h", what, got, resp, exp); errors++;
        end else $display("ok   %-44s 0x%08h", what, got);
    endtask

    initial begin
        logic [63:0] v; logic [31:0] d; logic [1:0] r;
        repeat (20) @(posedge clk); rstn <= 1; repeat (200) @(posedge clk);
        $display("---- part 1: every access waits for its response");
        host_rd(A_ID, v, r);   if (v !== SHIM_ID) begin $display("FAIL shim id 0x%h", v); errors++; end else $display("ok   shim id");
        host_wr(A_PAGE, 64'h20000); host_rd(A_PAGE, v, r);
        expect32("PAGE readback 0x20000", v[31:0], 32'h20000, r);
        cms_wr(18'h00000, 32'hDEADBEEF); cms_rd(18'h00000, d, r); expect32("firmware BRAM word 0", d, 32'hDEADBEEF, r);
        cms_wr(18'h1FFFC, 32'h12345678); cms_rd(18'h1FFFC, d, r); expect32("firmware BRAM last word", d, 32'h12345678, r);
        cms_rd(18'h2A000, d, r); expect32("build info 0x2A000 (date)", d, 32'h20231002, r);
        cms_rd(18'h2A004, d, r); expect32("build info 0x2A004 (version 4.0)", d, 32'h00040000, r);
        cms_rd(18'h20000, d, r); expect32("reset GPIO after reset", d, 32'h0, r);
        cms_wr(18'h20000, 1);    cms_rd(18'h20000, d, r); expect32("reset GPIO = 1 (waited)", d, 32'h1, r);
        cms_wr(18'h20000, 0);    cms_rd(18'h20000, d, r); expect32("reset GPIO = 0 (waited)", d, 32'h0, r);
        // the board's --diag T2/T3 (11/26): regmap word lands, host mutex GPIO does not
        cms_wr(18'h29FF0, 32'hA2B3C4D5); cms_rd(18'h29FF0, d, r); expect32("regmap 0x29ff0 (board: lands)", d, 32'hA2B3C4D5, r);
        cms_wr(18'h21000, 1);    cms_rd(18'h21000, d, r); expect32("host mutex GPIO = 1 (board: reads 0)", d, 32'h1, r);
        cms_wr(18'h21000, 0);    cms_rd(18'h21000, d, r); expect32("host mutex GPIO = 0", d, 32'h0, r);

        $display("---- part 2: the board's release sequence, posted like the host does (page 0x0 before, as after the verify)");
        host_wr(A_PAGE, 64'h0);
        fork
            begin host_post(A_PAGE, 64'h20000); host_post(A_WIN, 64'h1); end
            begin repeat (2) @(posedge clk); host_rd(A_WIN, v, r); end
        join
        $display("info posted sequence: first GPIO read returns 0x%08h (board printed 0)", v[31:0]);
        if (v[31:0] !== 32'h0) $display("info -> the race did NOT reproduce here");
        repeat (20) @(posedge clk);
        host_rd(A_WIN, v, r);    expect32("reset GPIO, next read (write has landed)", v[31:0], 32'h1, r);
        host_rd(A_LAST, v, r);   $display("info LAST = 0x%h", v);

        // part 3 (11/26): a host 64-bit store arriving as two beats to the same 8-byte slot (low word wstrb 0x0F, then
        // high word wstrb 0xF0). Shim 1.1 forwarded both, and AXI GPIO (ignores strobes) stored the second beat's 0:
        // the board's failure. Shim 1.2 answers a window beat with wstrb[3:0] == 0 without a CMS access.
        $display("---- part 3: 64-bit store split in two 32-bit beats, vs one 32-bit beat");
        host_wr(A_PAGE, 64'h20000);
        wstrb = 8'hFF; host_wr(A_WIN, 64'h0);                       // GPIO = 0
        wstrb = 8'h0F; host_wr(A_WIN, 64'h0000_0000_0000_0001);     // low half of a 64-bit store of 1
        wstrb = 8'hF0; host_wr(A_WIN + 4, 64'h0000_0000_0000_0000); // high half (value 0); low lanes 0
        wstrb = 8'hFF; host_rd(A_WIN, v, r);
        expect32("reset GPIO after a split 64-bit store (shim 1.2)", v[31:0], 32'h1, r);
        wstrb = 8'hFF; host_wr(A_WIN, 64'h0);                       // back to 0 for the 32-bit case
        wstrb = 8'h0F; host_wr(A_WIN, 64'h1);                       // one 32-bit store
        wstrb = 8'hFF; host_rd(A_WIN, v, r);   expect32("reset GPIO after one 32-bit beat", v[31:0], 32'h1, r);
        host_wr(A_PAGE, 64'h1FC00);
        wstrb = 8'h0F; host_wr(A_WIN + 8*252, 64'hA1B2C3D4);        // firmware 0x1FFF0, split like the board
        wstrb = 8'hF0; host_wr(A_WIN + 8*252 + 4, 64'h0);
        wstrb = 8'hFF; host_rd(A_WIN + 8*252, v, r); expect32("firmware word after a split store (strobes kept)", v[31:0], 32'hA1B2C3D4, r);
        $display("RESULT %s (%0d errors)", errors ? "FAIL" : "PASS", errors);
        $finish;
    end
    initial begin #5ms; $display("RESULT FAIL (global timeout)"); $finish; end
endmodule
