# TCSSNative

Lets the Type-C subsystem of an Intel N150 go idle under macOS, using **Apple's own USB driver** and two small ACPI patches. On the one machine it was made for, it saves about **0.5 W** of CPU package power, with the display on or off.

There is no program code to trust: the kext only contains a matching entry, and the patches are short text files with comments ([ACPI/](ACPI)).

> [!WARNING]
> **Experimental, and tested on one mini PC only: a CWWK P6 with an Intel N150 and no USB-C ports.**
> It switches part of the processor off and on again while macOS is running. Don't use it with a USB-C monitor or Thunderbolt: the patch only checks for USB devices. Read [Will it work on my machine?](#will-it-work-on-my-machine) first.

Written with the help of AI (Claude) and tested by a hobbyist, not a kernel developer. Corrections are welcome.

## The problem
The processor has a block for USB-C ports, the **Type-C subsystem (TCSS)**, with its own USB controller (**TXHC**). On this machine it never goes idle under macOS, even with nothing plugged in. Linux powers it down by itself.

Two things are missing on macOS:
1. **The driver.** Apple has a driver for a similar block, `AppleIntelICLUSBXHCI`, made for the Ice Lake MacBooks of 2020. It doesn't recognise the N-series controller, so macOS uses its general USB driver.
2. **The switch.** The BIOS describes the block's power switch as an ACPI "power resource" (`D3C`). macOS doesn't use it here.

## How it works
| Part | What it does |
|---|---|
| `TCSSNative.kext` | gives the controller (`8086:464E`) to Apple's Ice Lake driver |
| `SSDT-TXHC-GPE` | adds the wake signal number that driver looks for. Without it, the driver skips its low-power mode |
| `SSDT-TXHC-REARM2` | when the controller goes to sleep with all ports empty: switches the block off and on once, then switches plug-in detection back on |
| two renames | keep the BIOS's own sleep and wake methods (`_PS0`, `_PS3`), so the patch can call them |

The off/on takes less than 0.1 s. It happens once after startup and once after each computer sleep. If a USB device is plugged in, it waits until the device is unplugged. Why one off/on is enough isn't known.

## Results
CWWK P6, N150, macOS Tahoe 26.7.2, 60 Hz HDMI monitor. Average CPU package power over 3 minutes:

| | Without | With |
|---|---|---|
| Display on | ~0.83 W | **0.35 W** |
| Display off | ~0.80 W | **0.29 W** |

| Check | Result |
|---|---|
| Computer sleep and wake | 8 sleeps without errors |
| USB 3 after a computer sleep | 5 Gb/s on both ports |
| USB 3 right after a restart | not checked yet with this version. An earlier one with a 1 second off time passed |

## Known limits
- **A USB 3 stick left in keeps waking the computer.** It goes to sleep, wakes after about 4 seconds, and repeats. macOS then says the stick wasn't ejected properly. The general USB driver does the same here. Eject and unplug USB 3 devices before the computer sleeps.
- **Monitors aren't checked.** A monitor on USB-C uses the same block, and on some boards so does a normal HDMI or DisplayPort socket.
- **It doesn't fix the package staying in PC6**, a separate problem on this machine that costs about 0.3 W until the display sleeps once.

## Will it work on my machine?
Nobody knows yet. The names, addresses and numbers come from this board's BIOS. Check all of these in your own ACPI tables:

| Look for | On this board |
|---|---|
| Controller ID | `8086:464E` (Hackintool, PCIe tab). Don't add another ID to force it |
| ACPI path | `\_SB.PC00.TXHC` |
| Power switch | `\_SB.PC00.D3C`, which calls `TCOF` (off) and `TCON` (on). It may only exist if "D3Cold" for the Type-C subsystem is enabled in the BIOS |
| "Block is off" answer | `\_SB.PC00.TACK` |
| Wake signal | `0x6D`, the first number in the controller's `_PRW`. If yours differs, change it in `SSDT-TXHC-GPE` |
| `_PS0` and `_PS3` of the controller | both start with a debug line, `ADBG ("CPU XHCI _PS0 Start")` and `ADBG ("CPU XHCI _PS3 Start")`. Each `Find` value below must occur **exactly once** in all your SSDTs together |

If one is missing, stop: the patches won't fit as they are.

First check that you have the problem at all: measure idle power, turn TCSS off in the BIOS, and measure again. No difference means you don't need this.

## Install
Keep a working EFI on a USB stick, and copy your `config.plist` first.

1. Copy `TCSSNative.kext` to `EFI/OC/Kexts`, and both `.aml` files from `ACPI` to `EFI/OC/ACPI`.
2. `Kernel > Add`: `BundlePath` = `TCSSNative.kext`, `PlistPath` = `Contents/Info.plist`, `ExecutablePath` empty, `Enabled` = `True`.
3. `ACPI > Add`: `SSDT-TXHC-GPE.aml`, then `SSDT-TXHC-REARM2.aml`, both `Enabled`.
4. `ACPI > Patch`: two entries, both with `TableSignature` = `53534454` (SSDT) and `Count` = `1`:

   | Comment | Find | Replace |
   |---|---|---|
   | TXHC _PS0 to XPS0 | `1442085F50533008414442470D43505520584843` | `1442085850533008414442470D43505520584843` |
   | TXHC _PS3 to XPS3 | `1444095F50533308414442470D43505520584843` | `1444095850533308414442470D43505520584843` |

5. Restart with no USB 3 devices plugged in.

The patches and renames go together: switch them all on or all off. Don't combine this with another kext that powers the Type-C block down (such as TCSSIdle).

**Check it:**
```bash
ioreg -lw0 -r -n TXHC -d 3 | grep -oE 'AppleIntelICLUSBXHCI|"UsbRTD3Supported" = [A-Za-z]+' | sort -u
```
It should show both the driver name and `"UsbRTD3Supported" = Yes`. Then measure idle power, and test a USB 3 stick before and after a computer sleep.

**Undo:** disable the kext, both SSDTs and both renames, then restart.

## What was tried
| Attempt | Saves power | USB 3 plug-in |
|---|---|---|
| Apple's Ice Lake driver only | no | works |
| + its low-power mode (`_GPE`) | no | works |
| + block kept off while the controller sleeps | yes | not noticed |
| + off/on each time the controller wakes | no | works |
| + block kept off, with the BIOS's plug-in alarm switched on | yes | USB 2 speed only |
| **+ off/on once while the ports are empty, then plug-in detection back on** | **yes** | **works** |
| + controller's wake signal off before computer sleep, to fix the stick problem | – | stops working after a computer sleep |
