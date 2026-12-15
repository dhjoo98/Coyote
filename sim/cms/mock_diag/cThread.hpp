// Mock of coyote::cThread for cms_power_read --diag: the shim window over a model of the CMS address map.
// MODE (env MOCK_MODE): ok | nowrite (no CMS write lands) | bit17 (writes drop address bit 17) | gpio (reset GPIO ignores
// writes) | split (the board, 11/26: a 64-bit store arrives as two beats to the same slot, low word wstrb 0x0F then high
// word wstrb 0xF0 with zero low lanes; the shim forwards both; BRAMs honor strobes, AXI GPIO does not).
#pragma once
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <unistd.h>
namespace coyote {
struct cThread {
    std::map<uint32_t, uint32_t> mem;   // CMS byte address -> word
    uint32_t page = 0x28000, last = 0;
    std::string mode;
    cThread(int, pid_t) {
        const char *m = std::getenv("MOCK_MODE"); mode = m ? m : "ok";
        mem[0x2A000] = 0x20231002; mem[0x2A004] = 0x00040000; mem[0x2A008] = 5; mem[0x2A00C] = 0x003af79a;
        // firmware BRAM initialized in the bitstream, from the same ELF the tool reads
        const char *fw = std::getenv("MOCK_FW");
        FILE *f = std::fopen(fw, "rb"); std::fseek(f, 0, SEEK_END); long n = std::ftell(f); std::fseek(f, 0, SEEK_SET);
        std::string b(n, '\0'); if (std::fread(&b[0], 1, n, f) != (size_t)n) std::abort(); std::fclose(f);
        auto u32 = [&](size_t o) { uint32_t v; std::memcpy(&v, &b[o], 4); return v; };
        auto u16 = [&](size_t o) { uint16_t v; std::memcpy(&v, &b[o], 2); return (uint32_t)v; };
        for (uint32_t i = 0; i < u16(44); i++) {
            size_t ph = u32(28) + i * u16(42); if (u32(ph) != 1) continue;
            uint32_t off = u32(ph + 4), pa = u32(ph + 12) - 0xF0000000, fs = u32(ph + 16);
            for (uint32_t k = 0; k < fs; k++) { uint32_t a = pa + k; mem[a & ~3u] |= (uint32_t)(uint8_t)b[off + k] << (8 * (a % 4)); }
        }
    }
    uint32_t cms_rd(uint32_t a) {
        if (a >= 0x20000 && a < 0x21000 && (a & 0xFFF) != 0) return 0;
        return mem.count(a) ? mem[a] : 0;
    }
    void cms_wr(uint32_t a, uint32_t v, uint32_t strb) {
        if (mode == "nowrite") return;
        if (mode == "bit17") a &= 0x1FFFF;
        if (mode == "gpio" && a == 0x20000) return;
        if (a >= 0x2A000 && a < 0x2B000) return;          // build info is read only
        if (a == 0x20000 || a == 0x21000) { mem[a] = v & 1;            // AXI GPIO data: strobes ignored
            // env MOCK_SC=<sc_mode>: a released MicroBlaze fills the register map (magic, versions, STATUS with that
            // sc_mode, STATUS2 0, 12 V PEX 12000 mV / 1500 mA instantaneous)
            const char *sc = std::getenv("MOCK_SC");
            if (a == 0x20000 && (v & 1) && sc) {
                mem[0x28000] = 0x74736574; mem[0x28004] = 0x0c01051a; mem[0x28c4c] = 0x0c01002d;
                mem[0x28008] = ((uint32_t)std::atoi(sc) << 28) | 1; mem[0x2830c] = 0;
                mem[0x28028] = 12000; mem[0x280d0] = 1500;
            }
            return; }
        uint32_t m = 0; for (int i = 0; i < 4; i++) if (strb >> i & 1) m |= 0xFFu << (8 * i);
        mem[a] = (mem.count(a) ? mem[a] : 0) & ~m | v & m;
    }
    void beat(uint32_t offs, uint64_t data, uint32_t strb) {   // one AXI-Lite beat at the shim
        if (offs == 7680) { if ((strb & 7) == 7) page = (uint32_t)data & 0x3FC00; }
        else if (offs >= 7936 && offs < 8192) cms_wr(page + 4 * (offs - 7936), (uint32_t)data, strb & 0xF);
    }
    void setCSR(uint64_t val, uint32_t offs) {
        if (mode == "split") { beat(offs, val & 0xFFFFFFFFull, 0x0F); beat(offs, val & ~0xFFFFFFFFull, 0xF0); }
        else beat(offs, val, 0xFF);
    }
    void setCSR32(uint32_t v, uint32_t offs) { beat(offs, v, 0x0F); }
    uint64_t getCSR(uint32_t offs) {
        if (offs == 7680) return page;
        if (offs == 7681) return 0x434D535000010001ull;
        if (offs == 7682) return last;
        if (offs >= 7936 && offs < 8192) return cms_rd(page + 4 * (offs - 7936));
        return 0;
    }
};
}
