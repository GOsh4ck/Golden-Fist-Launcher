#pragma once

// Guest memory in a memory type the processor caches and the GPU does not see through its caches, kept in step by hand.
//
// The kernel driver of some Adreno GPUs shares no caches with the processor (kgsl without ADRENO_IOCOHERENT: the 610, the
// 702, the 619 of the Snapdragon 480 and 695), and Turnip then has memory the processor caches and memory both sides see
// alike, but none that is both. The title needs the first (guest_memory_type.h). So it is there as on the console, whose
// GPU did not see the processor's caches either:
//   before the GPU reads    what a draw's shaders can read there is written back from the caches (clean())
//   before the GPU writes   (stream-out) the lines are written back and dropped, so that none is written over its
//                           output later (give())
//   before the title reads  what the GPU wrote, it says so itself, as it did on the console: DCInvalidateRange
//                           (gpu::cpu_reads(), take())
// Everything else the GPU takes from guest memory (textures, indices, small targets written back) goes through the
// processor and buffers of the renderer's own.
//
// What a draw reads was written before the title submitted it: a line is written back once a submission.
//
// TTT2_GPU_FORCE=noncoherent takes this way on a phone whose GPU does share the caches. On a computer, where nothing is
// lost without it, it is a test of what is written back and dropped: the GPU gets a memory of its own, which holds only
// what clean() brought it for this submission and what it wrote (all else a pattern that shows as broken vertices), and
// the title a pattern in place of what the GPU wrote until it asks for it. The same pictures as without: nothing missed.

#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace cafe::gpu::vk {

// The caches' lines over `size` bytes at `host` written back, or written back and dropped (nothing but on ARM64), and
// the wait for it.
void write_back(const void* host, uint64_t size);
void write_back_and_drop(const void* host, uint64_t size);
void caches_written();

class GuestCaches {
public:
    bool on() const { return on_; }
    bool simulated() const { return !sides_.empty(); }
    void start();
    // Guest memory [base, base + size) is at `gpu` for the GPU (all of it zero): the test on a computer.
    void simulate(uint32_t base, uint32_t size, uint8_t* gpu);

    // Before a draw, on the renderer's thread: the guest ranges (begin, end) its shaders can read, and those it writes.
    void before_draw(const uint32_t (*reads)[2], uint32_t read_count, const uint32_t (*writes)[2], uint32_t write_count);
    // Before the GPU gets commands: all of the above has reached memory.
    void written();
    // The title's next submission may read what it wrote since. (Simulated: the GPU must be idle.)
    void submitted();
    // The lines over [begin, end) as the GPU wrote them, for the title. Any thread.
    void take(uint32_t begin, uint64_t end);
    // For the log, once in a while: what `frames` frames cost.
    std::string statistics(uint64_t frames);

private:
    struct Side {
        uint32_t base, size;
        uint8_t* gpu;                    // the GPU's memory
        std::unique_ptr<uint8_t[]> last; // what both had when last in step
    };
    void clean(uint32_t begin, uint64_t end);
    void give(uint32_t begin, uint64_t end);
    Side* side(uint32_t address);
    void clean_line(uint32_t line);
    void give_line(uint32_t line, bool whole);

    bool on_ = false, waiting_ = false;
    std::vector<uint64_t> cleaned_; // a bit for each line written back for this submission, a word for each 4 KiB
    std::vector<uint32_t> touched_; // the words that are not 0
    uint64_t clean_bytes_ = 0, given_bytes_ = 0, submissions_ = 0;
    double seconds_ = 0;
    // (Simulated.)
    std::mutex mutex_;
    std::vector<Side> sides_;
    std::vector<uint64_t> gpu_wrote_; // as cleaned_: lines that hold the GPU's
    std::vector<bool> known_;         // 4 KiB pages ever written back
    uint64_t dirty_bytes_ = 0, shared_lines_ = 0, taken_bytes_ = 0, stray_lines_ = 0;
};

} // namespace cafe::gpu::vk
