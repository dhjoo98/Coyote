/**
 * axil_split2: AXI4-Lite 1-to-2 demultiplexer (one outstanding read and one outstanding write).
 *
 * Transactions whose address bits [SEL_HI:SEL_LO] equal SEL_VAL go to port 1, everything else to port 0.
 * Used to carve the card-management (CMS) window out of the top of a vFPGA's 64 KB user control space.
 * Flat ports so it can be simulated without the Coyote packages.
 */
module axil_split2 #(
    parameter integer AW      = 64,
    parameter integer DW      = 64,
    parameter integer SEL_LO  = 12,
    parameter integer SEL_HI  = 15,
    parameter integer SEL_VAL = 15
) (
    input  logic            aclk,
    input  logic            aresetn,

    // slave (from the crossbar)
    input  logic [AW-1:0]   s_awaddr,
    input  logic [2:0]      s_awprot,
    input  logic            s_awvalid,
    output logic            s_awready,
    input  logic [DW-1:0]   s_wdata,
    input  logic [DW/8-1:0] s_wstrb,
    input  logic            s_wvalid,
    output logic            s_wready,
    output logic [1:0]      s_bresp,
    output logic            s_bvalid,
    input  logic            s_bready,
    input  logic [AW-1:0]   s_araddr,
    input  logic [2:0]      s_arprot,
    input  logic            s_arvalid,
    output logic            s_arready,
    output logic [DW-1:0]   s_rdata,
    output logic [1:0]      s_rresp,
    output logic            s_rvalid,
    input  logic            s_rready,

    // masters: index 0 = default (vFPGA), index 1 = selected window (CMS)
    output logic [AW-1:0]   m_awaddr  [2],
    output logic [2:0]      m_awprot  [2],
    output logic            m_awvalid [2],
    input  logic            m_awready [2],
    output logic [DW-1:0]   m_wdata   [2],
    output logic [DW/8-1:0] m_wstrb   [2],
    output logic            m_wvalid  [2],
    input  logic            m_wready  [2],
    input  logic [1:0]      m_bresp   [2],
    input  logic            m_bvalid  [2],
    output logic            m_bready  [2],
    output logic [AW-1:0]   m_araddr  [2],
    output logic [2:0]      m_arprot  [2],
    output logic            m_arvalid [2],
    input  logic            m_arready [2],
    input  logic [DW-1:0]   m_rdata   [2],
    input  logic [1:0]      m_rresp   [2],
    input  logic            m_rvalid  [2],
    output logic            m_rready  [2]
);

    // ---------------------------------------------------------------- write
    logic          w_busy, aw_pend, w_pend, w_sel;
    logic [AW-1:0] aw_addr;
    logic [2:0]    aw_prot;

    assign s_awready = aresetn & ~w_busy;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            w_busy <= 1'b0; aw_pend <= 1'b0; w_pend <= 1'b0; w_sel <= 1'b0;
        end else begin
            if (s_awvalid && s_awready) begin
                w_busy  <= 1'b1;
                aw_pend <= 1'b1;
                w_pend  <= 1'b1;
                w_sel   <= (s_awaddr[SEL_HI:SEL_LO] == SEL_VAL);
                aw_addr <= s_awaddr;
                aw_prot <= s_awprot;
            end
            if (aw_pend && m_awready[w_sel]) aw_pend <= 1'b0;
            if (w_pend && s_wvalid && m_wready[w_sel]) w_pend <= 1'b0;
            if (w_busy && !aw_pend && !w_pend && m_bvalid[w_sel] && s_bready) w_busy <= 1'b0;
        end
    end

    always_comb begin
        for (int i = 0; i < 2; i++) begin
            m_awaddr[i]  = aw_addr;
            m_awprot[i]  = aw_prot;
            m_awvalid[i] = aw_pend && (w_sel == i);
            m_wdata[i]   = s_wdata;
            m_wstrb[i]   = s_wstrb;
            m_wvalid[i]  = w_busy && w_pend && s_wvalid && (w_sel == i);
            m_bready[i]  = w_busy && !aw_pend && !w_pend && s_bready && (w_sel == i);
        end
        s_wready = w_busy && w_pend && m_wready[w_sel];
        s_bvalid = w_busy && !aw_pend && !w_pend && m_bvalid[w_sel];
        s_bresp  = m_bresp[w_sel];
    end

    // ---------------------------------------------------------------- read
    logic          r_busy, ar_pend, r_sel;
    logic [AW-1:0] ar_addr;
    logic [2:0]    ar_prot;

    assign s_arready = aresetn & ~r_busy;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            r_busy <= 1'b0; ar_pend <= 1'b0; r_sel <= 1'b0;
        end else begin
            if (s_arvalid && s_arready) begin
                r_busy  <= 1'b1;
                ar_pend <= 1'b1;
                r_sel   <= (s_araddr[SEL_HI:SEL_LO] == SEL_VAL);
                ar_addr <= s_araddr;
                ar_prot <= s_arprot;
            end
            if (ar_pend && m_arready[r_sel]) ar_pend <= 1'b0;
            if (r_busy && !ar_pend && m_rvalid[r_sel] && s_rready) r_busy <= 1'b0;
        end
    end

    always_comb begin
        for (int i = 0; i < 2; i++) begin
            m_araddr[i]  = ar_addr;
            m_arprot[i]  = ar_prot;
            m_arvalid[i] = ar_pend && (r_sel == i);
            m_rready[i]  = r_busy && !ar_pend && s_rready && (r_sel == i);
        end
        s_rvalid = r_busy && !ar_pend && m_rvalid[r_sel];
        s_rdata  = m_rdata[r_sel];
        s_rresp  = m_rresp[r_sel];
    end

endmodule
