/**
 * cms_power_read: whole-card power of an Alveo U55C running a Coyote shell built with EN_CMS=1.
 *
 * The shell routes the top 4 KB of vFPGA 0's user control window (CSR indices 7680-8191) to the AMD card-management
 * subsystem (cms_subsystem 4.0), whose MicroBlaze reads the satellite controller's power monitors. Same sensors and
 * formula as XRT's xmc driver (xbutil examine -r electrical):
 *   card power = 12V_PEX V x I + 12V_AUX V x I + 3V3_PEX V x I      (mV x mA / 1e6 = W)
 *
 * Window layout (see hw/hdl/common/cms/cms_shim.sv): CSR 7680 = PAGE (CMS byte base, 1 KB aligned),
 * CSR 7681 = shim ID, CSR 7682 = last AXI responses, CSRs 7936-8191 = CMS registers PAGE + 4 * (index - 7936).
 *
 * Firmware: Coyote's checkpoint-based bitgen does not apply the IP's ELF association, so the CMS MicroBlaze memory is
 * empty in the bitstream. Like XRT (xmc.c: COPY_MGMT then WRITE_GPIO(GPIO_ENABLED)), this tool holds the MicroBlaze in
 * reset, copies the firmware ELF (cms_xcu55.elf from the Vivado IP, linked at 0xF0000000) into the host-visible firmware
 * window (CMS 0x00000-0x1FFFF = port B of the MicroBlaze local memory), verifies it, and releases reset.
 *
 * Usage: cms_power_read [--fw cms_xcu55.elf] [--seconds 10] [--interval_ms 200] [--csv out.csv] [--dump 1]
 * Run it next to (in another shell than) the workload; after the one-time start it only reads sensors.
 */
#include <chrono>
#include <cmath>
#include <csignal>
#include <cstdlib>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <string>
#include <thread>
#include <vector>
#include <unistd.h>
#include <boost/program_options.hpp>
#include <coyote/cThread.hpp>

namespace {
constexpr uint32_t CSR_PAGE = 7680, CSR_ID = 7681, CSR_LAST = 7682, CSR_WIN = 7936;
constexpr uint64_t SHIM_ID = 0x434D535000010001ull;
constexpr uint32_t CMS_RESET_GPIO = 0x20000, CMS_REGMAP = 0x28000;
constexpr uint32_t MAGIC = 0x74736574;
constexpr uint32_t FW_WINDOW = 0x00000, FW_SIZE = 0x20000, FW_LINK_BASE = 0xF0000000;
// register-map offsets (XRT xmc.c); each sensor is {max, avg, ins} at +0/+4/+8
constexpr uint32_t R_MAGIC = 0x0, R_VERSION = 0x4, R_STATUS = 0x8, R_ERROR = 0xC, R_STATUS2 = 0x30C, R_CORE_VERSION = 0xC4C,
                   R_HEARTBEAT = 0x2FC, R_HEARTBEAT_ERR = 0x310, R_HOST_MSG_ERR = 0x304;
constexpr uint32_t S_12V_PEX = 0x20, S_3V3_PEX = 0x2C, S_12V_AUX = 0x44, S_12V_PEX_I = 0xC8, S_12V_AUX_I = 0xD4,
                   S_VCCINT_V = 0xE0, S_VCCINT_I = 0xEC, S_FPGA_TEMP = 0xF8, S_HBM_TEMP = 0x260, S_HBM_TEMP2 = 0x2B4, S_3V3_PEX_I = 0x278,
                   S_HBM_1V2 = 0x290, S_VCC0V85_I = 0x284, S_12V_AUX1 = 0x2C0;
enum Kind { MAX = 0, AVG = 1, INS = 2 };

volatile std::sig_atomic_t stop_flag = 0;
void on_sigint(int) { stop_flag = 1; }

// Store width (board, 11/26 --diag): a host 64-bit CSR store reaches the shell as two beats to the same 8-byte slot,
// the low word (wstrb 0x0F) and then the high word (wstrb 0xF0). cms_shim (built 11/25) forwards both to the CMS; the
// BRAMs honor the zero low strobes of the second beat, but AXI GPIO ignores strobes and takes its data, 0. So every
// write to the CMS (and to PAGE) is one 32-bit store: one beat, wstrb 0x0F. Reproduced in sim/cms/tb_cms_ip.sv part 3.
#ifdef CMS_MOCK
using CtrlThread = coyote::cThread;   // the mock models setCSR (two beats) and setCSR32 (one beat)
#else
struct CtrlThread : coyote::cThread {
    using coyote::cThread::cThread;
    void setCSR32(uint32_t v, uint32_t offs) {   // low 32 bits of CSR offs: one DW store
        reinterpret_cast<volatile uint32_t *>(ctrl_reg)[2 * static_cast<size_t>(offs)] = v;
    }
};
#endif

// Ordering: the shell's AXI-Lite path does not keep a read behind earlier posted writes (axil_split2 holds a second
// write until the first one's response, but lets a read through, and cms_shim serves a pending read first). A read
// issued right after writes can therefore see the state before them. Writes stay in order among themselves, so a page
// change is fenced by reading PAGE back until it shows the new value: from then on, every earlier write has landed.
// See sim/cms/tb_cms_ip.sv part 2.
struct Cms {
    CtrlThread &t;
    uint32_t page = 0xFFFFFFFF;
    explicit Cms(CtrlThread &th) : t(th) {}
    void set_page(uint32_t p) {
        if (p == page) return;
        t.setCSR32(p, CSR_PAGE);
        for (int i = 0; static_cast<uint32_t>(t.getCSR(CSR_PAGE)) != p; i++) {
            if (i > 100000) { std::cerr << "ERROR: shim PAGE does not read back 0x" << std::hex << p << std::dec << std::endl; std::exit(6); }
        }
        page = p;
    }
    // write the MicroBlaze reset GPIO and wait (up to timeout_ms) until it reads back; returns the last value read
    uint32_t write_gpio(uint32_t v, unsigned timeout_ms = 100) {
        wr(CMS_RESET_GPIO, v);
        const auto t0 = std::chrono::steady_clock::now();
        uint32_t g = rd(CMS_RESET_GPIO);
        while (g != v && std::chrono::steady_clock::now() - t0 < std::chrono::milliseconds(timeout_ms)) g = rd(CMS_RESET_GPIO);
        return g;
    }
    uint32_t rd(uint32_t addr) {           // absolute CMS byte address
        set_page(addr & ~0x3FFu);
        return static_cast<uint32_t>(t.getCSR(CSR_WIN + ((addr & 0x3FFu) >> 2)));
    }
    void wr(uint32_t addr, uint32_t v) {     // one 32-bit store (see "Store width")
        set_page(addr & ~0x3FFu);
        t.setCSR32(v, CSR_WIN + ((addr & 0x3FFu) >> 2));
    }
    void wr64(uint32_t addr, uint32_t v) {   // the v3 way, a 64-bit store; --diag only
        set_page(addr & ~0x3FFu);
        t.setCSR(v, CSR_WIN + ((addr & 0x3FFu) >> 2));
    }
    uint32_t reg(uint32_t off) { return rd(CMS_REGMAP + off); }
    uint32_t sensor(uint32_t off, Kind k) { return reg(off + 4 * k); }
};

// The firmware window image of an ELF32 little-endian MicroBlaze file (FW_SIZE / 4 words, zero-filled); nwords = words
// up to the end of the last segment. Returns false on error.
bool elf_image(const std::string &path, std::vector<uint32_t> &img, uint32_t &nwords) {
    std::ifstream f(path, std::ios::binary);
    if (!f) { std::cerr << "ERROR: cannot open firmware " << path << std::endl; return false; }
    std::vector<unsigned char> b((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
    auto u16 = [&](size_t o) { return static_cast<uint32_t>(b[o] | (b[o + 1] << 8)); };
    auto u32 = [&](size_t o) { return static_cast<uint32_t>(b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (static_cast<uint32_t>(b[o + 3]) << 24)); };
    if (b.size() < 52 || b[0] != 0x7f || b[1] != 'E' || b[2] != 'L' || b[3] != 'F' || b[4] != 1 || b[5] != 1) {
        std::cerr << "ERROR: " << path << " is not an ELF32 little-endian file" << std::endl; return false;
    }
    img.assign(FW_SIZE / 4, 0);   // whole window, zero-filled (covers .bss)
    const uint32_t phoff = u32(28), phentsize = u16(42), phnum = u16(44);
    uint32_t hi = 0;
    for (uint32_t i = 0; i < phnum; i++) {
        const size_t ph = phoff + i * phentsize;
        if (u32(ph) != 1) continue;                               // PT_LOAD
        const uint32_t off = u32(ph + 4), paddr = u32(ph + 12), filesz = u32(ph + 16), memsz = u32(ph + 20);
        if (paddr < FW_LINK_BASE || paddr - FW_LINK_BASE + memsz > FW_SIZE || off + filesz > b.size()) {
            std::cerr << "ERROR: segment at 0x" << std::hex << paddr << " does not fit the firmware window" << std::dec << std::endl; return false;
        }
        const uint32_t base = paddr - FW_LINK_BASE;
        for (uint32_t k = 0; k < filesz; k++) {
            const uint32_t a = base + k;
            img[a / 4] |= static_cast<uint32_t>(b[off + k]) << (8 * (a % 4));
        }
        hi = std::max(hi, base + memsz);
    }
    nwords = (hi + 3) / 4;
    return true;
}

// Load an ELF32 little-endian MicroBlaze image into the firmware window; returns words written, or -1.
long load_firmware(Cms &cms, const std::string &path, bool verify) {
    std::vector<uint32_t> img;
    uint32_t nwords = 0;
    if (!elf_image(path, img, nwords)) return -1;
    for (uint32_t w = 0; w < FW_SIZE / 4; w++) cms.wr(FW_WINDOW + 4 * w, w < nwords ? img[w] : 0);
    if (verify) {
        long bad = 0;
        for (uint32_t w = 0; w < nwords; w++) if (cms.rd(FW_WINDOW + 4 * w) != img[w]) bad++;
        if (bad) { std::cerr << "ERROR: firmware readback: " << bad << " of " << nwords << " words differ" << std::endl; return -1; }
    }
    return nwords;
}

// --diag (11/26, board: the reset-GPIO write at 0x20000 never reads back). The MicroBlaze memory is initialized with
// the firmware in the bitstream (routed design: all 32 lmb_bram RAMB36s have INIT data), so the firmware verify only
// shows that reads work. Tells apart: no CMS write lands at all; write-address bit 17 lost (the write lands in the
// firmware window at addr & 0x1FFFF); a fault of the reset GPIO alone; and "dropped when a read follows it". Only runs
// with the MicroBlaze held in reset (GPIO reads 0); every firmware word it touches is restored before the last test.
// Host CMS map (xbar_1 of the IP): 0x00000 firmware (128 KB), 0x20000 reset GPIO, 0x21000 host mutex GPIO,
// 0x22000 host interrupt controller, 0x28000 register map (8 KB), 0x2A000 build info.
int diag(Cms &cms, const std::string &fw) {
    using namespace std::chrono_literals;
    std::vector<uint32_t> img;
    uint32_t nwords = 0;
    if (!elf_image(fw, img, nwords)) return 5;
    auto last = [&]() { return static_cast<uint32_t>(cms.t.getCSR(CSR_LAST)); };
    auto show = [&](const char *what, uint32_t addr, uint32_t got, int64_t exp) {
        std::printf("diag %-34s CMS 0x%05x = 0x%08x", what, addr, got);
        if (exp >= 0) std::printf("  expected 0x%08x %s", static_cast<uint32_t>(exp), got == static_cast<uint32_t>(exp) ? "ok" : "DIFFERENT");
        std::printf("\n");
    };
    auto fwexp = [&](uint32_t a) { return static_cast<int64_t>(img[a / 4]); };
    std::printf("diag shim PAGE 0x%05x LAST 0x%x\n", static_cast<uint32_t>(cms.t.getCSR(CSR_PAGE)), last());

    std::printf("diag ---- 1. reads only\n");
    show("build info date",            0x2A000, cms.rd(0x2A000), 0x20231002);
    show("build info version",         0x2A004, cms.rd(0x2A004), 0x00040000);
    show("build info +8",              0x2A008, cms.rd(0x2A008), -1);
    show("build info +C",              0x2A00C, cms.rd(0x2A00C), -1);
    const uint32_t gpio = cms.rd(CMS_RESET_GPIO);
    show("reset GPIO",                 0x20000, gpio, -1);
    show("host mutex GPIO ch1",        0x21000, cms.rd(0x21000), -1);
    show("host mutex GPIO ch2",        0x21008, cms.rd(0x21008), -1);
    show("regmap magic",               0x28000, cms.rd(0x28000), -1);
    show("firmware word 0 (GPIO alias)",  0x00000, cms.rd(0x00000), fwexp(0x00000));
    show("firmware 0x01000 (mutex alias)",0x01000, cms.rd(0x01000), fwexp(0x01000));
    show("firmware 0x09ff0 (regmap alias)",0x09FF0, cms.rd(0x09FF0), fwexp(0x09FF0));
    show("firmware 0x0a000 (build alias)",0x0A000, cms.rd(0x0A000), fwexp(0x0A000));
    show("firmware 0x1fff0",           0x1FFF0, cms.rd(0x1FFF0), fwexp(0x1FFF0));
    std::printf("diag LAST after reads 0x%x\n", last());
    if (gpio != 0) { std::printf("diag reset GPIO is not 0 (MicroBlaze released?): write tests skipped\n"); return 0; }

    std::printf("diag ---- 2. writes with the MicroBlaze held in reset\n");
    // T0, the shim's own PAGE register (not in the CMS): does it keep its value for 500 ms (no CMS / shim reset)?
    cms.set_page(0x1FC00);
    std::this_thread::sleep_for(500ms);
    std::printf("diag T0 shim PAGE 0x1fc00, after 500 ms reads 0x%05x %s\n", static_cast<uint32_t>(cms.t.getCSR(CSR_PAGE)),
                static_cast<uint32_t>(cms.t.getCSR(CSR_PAGE)) == 0x1FC00 ? "ok" : "DIFFERENT (shim reset?)");
    // T1, firmware window (bit 17 = 0; the BRAM is initialized in the bitstream, so the firmware verify does not
    // show that writes land): write, read at once, read again after 20 ms. Every byte nonzero: a lost byte strobe shows.
    cms.wr(0x1FFF0, 0xA1B2C3D4);
    const uint32_t t1a = cms.rd(0x1FFF0);
    std::this_thread::sleep_for(20ms);
    show("T1 firmware 0x1fff0, read at once", 0x1FFF0, t1a, 0xA1B2C3D4);
    show("T1 firmware 0x1fff0, after 20 ms",  0x1FFF0, cms.rd(0x1FFF0), 0xA1B2C3D4);
    std::printf("diag T1 LAST 0x%x\n", last());
    cms.wr(0x1FFF0, img[0x1FFF0 / 4]);

    // T2, register map (bit 17 = 1, BRAM, no side effects): sentinel at its alias first
    cms.wr(0x09FF0, 0x5E5E0002);
    cms.wr(0x29FF0, 0xA2B3C4D5);
    std::this_thread::sleep_for(20ms);
    show("T2 regmap 0x29ff0 after 20 ms",       0x29FF0, cms.rd(0x29FF0), 0xA2B3C4D5);
    show("T2 its alias 0x09ff0 (sentinel)",     0x09FF0, cms.rd(0x09FF0), 0x5E5E0002);
    std::printf("diag T2 LAST 0x%x\n", last());

    // T3, host mutex GPIO (AXI GPIO, same reset as the reset GPIO): a 64-bit store (v3) against a 32-bit store (v4)
    cms.wr(0x01000, 0x5E5E0003);
    cms.wr64(0x21000, 1);
    std::this_thread::sleep_for(20ms);
    show("T3 host mutex, 64-bit store of 1",    0x21000, cms.rd(0x21000), 1);
    show("T3 its alias 0x01000 (sentinel)",     0x01000, cms.rd(0x01000), 0x5E5E0003);
    cms.wr(0x21000, 1);
    std::this_thread::sleep_for(20ms);
    show("T3 host mutex, 32-bit store of 1",    0x21000, cms.rd(0x21000), 1);
    std::printf("diag T3 LAST 0x%x\n", last());
    cms.wr(0x21000, 0);
    show("T3 host mutex 0x21000 after 0",       0x21000, cms.rd(0x21000), 0);

    // restore the firmware words T2 and T3 (and, if the address bit is lost, D3's GPIO write) may have changed, then
    // check the whole image
    cms.wr(0x09FF0, img[0x09FF0 / 4]);
    cms.wr(0x01000, img[0x01000 / 4]);
    cms.wr(0x00000, img[0]);
    long bad = 0;
    for (uint32_t w = 0; w < nwords; w++) if (cms.rd(FW_WINDOW + 4 * w) != img[w]) bad++;
    std::printf("diag firmware readback before T4: %ld of %u words differ\n", bad, nwords);
    if (bad) { std::printf("diag firmware not intact: T4 skipped (run without --diag to reload)\n"); return 0; }

    // T4, the reset GPIO: one 32-bit store, no read for 20 ms, then read it and its alias (firmware word 0)
    cms.wr(CMS_RESET_GPIO, 1);
    std::this_thread::sleep_for(20ms);
    const uint32_t g4 = cms.rd(CMS_RESET_GPIO);
    const uint32_t a4 = cms.rd(0x00000);
    show("T4 reset GPIO after 20 ms",           0x20000, g4, 1);
    show("T4 its alias, firmware word 0",       0x00000, a4, fwexp(0x00000));
    std::printf("diag T4 LAST 0x%x\n", last());
    if (a4 != img[0]) { cms.wr(0x00000, img[0]); show("T4 firmware word 0 restored", 0x00000, cms.rd(0x00000), fwexp(0x00000)); }
    if (g4 == 1) {
        const auto t0 = std::chrono::steady_clock::now();
        uint32_t magic = 0;
        while (std::chrono::steady_clock::now() - t0 < 10s && (magic = cms.reg(R_MAGIC)) != MAGIC) std::this_thread::sleep_for(100ms);
        std::printf("diag MicroBlaze released by T4; regmap magic 0x%08x after %.1f s\n", magic,
                    std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count());
    }
    return 0;
}

struct Sample {
    double t_s, v12p, i12p, v3p, i3p, v12a, i12a, vint, iint, t_fpga, t_hbm, t_hbm2;
    double p12p() const { return v12p * i12p / 1e6; }
    double p3p() const { return v3p * i3p / 1e6; }
    double p12a() const { return v12a * i12a / 1e6; }
    double total() const { return p12p() + p3p() + p12a(); }
    double pint() const { return vint * iint / 1e6; }
};
}  // namespace

int main(int argc, char *argv[]) {
    namespace po = boost::program_options;
    double seconds = 10.0;
    unsigned interval_ms = 200, vfpga = 0;
    std::string csv, fw = "cms_xcu55.elf";
    bool dump = false, no_init = false, reload_fw = false, run_diag = false;
    po::options_description opts("cms_power_read options");
    opts.add_options()
        ("help,h", "help")
        ("seconds,s", po::value<double>(&seconds)->default_value(10.0), "sampling time (0 = until Ctrl-C)")
        ("interval_ms,i", po::value<unsigned>(&interval_ms)->default_value(200), "sample interval")
        ("csv,o", po::value<std::string>(&csv), "write samples to this CSV file")
        ("dump,d", po::value<bool>(&dump)->default_value(false), "dump register map 0x28000-0x283FC once")
        ("fw", po::value<std::string>(&fw)->default_value("cms_xcu55.elf"), "CMS firmware ELF (from the Vivado IP, fw/cms_xcu55.elf)")
        ("reload_fw", po::bool_switch(&reload_fw), "reload the firmware even if the CMS is already running")
        ("no_init", po::bool_switch(&no_init), "do not touch the CMS reset GPIO or firmware (read only)")
        ("diag", po::bool_switch(&run_diag), "CMS address-path diagnostic (reads, then write tests if the MicroBlaze is held in reset), then exit")
        ("vfpga", po::value<unsigned>(&vfpga)->default_value(0), "vFPGA id (the CMS window is on vFPGA 0)");
    po::variables_map vm;
    po::store(po::parse_command_line(argc, argv, opts), vm);
    po::notify(vm);
    if (vm.count("help")) { std::cout << opts << std::endl; return 0; }
    std::signal(SIGINT, on_sigint);

    CtrlThread t(vfpga, getpid());
    Cms cms(t);

    const uint64_t id = t.getCSR(CSR_ID);
    if ((id >> 16) != (SHIM_ID >> 16)) {     // "CMSP", major 1; any minor (1.1 cms16w, 1.2 cms16w2)
        std::cerr << "ERROR: no CMS window on this bitstream (CSR " << CSR_ID << " = 0x" << std::hex << id
                  << ", expected 0x" << (SHIM_ID >> 16) << "xxxx" << std::dec << "). Is this an EN_CMS shell?" << std::endl;
        return 2;
    }
    std::cout << "cms_power_read v6. CMS shim 1." << (id & 0xFFFF)
              << " present (id 0x" << std::hex << id << std::dec << ")" << std::endl;
    if (run_diag) return diag(cms, fw);

    // 1. firmware + MicroBlaze out of reset (XRT: COPY_MGMT, WRITE_GPIO(GPIO_ENABLED, 0), read back 1)
    uint32_t gpio = cms.rd(CMS_RESET_GPIO);
    const bool running = gpio == 1 && cms.reg(R_MAGIC) == MAGIC;
    std::cout << "MB reset GPIO = " << gpio << (running ? " (firmware running)" : "") << std::endl;
    if (!no_init && (!running || reload_fw)) {
        if (cms.write_gpio(0) != 0) {                               // hold the MicroBlaze in reset
            std::cerr << "ERROR: reset GPIO does not read back 0 (last resp 0x" << std::hex << t.getCSR(CSR_LAST) << ")" << std::endl; return 3;
        }
        const auto tl = std::chrono::steady_clock::now();
        const long n = load_firmware(cms, fw, true);
        if (n < 0) return 5;
        std::cout << "loaded " << fw << ": " << n << " words, verified, "
                  << std::chrono::duration<double>(std::chrono::steady_clock::now() - tl).count() << " s" << std::endl;
        gpio = 0;
    }
    if (gpio != 1 && !no_init) {
        gpio = cms.write_gpio(1);
        std::cout << "released MicroBlaze reset, GPIO now " << gpio << std::endl;
        if (gpio != 1) { std::cerr << "ERROR: reset GPIO did not take (last resp 0x" << std::hex << t.getCSR(CSR_LAST) << ")" << std::endl; return 3; }
    }

    // 2. firmware alive and sensors ready (magic, versions, STATUS2 bit 0; legacy firmware: wait 5 s).
    // STATUS fields as XRT's struct xmc_status: bit 0 init_done, 1 mb_stopped, 3 watchdog_reset, [27:24] sc_comm_ver,
    // [30:28] sc_mode (0 unknown = no answer from the satellite controller, 1 normal, 2-4 bootloader, 5 normal and not
    // upgradable), 31 invalid_sc. XRT counts sc_mode 1 or 5 as "SC ready"; when STATUS2 bit 0 never sets, XRT warns and
    // carries on after 5 s, and so does this tool if the satellite controller is in normal mode.
    auto status_line = [&]() {
        const uint32_t st = cms.reg(R_STATUS);
        std::ostringstream o;
        o << "status 0x" << std::hex << st << std::dec << " (init_done " << (st & 1) << ", mb_stopped " << (st >> 1 & 1)
          << ", watchdog_reset " << (st >> 3 & 1) << ", sc_comm_ver " << (st >> 24 & 0xF) << ", sc_mode " << (st >> 28 & 7)
          << ", invalid_sc " << (st >> 31) << "), heartbeat " << cms.reg(R_HEARTBEAT) << ", heartbeat_err 0x" << std::hex
          << cms.reg(R_HEARTBEAT_ERR) << ", host_msg_err 0x" << cms.reg(R_HOST_MSG_ERR) << ", error 0x" << cms.reg(R_ERROR)
          << std::dec;
        return o.str();
    };
    auto dump_map = [&]() {
        for (uint32_t o = 0; o < 0x400; o += 16) {
            std::printf("0x%05x:", CMS_REGMAP + o);
            for (uint32_t k = 0; k < 16; k += 4) std::printf(" %08x", cms.reg(o + k));
            std::printf("\n");
        }
    };
    auto t0 = std::chrono::steady_clock::now();
    uint32_t magic = 0, ver = 0, core = 0, st2 = 0;
    while (true) {
        magic = cms.reg(R_MAGIC); ver = cms.reg(R_VERSION); core = cms.reg(R_CORE_VERSION); st2 = cms.reg(R_STATUS2);
        const bool ok = magic == MAGIC && (ver & 0xff000000u) == 0x0c000000u;
        const double el = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
        if (ok && (core < 0x0c010002u ? el > 5.0 : (st2 & 1u))) break;
        if (el > 20.0) {
            const uint32_t scm = cms.reg(R_STATUS) >> 28 & 7;
            if (ok && (scm == 1 || scm == 5)) {
                std::cerr << "WARNING: STATUS2 sensor-ready bit not set after 20 s, but the satellite controller is in "
                             "normal mode; sampling anyway (as XRT does). " << status_line() << std::endl;
                break;
            }
            std::cerr << "ERROR: CMS not ready after 20 s: magic 0x" << std::hex << magic << " version 0x" << ver
                      << " core 0x" << core << " status2 0x" << st2 << std::dec << "; " << status_line() << std::endl;
            if (scm == 0) std::cerr << "       sc_mode 0: the firmware has had no answer from the satellite controller (UART link)." << std::endl;
            if (dump) dump_map();
            return 4;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(100));
    }
    std::cout << std::hex << "CMS ready: magic 0x" << magic << " version 0x" << ver << " core 0x" << core
              << " status2 0x" << st2 << std::dec << "; " << status_line() << std::endl;

    if (dump) dump_map();

    // 3. sample
    std::ofstream out;
    if (!csv.empty()) {
        out.open(csv);
        out << "t_s,card_W,pex12_W,pex3v3_W,aux12_W,v12_pex_mV,i12_pex_mA,v3v3_pex_mV,i3v3_pex_mA,v12_aux_mV,i12_aux_mA,"
               "vccint_mV,vccint_mA,vccint_W,fpga_C,hbm_C,hbm2_C\n";   // v6: hbm2_C (stack 1, 0x2B4) appended; hbm_C is stack 0 (0x260)
    }
    std::vector<Sample> all;
    const auto start = std::chrono::steady_clock::now();
    std::cout << "    t(s)   card(W)  12Vpex(W)  3V3pex(W)  12Vaux(W)  VCCINT(W)  FPGA(C)  HBM(C) HBM2(C)" << std::endl;
    while (!stop_flag) {
        Sample s{};
        s.t_s = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
        if (seconds > 0 && s.t_s > seconds) break;
        s.v12p = cms.sensor(S_12V_PEX, INS);   s.i12p = cms.sensor(S_12V_PEX_I, INS);
        s.v3p  = cms.sensor(S_3V3_PEX, INS);   s.i3p  = cms.sensor(S_3V3_PEX_I, INS);
        s.v12a = cms.sensor(S_12V_AUX, INS);   s.i12a = cms.sensor(S_12V_AUX_I, INS);
        s.vint = cms.sensor(S_VCCINT_V, INS);  s.iint = cms.sensor(S_VCCINT_I, INS);
        s.t_fpga = cms.sensor(S_FPGA_TEMP, INS); s.t_hbm = cms.sensor(S_HBM_TEMP, INS); s.t_hbm2 = cms.sensor(S_HBM_TEMP2, INS);
        all.push_back(s);
        std::printf("%8.2f  %8.2f  %9.2f  %9.2f  %9.2f  %9.2f  %7.0f  %6.0f %7.0f\n", s.t_s, s.total(), s.p12p(), s.p3p(),
                    s.p12a(), s.pint(), s.t_fpga, s.t_hbm, s.t_hbm2);
        if (out) out << std::fixed << std::setprecision(3) << s.t_s << ',' << s.total() << ',' << s.p12p() << ','
                     << s.p3p() << ',' << s.p12a() << ',' << s.v12p << ',' << s.i12p << ',' << s.v3p << ',' << s.i3p
                     << ',' << s.v12a << ',' << s.i12a << ',' << s.vint << ',' << s.iint << ',' << s.pint() << ','
                     << s.t_fpga << ',' << s.t_hbm << ',' << s.t_hbm2 << '\n';
        std::this_thread::sleep_for(std::chrono::milliseconds(interval_ms));
    }
    if (!all.empty()) {
        double sum = 0, mn = 1e9, mx = 0;
        for (auto &s : all) { sum += s.total(); mn = std::min(mn, s.total()); mx = std::max(mx, s.total()); }
        std::printf("card power over %zu samples: mean %.2f W, min %.2f W, max %.2f W\n", all.size(), sum / all.size(), mn, mx);
        // v6: this run's means per rail (from the samples above)
        double p12 = 0, p3 = 0, pa = 0, pi = 0, v12 = 0, i12 = 0, tf = 0, th = 0, th2 = 0;
        for (auto &s : all) { p12 += s.p12p(); p3 += s.p3p(); pa += s.p12a(); pi += s.pint(); v12 += s.v12p; i12 += s.i12p;
                              tf += s.t_fpga; th += s.t_hbm; th2 += s.t_hbm2; }
        const double n = static_cast<double>(all.size());
        std::printf("this run's means: 12V_PEX %.2f W (%.0f mV x %.0f mA), 3V3_PEX %.2f W, 12V_AUX %.2f W, VCCINT %.2f W; "
                    "FPGA %.1f C, HBM %.1f / %.1f C\n", p12 / n, v12 / n, i12 / n, p3 / n, pa / n, pi / n, tf / n, th / n, th2 / n);
        // the firmware's own max / avg words run since the CMS firmware started, not since this run (S1, 11/26: an idle
        // run showed G7's 2,264 mA peak); kept for comparison with xbutil's numbers
        std::printf("CMS firmware since its start (not this run): 12V_PEX max %u mV avg %u mV, current max %u mA avg %u mA\n",
                    cms.sensor(S_12V_PEX, MAX), cms.sensor(S_12V_PEX, AVG), cms.sensor(S_12V_PEX_I, MAX), cms.sensor(S_12V_PEX_I, AVG));
    }
    return 0;
}
