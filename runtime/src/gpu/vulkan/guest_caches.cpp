#include "gpu/vulkan/guest_caches.h"

#include "gpu/gpu.h"
#include "gpu/vulkan/renderer.h"

#include "cafe/layout.h"
#include "cafe/runtime.h"

#include <algorithm>
#include <atomic>
#include <bit>
#include <chrono>
#include <cstdio>
#include <cstring>

namespace cafe::gpu::vk {

namespace {

constexpr uint32_t kLine = 64;
constexpr uint32_t kPage = 64 * kLine; // (one word of a line's bits)
constexpr uint8_t kNotForGpu = 0xFF;   // (numbers that are none: a vertex of them is nowhere)
constexpr uint8_t kNotForTitle = 0xF7; // (large negative numbers)

std::atomic<GuestCaches*> g_caches{nullptr};

#if defined(__aarch64__)
// The smallest line of any cache; user space may ask, and may write back and drop lines (Linux allows both).
uint64_t line_bytes() {
    static const uint64_t bytes = [] {
        uint64_t ctr;
        __asm__("mrs %0, ctr_el0" : "=r"(ctr));
        return uint64_t{4} << ((ctr >> 16) & 15);
    }();
    return bytes;
}
#endif

// The bits of the lines of page `page` that [begin, end) touches.
uint64_t lines_in(uint32_t page, uint64_t begin, uint64_t end) {
    const uint64_t base = uint64_t{page} * kPage;
    const uint32_t first = begin <= base ? 0 : static_cast<uint32_t>((begin - base) / kLine);
    const uint32_t last = end >= base + kPage ? 63 : static_cast<uint32_t>((end - 1 - base) / kLine);
    return (~uint64_t{0} << first) & (~uint64_t{0} >> (63 - last));
}

template <typename F>
void for_bits(uint64_t bits, F f) {
    for (; bits != 0; bits &= bits - 1) f(static_cast<uint32_t>(std::countr_zero(bits)));
}

double now_seconds() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

} // namespace

void write_back(const void* host, uint64_t size) {
#if defined(__aarch64__)
    const uint64_t step = line_bytes(), end = reinterpret_cast<uintptr_t>(host) + size;
    for (uint64_t at = reinterpret_cast<uintptr_t>(host) & ~(step - 1); at < end; at += step) {
        __asm__ volatile("dc cvac, %0" : : "r"(at) : "memory");
    }
#else
    (void)host, (void)size;
#endif
}

void write_back_and_drop(const void* host, uint64_t size) {
#if defined(__aarch64__)
    const uint64_t step = line_bytes(), end = reinterpret_cast<uintptr_t>(host) + size;
    for (uint64_t at = reinterpret_cast<uintptr_t>(host) & ~(step - 1); at < end; at += step) {
        __asm__ volatile("dc civac, %0" : : "r"(at) : "memory");
    }
#else
    (void)host, (void)size;
#endif
}

void caches_written() {
#if defined(__aarch64__)
    __asm__ volatile("dsb sy" : : : "memory");
#endif
}

void GuestCaches::start() {
    on_ = true;
    cleaned_.assign((uint64_t{1} << 32) / kPage, 0);
    g_caches.store(this);
}

void GuestCaches::simulate(uint32_t base, uint32_t size, uint8_t* gpu) {
    if (!on_) start();
    gpu_wrote_.resize(cleaned_.size());
    known_.resize(cleaned_.size());
    sides_.push_back({base, size, gpu, std::make_unique<uint8_t[]>(size)});
}

GuestCaches::Side* GuestCaches::side(uint32_t address) {
    for (Side& s : sides_) {
        if (address >= s.base && address - s.base < s.size) return &s;
    }
    return nullptr;
}

// As the processor's cache would: a line it wrote in goes to memory whole, over what the GPU wrote beside it. (In a
// line it did not write in, nothing: what the GPU has there stays. What the test took from the GPU comes back.)
void GuestCaches::clean_line(uint32_t line) {
    Side* s = side(line);
    if (s == nullptr) return;
    uint8_t* const cpu = guest_pointer(line);
    uint8_t* const gpu = s->gpu + (line - s->base);
    uint8_t* const last = s->last.get() + (line - s->base);
    uint64_t& wrote = gpu_wrote_[line / kPage];
    const uint64_t bit = uint64_t{1} << (line % kPage / kLine);
    const bool dirty = std::memcmp(cpu, last, kLine) != 0;
    known_[line / kPage] = true;
    if (dirty) {
        dirty_bytes_ += kLine;
        // (What the GPU wrote beside the title's bytes is lost.)
        bool shared = false;
        for (uint32_t i = 0; i < kLine && (wrote & bit); ++i) shared = shared || (cpu[i] == last[i] && gpu[i] != last[i]);
        shared_lines_ += shared;
        wrote &= ~bit;
    }
    if (!(wrote & bit)) std::memcpy(gpu, cpu, kLine);
    std::memcpy(last, cpu, kLine);
}

void GuestCaches::give_line(uint32_t line, bool whole) {
    clean_line(line);
    Side* s = side(line);
    if (s == nullptr) return;
    gpu_wrote_[line / kPage] |= uint64_t{1} << (line % kPage / kLine);
    if (!whole) return;
    std::memset(guest_pointer(line), kNotForTitle, kLine);
    std::memset(s->last.get() + (line - s->base), kNotForTitle, kLine);
}

void GuestCaches::before_draw(const uint32_t (*reads)[2], uint32_t read_count, const uint32_t (*writes)[2],
                              uint32_t write_count) {
    if (read_count == 0 && write_count == 0) return;
    const double start = now_seconds();
    std::unique_lock lock(mutex_, std::defer_lock);
    if (simulated()) lock.lock();
    for (uint32_t i = 0; i < read_count; ++i) clean(reads[i][0], reads[i][1]);
    for (uint32_t i = 0; i < write_count; ++i) give(writes[i][0], writes[i][1]);
    waiting_ = true;
    seconds_ += now_seconds() - start;
}

void GuestCaches::clean(uint32_t begin, uint64_t end) {
    for (uint64_t at = begin; at < end;) {
        const auto page = static_cast<uint32_t>(at / kPage);
        uint64_t& word = cleaned_[page];
        uint64_t lines = lines_in(page, at, end) & ~word;
        at = (uint64_t{page} + 1) * kPage;
        if (lines == 0) continue;
        if (word == 0) touched_.push_back(page);
        word |= lines;
        clean_bytes_ += static_cast<uint64_t>(std::popcount(lines)) * kLine;
        if (simulated()) {
            for_bits(lines, [&](uint32_t i) { clean_line(page * kPage + i * kLine); });
            continue;
        }
        while (lines != 0) { // (by runs of lines)
            const int first = std::countr_zero(lines), count = std::countr_one(lines >> first);
            write_back(guest_pointer(page * kPage + static_cast<uint32_t>(first) * kLine), static_cast<uint64_t>(count) * kLine);
            lines = first + count == 64 ? 0 : lines & (~uint64_t{0} << (first + count));
        }
    }
}

void GuestCaches::give(uint32_t begin, uint64_t end) {
    if (begin >= end) return;
    given_bytes_ += end - begin;
    if (!simulated()) write_back_and_drop(guest_pointer(begin), end - begin);
    for (uint64_t at = begin; at < end;) {
        const auto page = static_cast<uint32_t>(at / kPage);
        const uint64_t lines = lines_in(page, at, end);
        // (The draws that read the GPU's output have nothing to write back.)
        if (cleaned_[page] == 0) touched_.push_back(page);
        cleaned_[page] |= lines;
        if (simulated()) {
            for_bits(lines, [&](uint32_t i) {
                const uint32_t line = page * kPage + i * kLine;
                give_line(line, line >= begin && uint64_t{line} + kLine <= end);
            });
        }
        at = (uint64_t{page} + 1) * kPage;
    }
}

void GuestCaches::written() {
    if (waiting_) caches_written();
    waiting_ = false;
}

void GuestCaches::submitted() {
    ++submissions_;
    for (const uint32_t page : touched_) {
        if (simulated()) {
            std::lock_guard lock(mutex_);
            // (Nothing of it for the next submission, unless it is written back again.)
            for_bits(cleaned_[page] & ~gpu_wrote_[page], [&](uint32_t i) {
                const uint32_t line = page * kPage + i * kLine;
                if (const Side* s = side(line)) std::memset(s->gpu + (line - s->base), kNotForGpu, kLine);
            });
        }
        cleaned_[page] = 0;
    }
    touched_.clear();
}

void GuestCaches::take(uint32_t begin, uint64_t end) {
    if (begin >= end) return;
    if (!simulated()) {
        write_back_and_drop(guest_pointer(begin), end - begin);
        caches_written();
        return;
    }
    std::lock_guard lock(mutex_);
    for (uint64_t line = begin & ~(kLine - 1); line < end; line += kLine) {
        const auto at = static_cast<uint32_t>(line);
        Side* s = side(at);
        if (s == nullptr || !(gpu_wrote_[at / kPage] >> (at % kPage / kLine) & 1)) continue;
        uint8_t* const cpu = guest_pointer(at);
        uint8_t* const last = s->last.get() + (at - s->base);
        if (std::memcmp(cpu, last, kLine) != 0) continue; // (the title's own, newer)
        std::memcpy(cpu, s->gpu + (at - s->base), kLine);
        std::memcpy(last, cpu, kLine);
        taken_bytes_ += kLine;
    }
}

std::string GuestCaches::statistics(uint64_t frames) {
    const double n = static_cast<double>(std::max<uint64_t>(frames, 1));
    char text[400];
    std::snprintf(text, sizeof text,
                  "%.2f MB of guest memory written back for the GPU, %.2f MB given to it to write, per frame in %.1f "
                  "submissions: %.2f ms", static_cast<double>(clean_bytes_) / 1e6 / n, static_cast<double>(given_bytes_) / 1e6 / n,
                  static_cast<double>(submissions_) / n, seconds_ * 1000 / n);
    std::string out = text;
    if (simulated()) {
        // Lines the GPU wrote though it was not given them.
        std::lock_guard lock(mutex_);
        for (uint32_t page = 0; page < known_.size(); ++page) {
            if (!known_[page]) continue;
            for_bits(~(cleaned_[page] | gpu_wrote_[page]), [&](uint32_t i) {
                const uint32_t line = page * kPage + i * kLine;
                const Side* s = side(line);
                if (s == nullptr) return;
                const uint8_t* const gpu = s->gpu + (line - s->base);
                const bool blank = std::all_of(gpu, gpu + kLine, [](uint8_t b) { return b == 0; });
                const bool pattern = std::all_of(gpu, gpu + kLine, [](uint8_t b) { return b == kNotForGpu; });
                if (!blank && !pattern) ++stray_lines_;
            });
        }
        std::snprintf(text, sizeof text,
                      "; TEST: %.2f MB of it changed since, %.3f MB taken back by the title per frame; %llu lines written by "
                      "both sides, %llu by the GPU unasked",
                      static_cast<double>(dirty_bytes_) / 1e6 / n, static_cast<double>(taken_bytes_) / 1e6 / n,
                      static_cast<unsigned long long>(shared_lines_), static_cast<unsigned long long>(stray_lines_));
        out += text;
        dirty_bytes_ = taken_bytes_ = 0;
    }
    clean_bytes_ = given_bytes_ = submissions_ = 0;
    seconds_ = 0;
    return out;
}

// Everything the draw's shaders can read of guest memory, as latte/translate.cpp knows it: the uniform blocks up to the
// last byte read, the buffer resources whole, the vertex buffers by the draw's vertex indices. (Where the constants
// name a copy of the renderer's, there is nothing to do.)
void Renderer::keep_in_step(const ShaderModule* vs, const ShaderModule* ps, const latte::abi::DrawConstants& dc,
                            const uint32_t* vb_address, uint32_t first, uint32_t last, uint32_t written_buffers,
                            const uint16_t* written_strides) {
    GuestRanges reads, writes;
    const auto add = [&](GuestRanges& ranges, const latte::abi::Buffer& b, uint32_t bytes) {
        uint32_t address = 0;
        if (bytes != 0 && guest_.guest_address(b.address_lo | uint64_t{b.address_hi} << 32, bytes, address)) {
            ranges.add(address, uint64_t{address} + bytes);
        }
    };
    const auto blocks = [&](const ShaderModule* s, const latte::abi::Buffer* table, uint32_t i) {
        if ((s->info.constant_bank_mask >> i) & 1) {
            add(reads, table[i], std::min(table[i].size, std::max(s->info.constant_bank_extent[i], s->info.block_extent[i])));
        }
    };
    for (uint32_t i = 0; i < 16; ++i) {
        blocks(vs, dc.vs_cb, i);
        blocks(ps, dc.ps_cb, i);
        if ((vs->info.buffer_mask >> i) & 1) add(reads, dc.vs_buf[i], dc.vs_buf[i].size);
        if ((ps->info.buffer_mask >> i) & 1) add(reads, dc.ps_buf[i], dc.ps_buf[i].size);
        const latte::abi::Buffer& b = dc.vb[i];
        if (vs->info.vb_extent[i] == 0 || b.size == 0 || first > last) continue;
        uint64_t lo, hi;
        vertex_bytes(b, vb_address[i], vs->info.vb_extent[i], dc.base_vertex, first, last, lo, hi);
        uint32_t left = 0;
        if (guest_.device_address(vb_address[i], left) != 0) {
            reads.add(static_cast<uint32_t>(lo), std::min(hi, uint64_t{vb_address[i]} + left));
        }
    }
    for (uint32_t i = 0; i < 4; ++i) {
        if (!((written_buffers >> i) & 1) || dc.so[i].size == 0 || first > last) continue;
        // (Each vertex at its index times the stride.)
        const uint64_t bytes = written_strides[i] == 0 ? dc.so[i].size : (uint64_t{last} + 1) * written_strides[i];
        add(writes, dc.so[i], static_cast<uint32_t>(std::min<uint64_t>(bytes, dc.so[i].size)));
    }
    caches_.before_draw(reads.range, reads.count, writes.range, writes.count);
}

} // namespace cafe::gpu::vk

void cafe::gpu::cpu_reads(uint32_t address, uint32_t size) {
    vk::GuestCaches* const caches = vk::g_caches.load(std::memory_order_relaxed);
    if (caches == nullptr || size == 0) return;
    // (Only guest memory the GPU has: nothing else may be mapped.)
    const uint64_t end = uint64_t{address} + size;
    const auto within = [&](uint64_t from, uint64_t to) {
        const uint64_t a = std::max<uint64_t>(address, from), b = std::min(end, to);
        if (a < b) caches->take(static_cast<uint32_t>(a), b);
    };
    within(layout::kMem2Base, layout::kMem2End);
    within(layout::kMem1Base, uint64_t{layout::kMem1Base} + layout::kMem1Size);
}
