"""Whether the PC's graphics driver has the Vulkan the game needs, said before the build: without it the game would only
say so once it is built and started.

The drivers are asked in a process of their own (this file, run as a program): their DLLs and those of overlays are
loaded there, and one that crashes or hangs does not take the setup with it."""
import ctypes
import json
import os
from pathlib import Path
import subprocess
import sys

from texts import tr

NEEDED = (1, 3)
NO_DRIVER = -9      # (VK_ERROR_INCOMPATIBLE_DRIVER: a loader left by an earlier card's driver, or by a game)


class InstanceInfo(ctypes.Structure):       # (VkInstanceCreateInfo)
    _fields_ = [('type', ctypes.c_int), ('next', ctypes.c_void_p), ('flags', ctypes.c_uint32),
                ('application', ctypes.c_void_p), ('layers', ctypes.c_uint32), ('layer_names', ctypes.c_void_p),
                ('extensions', ctypes.c_uint32), ('extension_names', ctypes.c_void_p)]


def ask(vulkan):
    """[[name, major, minor]] of the devices of `vulkan` (the PC's Vulkan loader, opened): what each one's driver has.
    None: the loader says that no driver on this PC has Vulkan. []: something else went wrong."""
    info, instance = InstanceInfo(type=1), ctypes.c_void_p()
    refused = vulkan.vkCreateInstance(ctypes.byref(info), None, ctypes.byref(instance))
    if refused: return None if refused == NO_DRIVER else []
    count, handles = ctypes.c_uint32(32), (ctypes.c_void_p * 32)()
    vulkan.vkEnumeratePhysicalDevices(instance, ctypes.byref(count), handles)
    found = []
    for handle in handles[:count.value]:
        # VkPhysicalDeviceProperties (824 bytes): the version first, the name 20 bytes in.
        data = ctypes.create_string_buffer(4096)
        vulkan.vkGetPhysicalDeviceProperties(ctypes.c_void_p(handle), data)
        version = int.from_bytes(data.raw[:4], 'little')
        name = data.raw[20:276].split(b'\0')[0].decode('utf-8', 'replace')
        found.append([name, version >> 22 & 0x7f, version >> 12 & 0x3ff])
    vulkan.vkDestroyInstance(instance, None)
    return found


def devices():
    """ask()'s answer from a process of its own; [] when it gives none."""
    try:
        said = subprocess.run([sys.executable, str(Path(__file__).resolve())], capture_output=True, timeout=60,
                              creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0))
        return json.loads(said.stdout)
    except (OSError, subprocess.TimeoutExpired, ValueError):
        return []


def check(folder=None):
    """ValueError, worded for the player, when the game could not start with this PC's Vulkan. Drivers that do not
    answer are no reason: the game looks again at its start. `folder`: Windows' System32."""
    folder = Path(folder or Path(os.environ.get('WINDIR', 'C:/Windows')) / 'System32')
    found = devices() if (folder / 'vulkan-1.dll').is_file() else None
    if found is None:
        raise ValueError(tr('setup.no_vulkan', "This PC has no Vulkan, which the game needs: its graphics driver is missing "
                                               "or too old. Install the newest driver for your graphics card from AMD's, "
                                               "Intel's or NVIDIA's website, then try again."))
    if found and all((major, minor) < NEEDED for _, major, minor in found):
        name, major, minor = max(found, key=lambda device: device[1:])
        raise ValueError(tr('setup.old_vulkan', "The graphics driver of {gpu} has Vulkan {version}, and the game needs "
                                                "Vulkan 1.3. Install the newest driver for it from AMD's, Intel's or "
                                                "NVIDIA's website, then try again. If that one has no Vulkan 1.3 either, "
                                                "the graphics card is too old for the game.",
                            gpu=name, version='%d.%d' % (major, minor)))


if __name__ == '__main__':
    print(json.dumps(ask(ctypes.WinDLL('vulkan-1.dll'))))
