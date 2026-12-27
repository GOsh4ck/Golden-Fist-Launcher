// What a swapchain is asked for where it is refused (gpu/vulkan/swapchain_asks.h), on phones made up here that refuse as
// Android's Vulkan loader does: a phone that takes the first ask is asked nothing else; one that takes no image a shader
// writes, or fewer images, or only FIFO gets a swapchain; the next one begins where the last was made; and a surface
// that is gone, a lost device or a window in use is not asked again.

#include "gpu/vulkan/swapchain_asks.h"

#include <cstdio>
#include <string>
#include <vector>

using namespace cafe::gpu::vk;

namespace {

int failures = 0;

void check(bool ok, const char* what) {
    if (ok) return;
    std::fprintf(stderr, "FAILED: %s\n", what);
    ++failures;
}

// A phone, its surface and the swapchain on it.
struct Phone {
    bool storage = true;    // its buffers may be written by a shader (gralloc 4.1 and later, or Android 16's loader)
    uint32_t most = 64;     // more images are refused
    bool mailbox = true;
    VkResult always = VK_SUCCESS; // refused with this whatever is asked
    int gone_at = -1;       // the ask at which the app goes to the background
    SwapchainAsk whole{true, 8, VK_PRESENT_MODE_MAILBOX_KHR};
    uint32_t fewest = 4;

    bool has_one = false;   // a swapchain is on the surface: a new one must name it as the one it replaces
    std::vector<uint32_t> steps;
    std::vector<SwapchainAsk> asked;

    SwapchainAnswer ask(uint32_t step, bool old_spent, bool holds_old) {
        SwapchainAnswer a;
        a.whole = whole;
        a.fewest = fewest;
        steps.push_back(step);
        if (gone_at == static_cast<int>(asked.size())) {
            a.result = VK_ERROR_SURFACE_LOST_KHR;
            a.gone = true;
            return a;
        }
        const SwapchainAsk of = plainer_ask(whole, step, fewest);
        asked.push_back(of);
        const bool names_old = holds_old && !old_spent;
        if (names_old != has_one) {
            a.result = VK_ERROR_NATIVE_WINDOW_IN_USE_KHR; // (Android's loader: the old one is not the surface's)
            return a;
        }
        has_one = false; // (let go of before anything can fail)
        a.old_spent = true;
        if (always != VK_SUCCESS) a.result = always;
        else if ((of.storage && !storage) || of.images > most || (of.mode == VK_PRESENT_MODE_MAILBOX_KHR && !mailbox))
            a.result = VK_ERROR_SURFACE_LOST_KHR;
        has_one = a.result == VK_SUCCESS;
        return a;
    }
};

// A swapchain asked for; `step` as the renderer keeps it.
VkResult make(Phone& phone, uint32_t& step, bool* gone = nullptr) {
    phone.steps.clear();
    phone.asked.clear();
    const bool holds_old = phone.has_one;
    const SwapchainAnswer a = ask_swapchain(step, [&](uint32_t at, bool old_spent) { return phone.ask(at, old_spent, holds_old); });
    if (gone != nullptr) *gone = a.gone;
    return a.result;
}

} // namespace

int main() {
    const SwapchainAsk whole{true, 8, VK_PRESENT_MODE_MAILBOX_KHR};
    { // a phone that takes it all: one ask, as it is, for each swapchain
        Phone phone;
        uint32_t step = 0;
        for (int i = 0; i < 3; ++i) {
            check(make(phone, step) == VK_SUCCESS && step == kAskWhole, "a phone that takes it all gets it");
            check(phone.asked == std::vector<SwapchainAsk>{whole}, "and is asked once");
        }
    }
    { // no image a shader writes (Android 15 with an allocator older than gralloc 4.1)
        Phone phone;
        phone.storage = false;
        uint32_t step = 0;
        check(make(phone, step) == VK_SUCCESS && step == kAskNoStorage, "without storage the second ask is taken");
        check(phone.asked == std::vector<SwapchainAsk>{whole, {false, 8, VK_PRESENT_MODE_MAILBOX_KHR}},
              "only storage was given up");
        check(make(phone, step) == VK_SUCCESS && phone.steps == std::vector<uint32_t>{kAskNoStorage},
              "the next swapchain begins there (and names the one it replaces)");
    }
    { // ... on a phone that has a swapchain when the first is refused (it was turned while playing)
        Phone phone;
        phone.whole.storage = false;
        uint32_t step = 0;
        check(make(phone, step) == VK_SUCCESS && step == kAskWhole, "nothing to turn: the first ask is taken");
        phone.whole.storage = true;
        phone.storage = false;
        check(make(phone, step) == VK_SUCCESS && phone.asked.size() == 2, "the refused one let go of the old: not named again");
    }
    { // few images, only FIFO
        Phone phone;
        phone.most = 5;
        phone.mailbox = false;
        uint32_t step = 0;
        check(make(phone, step) == VK_SUCCESS && step == kAskFifo, "few images and FIFO");
        check(phone.asked.back() == SwapchainAsk{false, 4, VK_PRESENT_MODE_FIFO_KHR}, "no fewer images than the surface needs");
    }
    { // steps that would ask for the same again are left out
        Phone phone;
        phone.whole = {false, 3, VK_PRESENT_MODE_FIFO_KHR};
        phone.always = VK_ERROR_SURFACE_LOST_KHR;
        uint32_t step = 0;
        check(make(phone, step) == VK_ERROR_SURFACE_LOST_KHR && phone.asked.size() == 1, "the plainest is asked for once");
        phone.whole = {true, 3, VK_PRESENT_MODE_MAILBOX_KHR};
        make(phone, step);
        check(phone.steps == std::vector<uint32_t>{kAskWhole, kAskNoStorage, kAskFifo}, "no step twice");
    }
    { // every way refused: each asked once, and the next surface is asked from the start again
        Phone phone;
        phone.always = VK_ERROR_OUT_OF_DEVICE_MEMORY;
        uint32_t step = 0;
        bool gone = true;
        check(make(phone, step, &gone) == VK_ERROR_OUT_OF_DEVICE_MEMORY && !gone, "none is made");
        check(phone.asked.size() == kSwapchainSteps && step == kAskWhole, "every step once, none kept");
    }
    { // the surface gone (the app in the background): not asked again, nothing given up for later
        Phone phone;
        phone.gone_at = 0;
        uint32_t step = 0;
        bool gone = false;
        check(make(phone, step, &gone) == VK_ERROR_SURFACE_LOST_KHR && gone && phone.steps.size() == 1 && step == kAskWhole,
              "a surface that is gone is asked nothing more");
        phone.storage = false;
        phone.gone_at = 1;
        check(make(phone, step, &gone) == VK_ERROR_SURFACE_LOST_KHR && gone && phone.steps.size() == 2 && step == kAskWhole,
              "nor when it goes between two asks");
    }
    for (const VkResult r : {VK_ERROR_DEVICE_LOST, VK_ERROR_NATIVE_WINDOW_IN_USE_KHR}) {
        Phone phone;
        phone.always = r;
        uint32_t step = 0;
        check(make(phone, step) == r && phone.asked.size() == 1, "nothing plainer helps a lost device or a window in use");
    }
    std::printf("swapchain_asks_test: %s\n", failures == 0 ? "ok" : "FAILED");
    return failures == 0 ? 0 : 1;
}
