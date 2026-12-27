// Which memory guest memory becomes, asked of made-up devices (gpu/vulkan/guest_memory_type.h; no driver is loaded).

#include "gpu/vulkan/guest_memory_type.h"

#include <cstdio>
#include <initializer_list>

using namespace cafe::gpu::vk;

namespace {

int failures = 0;

VkPhysicalDeviceMemoryProperties device(std::initializer_list<VkMemoryPropertyFlags> types) {
    VkPhysicalDeviceMemoryProperties p{};
    for (const VkMemoryPropertyFlags f : types) p.memoryTypes[p.memoryTypeCount++].propertyFlags = f;
    return p;
}

void expect(int got, int wanted, const char* what) {
    if (got == wanted) return;
    std::fprintf(stderr, "FAILED: %s: type %d, not %d\n", what, got, wanted);
    ++failures;
}

} // namespace

int main() {
    // As Turnip gives them: 0x7 not cached, 0xF cached and coherent, 0xB cached and not coherent.
    const auto shares = device({0x7, 0xF, 0xB}), shares_none = device({0x7, 0xB}), uncached = device({0x1, 0x7});
    const auto kNever = ByHand::kNever, kIfNeeded = ByHand::kIfNeeded, kFirst = ByHand::kFirst;
    for (const bool any : {false, true}) {
        expect(guest_memory_type(shares, ~0u, any, kIfNeeded), 1, "a GPU that shares the caches");
        expect(guest_memory_type(shares, ~0u, any, kNever), 1, "the same, nothing by hand");
        expect(guest_memory_type(shares, ~0u, any, kFirst), 2, "the same, by hand asked for");
        expect(guest_memory_type(shares_none, ~0u, any, kIfNeeded), 1, "a GPU that shares none");
        expect(guest_memory_type(shares_none, ~0u, any, kNever), any ? 0 : -1, "the same, nothing by hand");
        expect(guest_memory_type(uncached, ~0u, any, kIfNeeded), any ? 1 : -1, "nothing the processor caches");
    }
    expect(guest_memory_type(shares, 0b101, false, kIfNeeded), 2, "a buffer that takes no coherent cached type");
    expect(guest_memory_type(shares, 0, true, kIfNeeded), -1, "a buffer that takes none");
    if (!kept_by_hand(0xB) || !kept_by_hand(0xA) || kept_by_hand(0xF) || kept_by_hand(0x7)) {
        std::fprintf(stderr, "FAILED: which kinds are kept in step by hand\n");
        ++failures;
    }
    if (failures == 0) std::puts("guest memory type: all passed");
    return failures == 0 ? 0 : 1;
}
