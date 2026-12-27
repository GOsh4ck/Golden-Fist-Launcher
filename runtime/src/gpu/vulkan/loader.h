#pragma once

// Where Vulkan comes from on Android and Windows (loader.cpp; built there
// only). Linux links its system's Vulkan loader and has none of this.
//
// Every vk* the renderer calls by name is a function pointer there (volk's,
// force-included before vulkan.h), filled from one vkGetInstanceProcAddr.
//
// Windows: that of the PC's vulkan-1.dll. The graphics drivers bring that
// loader, and it can be older than the driver: one from before Vulkan 1.3
// has none of 1.3's functions among its exports (a program linked with them
// does not start there), but hands out the driver's by name all the same. A
// PC without vulkan-1.dll is told so (kNoVulkan).
//
// Android: its own loader (libvulkan.so) runs only the phone's own driver,
// and a phone's driver may lack what the renderer needs (Qualcomm's older
// ones have Vulkan 1.1) where another driver would have it (Mesa's Turnip
// for Adreno GPUs). So it is the vkGetInstanceProcAddr given here, else that
// of the library TTT2_VULKAN_DRIVER names, else the system's libvulkan.so. A
// library may be a Vulkan loader (it exports vkGetInstanceProcAddr: the
// system's, or the one libadrenotools opens with another driver in it), a
// driver with the desktop interface (vk_icdGetInstanceProcAddr), or a driver
// made for Android (it exports HMI, Android's driver interface, as Mesa's
// do). A driver used without a loader has no window surfaces (offscreen
// only); with a window the surface is made by the same Vulkan
// (vkCreateAndroidSurfaceKHR, host/window.cpp), never SDL's own.
//
// The pointers are filled at the first Vulkan call; instance functions after
// vkCreateInstance, device functions straight from the driver after
// vkCreateDevice (one device at a time).

#include <vulkan/vulkan.h>

namespace cafe::gpu::vk {

#if defined(__ANDROID__)
// Before the first Vulkan call (the GPU's start): Vulkan from a library
// already opened (a dlopen handle, e.g. libadrenotools'), or from its
// vkGetInstanceProcAddr. `name` is for the log.
void use_vulkan_driver(void* library, const char* name);
void use_vulkan_driver(PFN_vkGetInstanceProcAddr get_instance_proc_addr, const char* name);
// The driver given (its name or TTT2_VULKAN_DRIVER's path), null for the system's.
const char* vulkan_driver_name();
#else
// What a Windows PC without a Vulkan the game can start with is told, in a
// line (the launcher shows the game's last ones).
inline constexpr char kNoVulkan[] =
    "Vulkan does not work on this PC: its graphics driver is missing or too old. Install the newest driver for its "
    "graphics card from AMD's, Intel's or NVIDIA's website, then start the game again.";
#endif

} // namespace cafe::gpu::vk
