// Unit test: host CSR accesses -> axil_split2 -> {mock vFPGA regs, cms_shim -> mock CMS regs}.
// Random ready/valid delays on every slave channel. Run with run_tb.sh.
`timescale 1ns/1ps
module tb_cms_shim;
    localparam int AW = 64, DW = 64;
    logic clk = 0, rstn = 0;
    always #2 clk = ~clk;

    // host master
    logic [AW-1:0] awaddr, araddr; logic awvalid = 0, awready, wvalid = 0, wready, bvalid, bready = 0;
    logic arvalid = 0, arready, rvalid, rready = 0;
    logic [DW-1:0] wdata, rdata; logic [7:0] wstrb; logic [1:0] bresp, rresp;

    // split outputs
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

    // shim on port 1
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

    // ---------------- mock CMS: 32-bit words, AW and W may arrive in any order, random readies
    logic [31:0] cms_mem [logic [17:0]];
    int n_cms_rd = 0, n_cms_wr = 0;
    logic [17:0] cw_a; logic [31:0] cw_d; logic cw_ha = 0, cw_hd = 0;
    always @(posedge clk) begin
        c_awready <= ($urandom % 3 == 0) && !cw_ha;
        c_wready  <= ($urandom % 3 == 0) && !cw_hd;
        if (c_awvalid && c_awready) begin cw_a = c_awaddr; cw_ha = 1; end
        if (c_wvalid && c_wready)   begin cw_d = c_wdata;  cw_hd = 1; end
        if (cw_ha && cw_hd && !c_bvalid) begin cms_mem[cw_a] = cw_d; c_bvalid <= 1; c_bresp <= 0; n_cms_wr++; cw_ha = 0; cw_hd = 0; end
        if (c_bvalid && c_bready) c_bvalid <= 0;
    end
    logic cr_h = 0; logic [17:0] cr_a;
    always @(posedge clk) begin
        c_arready <= ($urandom % 3 == 0) && !cr_h;
        if (c_arvalid && c_arready) begin cr_a = c_araddr; cr_h = 1; end
        if (cr_h && !c_rvalid && ($urandom % 2)) begin
            c_rdata <= cms_mem.exists(cr_a) ? cms_mem[cr_a] : 32'hDEAD0000 | cr_a[15:0]; c_rresp <= 0; c_rvalid <= 1; cr_h = 0; n_cms_rd++;
        end
        if (c_rvalid && c_rready) c_rvalid <= 0;
    end
    initial begin c_bvalid = 0; c_rvalid = 0; end

    // ---------------- mock vFPGA regs on port 0
    logic [63:0] app_mem [logic [15:0]];
    logic [15:0] aw0_a; logic [63:0] aw0_d; logic aw0_ha = 0, aw0_hd = 0;
    always @(posedge clk) begin
        m_awready[0] <= ($urandom % 2) && !aw0_ha;
        m_wready[0]  <= ($urandom % 2) && !aw0_hd;
        if (m_awvalid[0] && m_awready[0]) begin aw0_a = m_awaddr[0][15:0]; aw0_ha = 1; end
        if (m_wvalid[0] && m_wready[0])   begin aw0_d = m_wdata[0];        aw0_hd = 1; end
        if (aw0_ha && aw0_hd && !m_bvalid[0]) begin app_mem[aw0_a] = aw0_d; m_bvalid[0] <= 1; m_bresp[0] <= 0; aw0_ha = 0; aw0_hd = 0; end
        if (m_bvalid[0] && m_bready[0]) m_bvalid[0] <= 0;
    end
    logic ar0_h = 0; logic [15:0] ar0_a;
    always @(posedge clk) begin
        m_arready[0] <= ($urandom % 2) && !ar0_h;
        if (m_arvalid[0] && m_arready[0]) begin ar0_a = m_araddr[0][15:0]; ar0_h = 1; end
        if (ar0_h && !m_rvalid[0]) begin m_rdata[0] <= app_mem.exists(ar0_a) ? app_mem[ar0_a] : 64'hA5A5_0000_0000_0000 | ar0_a; m_rresp[0] <= 0; m_rvalid[0] <= 1; ar0_h = 0; end
        if (m_rvalid[0] && m_rready[0]) m_rvalid[0] <= 0;
    end
    initial begin m_bvalid[0] = 0; m_rvalid[0] = 0; end

    // ---------------- host tasks
    task automatic wr(input logic [15:0] a, input logic [63:0] d);
        int t = 0;
        @(negedge clk); awaddr = {48'h0, a}; wdata = d; wstrb = 8'hFF;
        fork
            begin awvalid = 1; do @(posedge clk); while (!awready); @(negedge clk); awvalid = 0; end
            begin repeat ($urandom % 3) @(negedge clk); wvalid = 1; do @(posedge clk); while (!wready); @(negedge clk); wvalid = 0; end
        join
        bready = 1; do @(posedge clk); while (!bvalid); @(negedge clk); bready = 0;
    endtask
    task automatic rd(input logic [15:0] a, output logic [63:0] d);
        @(negedge clk); araddr = {48'h0, a}; arvalid = 1;
        do @(posedge clk); while (!arready); @(negedge clk); arvalid = 0;
        repeat ($urandom % 3) @(negedge clk);
        rready = 1; do @(posedge clk); while (!rvalid); d = rdata; @(negedge clk); rready = 0;
    endtask

    int errors = 0, checks = 0;
    task automatic expect64(input string what, input logic [63:0] got, input logic [63:0] exp);
        checks++;
        if (got !== exp) begin errors++; $display("FAIL %s: got %h expected %h", what, got, exp); end
    endtask

    logic [63:0] v;
    logic [63:0] model_app [logic [15:0]];
    logic [31:0] model_cms [logic [17:0]];
    logic [17:0] page;
    initial begin
        cms_mem[18'h28000] = 32'h74736574;   // magic
        cms_mem[18'h2830C] = 32'h00000001;   // STATUS2 ready
        cms_mem[18'h28028] = 32'd12050;      // 12V_PEX ins (mV)
        repeat (10) @(posedge clk); rstn = 1; repeat (5) @(posedge clk);

        rd(16'hF008, v); expect64("shim id", v, 64'h434D_5350_0001_0002);
        rd(16'hF000, v); expect64("default page", v, 64'h28000);
        rd(16'hF800, v); expect64("magic", v, 64'h74736574);
        rd(16'hF800 + 8 * (18'h30C >> 2), v); expect64("status2", v, 64'h1);
        rd(16'hF800 + 8 * (18'h028 >> 2), v); expect64("12V_PEX ins", v, 64'd12050);
        wr(16'h0010, 64'h1122_3344_5566_7788); rd(16'h0010, v); expect64("app reg", v, 64'h1122_3344_5566_7788);
        rd(16'hEFF8, v); expect64("app top", v, 64'hA5A5_0000_0000_EFF8);
        wr(16'hF000, 64'h20000); rd(16'hF000, v); expect64("page set", v, 64'h20000);
        wr(16'hF800, 64'hFFFF_FFFF_0000_0001);  // release MB reset: CMS 0x20000 = 1 (upper half dropped)
        expect64("mb reset write", {32'd0, cms_mem[18'h20000]}, 64'h1);

        // random mix against reference models
        page = 18'h20000;
        for (int i = 0; i < 3000; i++) begin
            int k = $urandom % 6;
            if (k == 0) begin
                logic [15:0] a = {($urandom % 16'hF000) & 16'hFFF8}; logic [63:0] d = {$urandom, $urandom};
                wr(a, d); model_app[a] = d;
            end else if (k == 1) begin
                logic [15:0] a = {($urandom % 16'hF000) & 16'hFFF8};
                rd(a, v); expect64($sformatf("app rd %h", a), v, model_app.exists(a) ? model_app[a] : (64'hA5A5_0000_0000_0000 | a));
            end else if (k == 2) begin
                page = {(18'h20000 + (($urandom % 12) << 10)) & 18'h3FC00};
                wr(16'hF000, {46'd0, page});
            end else if (k == 3) begin
                logic [7:0] s = $urandom; logic [31:0] d = $urandom; logic [17:0] ca = {page[17:10], s, 2'b00};
                wr(16'hF800 | {5'd0, s, 3'd0}, {32'hCAFE_0000, d}); model_cms[ca] = d;
            end else begin
                logic [7:0] s = $urandom; logic [17:0] ca = {page[17:10], s, 2'b00};
                rd(16'hF800 | {5'd0, s, 3'd0}, v);
                expect64($sformatf("cms rd %h", ca), v, {32'd0, model_cms.exists(ca) ? model_cms[ca] :
                         (cms_mem.exists(ca) ? cms_mem[ca] : (32'hDEAD0000 | ca[15:0]))});
            end
        end
        $display("RESULT %s: %0d checks, %0d errors, CMS reads %0d writes %0d", errors == 0 ? "PASS" : "FAIL", checks, errors, n_cms_rd, n_cms_wr);
        $finish;
    end
    initial begin #20ms; $display("RESULT FAIL: timeout"); $finish; end
endmodule
