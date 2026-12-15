/**
 * cms_shim: maps a 4 KB window of 64-bit host CSRs onto the 32-bit AXI4-Lite register space of the
 * AMD Alveo CMS subsystem (cms_subsystem 4.0, PG348). One transaction at a time.
 *
 * Window layout (byte offset inside the 4 KB window; host CSR index = offset / 8):
 *   slot   0  (0x000)  PAGE   RW  CMS byte base address of the data window (bits [17:10]; 1 KB aligned)
 *   slot   1  (0x008)  ID     RO  64'h434D_5350_0001_0002 ("CMSP", version 1.2): the shim is present
 *   slot   2  (0x010)  LAST   RO  {bresp of the last CMS write, rresp of the last CMS read}
 *   slots 256-511 (0x800-0xFF8)   CMS register PAGE + 4 * (slot - 256), low 32 bits of the CSR
 * Version 1.2 (11/26): a window write with wstrb[3:0] == 0 (the high-word beat of a host 64-bit store) is answered OKAY
 * without a CMS access; 1.1 forwarded it with zero strobes, and AXI GPIO, which ignores strobes, stored its 0.
 * Useful CMS pages: 0x20000 (MicroBlaze reset GPIO, write 1 to release), 0x28000-0x283FF (host register map:
 * magic, status, sensors as {max, avg, ins} triples), 0x28400-0x29FFF (rest of the map), 0x2A000 (build info).
 */
module cms_shim #(
    parameter integer AW  = 64,
    parameter integer DW  = 64,
    parameter integer CAW = 18
) (
    input  logic             aclk,
    input  logic             aresetn,

    // 64-bit slave (host CSRs)
    input  logic [AW-1:0]    s_awaddr,
    input  logic             s_awvalid,
    output logic             s_awready,
    input  logic [DW-1:0]    s_wdata,
    input  logic [DW/8-1:0]  s_wstrb,
    input  logic             s_wvalid,
    output logic             s_wready,
    output logic [1:0]       s_bresp,
    output logic             s_bvalid,
    input  logic             s_bready,
    input  logic [AW-1:0]    s_araddr,
    input  logic             s_arvalid,
    output logic             s_arready,
    output logic [DW-1:0]    s_rdata,
    output logic [1:0]       s_rresp,
    output logic             s_rvalid,
    input  logic             s_rready,

    // 32-bit master (CMS s_axi_ctrl)
    output logic [CAW-1:0]   m_awaddr,
    output logic             m_awvalid,
    input  logic             m_awready,
    output logic [31:0]      m_wdata,
    output logic [3:0]       m_wstrb,
    output logic             m_wvalid,
    input  logic             m_wready,
    input  logic [1:0]       m_bresp,
    input  logic             m_bvalid,
    output logic             m_bready,
    output logic [CAW-1:0]   m_araddr,
    output logic             m_arvalid,
    input  logic             m_arready,
    input  logic [31:0]      m_rdata,
    input  logic [1:0]       m_rresp,
    input  logic             m_rvalid,
    output logic             m_rready
);
    localparam logic [63:0] SHIM_ID = 64'h434D_5350_0001_0002;

    typedef enum logic [2:0] {IDLE, RD_CMS, RD_RESP, WR_CMS, WR_BRESP_CMS, WR_RESP} state_t;
    state_t st;

    logic [CAW-1:0] page;
    logic [1:0]     last_rresp, last_bresp;
    logic [CAW-1:0] cms_addr;
    logic           aw_done, w_done;
    logic           ar_issued;

    // a host offset maps to the CMS when bit 11 is set
    function automatic logic [CAW-1:0] map_addr(input logic [CAW-1:0] pg, input logic [AW-1:0] a);
        return {pg[CAW-1:10], a[10:3], 2'b00};
    endfunction

    assign s_arready = (st == IDLE) && aresetn;
    assign s_awready = (st == IDLE) && aresetn && !s_arvalid && s_wvalid;
    assign s_wready  = (st == IDLE) && aresetn && !s_arvalid && s_awvalid;

    assign m_araddr  = cms_addr;
    assign m_awaddr  = cms_addr;
    assign m_arvalid = (st == RD_CMS) && !ar_issued;
    assign m_rready  = (st == RD_CMS);
    assign m_awvalid = (st == WR_CMS) && !aw_done;
    assign m_wvalid  = (st == WR_CMS) && !w_done;
    assign m_bready  = (st == WR_BRESP_CMS);

    assign s_rvalid  = (st == RD_RESP);
    assign s_bvalid  = (st == WR_RESP);

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            st <= IDLE; page <= 18'h28000; last_rresp <= 2'b00; last_bresp <= 2'b00;
            aw_done <= 1'b0; w_done <= 1'b0; ar_issued <= 1'b0;
            s_rdata <= '0; s_rresp <= 2'b00; s_bresp <= 2'b00;
            m_wdata <= '0; m_wstrb <= '0; cms_addr <= '0;
        end else begin
            case (st)
            IDLE: begin
                if (s_arvalid) begin
                    if (s_araddr[11]) begin
                        cms_addr  <= map_addr(page, s_araddr);
                        ar_issued <= 1'b0;
                        st        <= RD_CMS;
                    end else begin
                        case (s_araddr[10:3])
                            8'd0:    s_rdata <= {{(64-CAW){1'b0}}, page};
                            8'd1:    s_rdata <= SHIM_ID;
                            8'd2:    s_rdata <= {60'd0, last_bresp, last_rresp};
                            default: s_rdata <= '0;
                        endcase
                        s_rresp <= 2'b00;
                        st      <= RD_RESP;
                    end
                end else if (s_awvalid && s_wvalid) begin
                    // A host 64-bit store arrives as two beats to the same slot (low word wstrb 0x0F, then high word
                    // wstrb 0xF0). The CMS registers are 32 bits, so a window beat with no low strobes has nothing for
                    // the CMS: answer OKAY without a CMS access (AXI GPIO ignores strobes and would store its 0).
                    if (s_awaddr[11] && s_wstrb[3:0] == 4'b0000) begin
                        s_bresp <= 2'b00;
                        st      <= WR_RESP;
                    end else if (s_awaddr[11]) begin
                        cms_addr <= map_addr(page, s_awaddr);
                        m_wdata  <= s_wdata[31:0];
                        m_wstrb  <= s_wstrb[3:0];
                        aw_done  <= 1'b0;
                        w_done   <= 1'b0;
                        st       <= WR_CMS;
                    end else begin
                        if (s_awaddr[10:3] == 8'd0 && s_wstrb[2:0] == 3'b111)
                            page <= {s_wdata[CAW-1:10], 10'd0};
                        s_bresp <= 2'b00;
                        st      <= WR_RESP;
                    end
                end
            end
            // read: AR and R share the state (arvalid held until accepted, then rready)
            RD_CMS: begin
                if (m_arvalid && m_arready) ar_issued <= 1'b1;
                if (m_rvalid) begin
                    s_rdata    <= {32'd0, m_rdata};
                    s_rresp    <= m_rresp;
                    last_rresp <= m_rresp;
                    st         <= RD_RESP;
                end
            end
            RD_RESP: if (s_rready) st <= IDLE;
            WR_CMS: begin
                if (m_awready) aw_done <= 1'b1;
                if (m_wready)  w_done  <= 1'b1;
                if ((aw_done || m_awready) && (w_done || m_wready)) st <= WR_BRESP_CMS;
            end
            WR_BRESP_CMS: begin
                if (m_bvalid) begin
                    s_bresp    <= m_bresp;
                    last_bresp <= m_bresp;
                    st         <= WR_RESP;
                end
            end
            WR_RESP: if (s_bready) st <= IDLE;
            default: st <= IDLE;
            endcase
        end
    end
endmodule
