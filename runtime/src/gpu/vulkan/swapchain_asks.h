#pragma once

// What a swapchain is asked for, made plainer step by step where it is
// refused (present.cpp, create_swapchain; tests/swapchain_asks_test.cpp).
//
// Android's Vulkan loader makes a swapchain of the phone's own graphics
// buffers. Android 15's asks the driver first whether such a buffer takes
// what the images are used for, and Mesa's asks the phone's buffer
// allocator: one older than gralloc 4.1 (Snapdragons before the 8 Gen 3
// seem to have such, by their published vendor files) takes no colour image a shader writes (storage), and the
// loader then calls the surface lost, though nothing is wrong with it
// (Android 16's goes on by an older question). The images the turning
// shader writes (pre-rotation) are such. A swapchain that is refused is
// asked for again without them, then with fewer images, then in the mode
// every driver has.

#include <vulkan/vulkan_core.h>

#include <algorithm>
#include <cstdint>

namespace cafe::gpu::vk {

struct SwapchainAsk {
    bool storage = false; // its images written by a shader (the turning, the compute queue's copy)
    uint32_t images = 0;  // at least
    VkPresentModeKHR mode = VK_PRESENT_MODE_FIFO_KHR;
    bool operator==(const SwapchainAsk&) const = default;
};

// The steps, each with the ones before it.
enum SwapchainStep : uint32_t {
    kAskWhole = 0,  // all the renderer would have
    kAskNoStorage,  // no image a shader writes: the system turns the picture, the rendering queue copies it
    kAskFewImages,  // no more images than showing one after another needs
    kAskFifo,       // FIFO, the mode every driver has
    kSwapchainSteps // (none left)
};

// `ask` at `step`; `fewest`: the images the surface asks for at least.
inline SwapchainAsk plainer_ask(SwapchainAsk ask, uint32_t step, uint32_t fewest) {
    if (step >= kAskNoStorage) ask.storage = false;
    if (step >= kAskFewImages) ask.images = std::min(ask.images, std::max(fewest, 3u));
    if (step >= kAskFifo) ask.mode = VK_PRESENT_MODE_FIFO_KHR;
    return ask;
}

// The first step after `step` that asks for something else; kSwapchainSteps
// when none does.
inline uint32_t next_ask(const SwapchainAsk& whole, uint32_t step, uint32_t fewest) {
    const SwapchainAsk refused = plainer_ask(whole, step, fewest);
    do {
        ++step;
    } while (step < kSwapchainSteps && plainer_ask(whole, step, fewest) == refused);
    return step;
}

// Whether a plainer swapchain may be made where one was refused with `r`.
// Not on a lost device, nor on a window something else presents to. A lost
// surface may be a refusal (above).
inline bool plainer_may_do(VkResult r) {
    return r != VK_ERROR_DEVICE_LOST && r != VK_ERROR_NATIVE_WINDOW_IN_USE_KHR;
}

// What came of asking once.
struct SwapchainAnswer {
    VkResult result = VK_SUCCESS;
    bool gone = false;       // the surface is really gone (the app in the background): nothing plainer would do
    bool old_spent = false;  // the swapchain it was to replace counts for nothing now, made or not (Vulkan's rule)
    SwapchainAsk whole;      // what step kAskWhole asks for on this surface
    uint32_t fewest = 0;     // the images it asks for at least
};

// Asks step by step, from `step` on, until a swapchain is made; `step` is
// then the one it was made at, for the next swapchain to begin with, and as
// it was when none is made. `ask(step, old_spent)` asks once. The last answer.
template <class Ask>
SwapchainAnswer ask_swapchain(uint32_t& step, Ask&& ask) {
    bool old_spent = false;
    for (uint32_t at = step;;) {
        const SwapchainAnswer answer = ask(at, old_spent);
        if (answer.result == VK_SUCCESS) step = at;
        if (answer.result == VK_SUCCESS || answer.gone || !plainer_may_do(answer.result)) return answer;
        old_spent |= answer.old_spent;
        at = next_ask(answer.whole, at, answer.fewest);
        if (at == kSwapchainSteps) return answer;
    }
}

} // namespace cafe::gpu::vk
