#pragma once

// Before an install (Linux): the game file, the processor, a C++ compiler and
// the free space, each a Check with what to do (game.cpp's run_checks), and
// the game's end when it stopped with an error (stopped_text). What is
// looked at comes through a Probe: the PC's (SystemProbe), or a test's.

#include "facts.h"

#include <optional>
#include <string>
#include <vector>

namespace launcher::model {

inline constexpr uint64_t kGameBytes = 16'200'000'000;
inline constexpr uint64_t kBuildBytes = 3'000'000'000;

struct Probe {
    virtual ~Probe() = default;
    virtual bool exists(const fs::path& path) = 0; // a file or a folder
    virtual std::vector<std::string> missing_cpu_features() = 0;
    virtual std::optional<Compiler> find_compiler(std::string* why) = 0;
    virtual Distro distro() = 0;
    virtual std::optional<uint64_t> free_space(const fs::path& folder) = 0;
    virtual uint64_t file_system(const fs::path& folder) = 0;
    virtual uint64_t size_of(const fs::path& folder) = 0;
};

struct SystemProbe final : Probe {
    bool exists(const fs::path& path) override;
    std::vector<std::string> missing_cpu_features() override { return launcher::missing_cpu_features(); }
    std::optional<Compiler> find_compiler(std::string* why) override {
        if (auto own = kit_compiler(kit)) return own;
        return launcher::find_compiler(why);
    }
    Distro distro() override { return this_distro(); }
    std::optional<uint64_t> free_space(const fs::path& folder) override { return launcher::free_space(folder); }
    uint64_t file_system(const fs::path& folder) override { return launcher::file_system(folder); }
    uint64_t size_of(const fs::path& folder) override { return launcher::size_of(folder); }
    fs::path kit; // the launcher's, which may have a compiler of its own
};

// The checks for installing `game` into `folder`, building in `work` (run off the UI thread: it may read disks), on
// a PC with `processor`.
std::vector<Check> run_checks(const fs::path& game, const fs::path& folder, const fs::path& work, Probe& probe,
                              Processor processor = kProcessor);
// The first check that fails, as "<title>: <detail>" (the install test action's answer); empty when none.
std::string failed_check(const std::vector<Check>& checks);
// The processor's check alone: `missing` is what it lacks (missing_cpu_features).
Check processor_check(const std::vector<std::string>& missing, Processor processor = kProcessor);
// Windows, which has no list of checks: why the game cannot be built or run on this PC, as failed_check words it, and
// what else hides a feature from Windows; empty when the processor has all of them.
std::string processor_refusal(const std::vector<std::string>& missing);

// The game stopped with an error: the code, its last lines (from the end of its log) and where all it wrote is; on a
// phone that made it no picture, that and what to try.
std::string stopped_text(int code, const std::string& log_end, const fs::path& log, bool log_there);

} // namespace launcher::model
