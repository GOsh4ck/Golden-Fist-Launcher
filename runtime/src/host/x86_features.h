#pragma once

// What the game program needs of an x86-64 processor (x86-64-v3: CMakeLists.txt, cmake/WindowsRuntime.cmake), and
// which of it this one lacks. The game program looks as it starts (main.cpp), the launcher before it sets up, builds or
// updates the game: on Windows as the processor answers, on Linux by the kernel's names for the same features
// (/proc/cpuinfo). Header only, compiled for any x86-64.

#include <cstdint>
#include <string>
#include <vector>
#if defined(__x86_64__)
#include <cpuid.h>
#endif

namespace cafe::host::x86 {

// The processor's answers that name the features (cpuid), and the registers the OS keeps for each program (xgetbv).
struct Answers {
    uint32_t leaf1_ecx = 0;
    uint32_t leaf7_ebx = 0;
    uint32_t extended_ecx = 0; // (leaf 0x80000001)
    uint64_t kept = 0;         // (XCR0; 0 where the OS has no XSAVE on)
};

struct Feature {
    const char* flag; // as Linux names it (/proc/cpuinfo)
    const char* name; // as people know it
    uint32_t Answers::*word;
    int bit;
    bool avx = false; // its instructions need the OS to keep AVX's registers
};

// x86-64-v2 and v3 (v1 is any x86-64).
inline constexpr Feature kV3[] = {
    {"cx16", "CMPXCHG16B", &Answers::leaf1_ecx, 13},
    {"lahf_lm", "LAHF", &Answers::extended_ecx, 0},
    {"popcnt", "POPCNT", &Answers::leaf1_ecx, 23},
    {"pni", "SSE3", &Answers::leaf1_ecx, 0},
    {"ssse3", "SSSE3", &Answers::leaf1_ecx, 9},
    {"sse4_1", "SSE4.1", &Answers::leaf1_ecx, 19},
    {"sse4_2", "SSE4.2", &Answers::leaf1_ecx, 20},
    {"avx", "AVX", &Answers::leaf1_ecx, 28, true},
    {"avx2", "AVX2", &Answers::leaf7_ebx, 5, true},
    {"bmi1", "BMI1", &Answers::leaf7_ebx, 3},
    {"bmi2", "BMI2", &Answers::leaf7_ebx, 8},
    {"f16c", "F16C", &Answers::leaf1_ecx, 29, true},
    {"fma", "FMA", &Answers::leaf1_ecx, 12, true},
    {"abm", "LZCNT", &Answers::extended_ecx, 5},
    {"movbe", "MOVBE", &Answers::leaf1_ecx, 22},
    {"xsave", "XSAVE", &Answers::leaf1_ecx, 26},
};

// The names of what a processor with these answers lacks. What needs AVX's registers counts as lacking where the OS
// does not keep them, as its instructions are illegal then too.
inline std::vector<std::string> missing_v3(const Answers& answers) {
    constexpr uint64_t kAvxRegisters = 0b110; // (XMM and the upper halves of YMM)
    const bool avx_kept = (answers.kept & kAvxRegisters) == kAvxRegisters;
    std::vector<std::string> missing;
    for (const Feature& f : kV3) {
        if (!(answers.*f.word >> f.bit & 1) || (f.avx && !avx_kept)) missing.emplace_back(f.name);
    }
    return missing;
}

#if defined(__x86_64__)
// This processor's.
inline Answers ask() {
    Answers answers;
    unsigned eax = 0, ebx = 0, ecx = 0, edx = 0;
    if (__get_cpuid(1, &eax, &ebx, &ecx, &edx)) answers.leaf1_ecx = ecx;
    if (__get_cpuid_count(7, 0, &eax, &ebx, &ecx, &edx)) answers.leaf7_ebx = ebx;
    if (__get_cpuid(0x80000001, &eax, &ebx, &ecx, &edx)) answers.extended_ecx = ecx;
    if (answers.leaf1_ecx >> 27 & 1) { // (OSXSAVE: the OS uses XSAVE, so xgetbv works)
        uint32_t low = 0, high = 0;
        __asm__ volatile("xgetbv" : "=a"(low), "=d"(high) : "c"(0));
        answers.kept = uint64_t{high} << 32 | low;
    }
    return answers;
}
#endif

} // namespace cafe::host::x86
