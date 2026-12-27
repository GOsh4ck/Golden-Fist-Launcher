#pragma once

// Which memory of a Vulkan device guest memory becomes where the device maps it (placed or moved into place: ARM64),
// for the two that ask: the game (context.cpp) and the Android app's GPU check (android/gpu_check.cpp), which is no
// part of the game program.

#include <vulkan/vulkan.h>

#include <cstdint>

namespace cafe::gpu::vk {

inline constexpr VkMemoryPropertyFlags kSeenByBoth = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
inline constexpr VkMemoryPropertyFlags kCachedOnly = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_CACHED_BIT;

// Cached by the processor and not seen by the GPU through its caches: kept in step by hand (guest_caches.h).
inline bool kept_by_hand(VkMemoryPropertyFlags flags) {
    return (flags & kCachedOnly) == kCachedOnly && !(flags & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
}

// Whether that kind may be taken: never (x86-64, where no driver needs it and nothing writes caches back), where there is
// no other (ARM64), or first (TTT2_GPU_FORCE=noncoherent there).
enum class ByHand { kNever, kIfNeeded, kFirst };
#if defined(__aarch64__)
inline constexpr ByHand kByHandHere = ByHand::kIfNeeded;
#else
inline constexpr ByHand kByHandHere = ByHand::kNever;
#endif

// The type among `bits`, or -1. Cached by the processor: the title runs in it, and uncached its atomic accesses are not
// sure to work and all else is many times slower. Seen by both sides alike where the device has that; else kept in step
// by hand (some Adreno GPUs, whose kernel driver shares no caches with the processor). `uncached`: rather than none, one
// the processor does not cache.
inline int guest_memory_type(const VkPhysicalDeviceMemoryProperties& memory, uint32_t bits, bool uncached,
                             ByHand by_hand = kByHandHere) {
    const auto find = [&](auto fits) {
        for (uint32_t i = 0; i < memory.memoryTypeCount; ++i) {
            if ((bits & (1u << i)) && fits(memory.memoryTypes[i].propertyFlags)) return static_cast<int>(i);
        }
        return -1;
    };
    constexpr VkMemoryPropertyFlags kBoth = kSeenByBoth | kCachedOnly;
    int type = by_hand == ByHand::kFirst ? find(kept_by_hand) : -1;
    if (type < 0) type = find([](VkMemoryPropertyFlags f) { return (f & kBoth) == kBoth; });
    if (type < 0 && by_hand == ByHand::kIfNeeded) type = find(kept_by_hand);
    if (type < 0 && uncached) type = find([](VkMemoryPropertyFlags f) { return (f & kSeenByBoth) == kSeenByBoth; });
    return type;
}

} // namespace cafe::gpu::vk
