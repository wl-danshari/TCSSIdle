# TCSSIdle

Lets the Type-C subsystem of an Intel N150 go idle under macOS, using **Apple's own USB driver** and one small ACPI patch. No kext is needed. On the one machine it was made for, it saves about **0.5 W** of CPU package power, with the display on or off.

The patch is a short text file with comments, so you can read what it does: [ACPI/SSDT-TCSSIdle.dsl](ACPI/SSDT-TCSSIdle.dsl).

> [!WARNING]
> **Experimental, and tested on one mini PC only: a CWWK P6 with an Intel N150 and no USB-C ports.**
> It switches part of the processor off and on again while macOS is running. Don't use it with a USB-C monitor or Thunderbolt: the patch only checks for USB devices. Read [Will it work on my machine?](#will-it-work-on-my-machine) first.

Written with the help of AI (Claude) and tested by a hobbyist, not a kernel developer. Corrections are welcome.

## The problem
The processor has a block for USB-C ports, the **Type-C subsystem (TCSS)**, with its own USB controller (**TXHC**). On this machine it never goes idle under macOS, even with nothing plugged in. Linux powers it down by itself.

Two things are missing on macOS:
1. **Low-power mode.** Apple's USB driver only lets a controller sleep if the BIOS names its wake signal in an ACPI object called `_GPE`. This BIOS doesn't have one.
2. **The switch.** The BIOS describes the block's power switch as an ACPI "power resource" (`D3C`). macOS doesn't use it here.

## How it works
| Part | What it does |
|---|---|
| `SSDT-TCSSIdle`, part 1 | adds `_GPE`, so the driver uses its low-power mode |
| `SSDT-TCSSIdle`, part 2 | when the controller goes to sleep with all ports empty: switches the block off and on once, then switches plug-in detection back on |
| two renames | keep the BIOS's own sleep and wake methods (`_PS0`, `_PS3`), so the patch can call them |

The off/on takes less than 0.1 s. It happens once after startup and once after each computer sleep. If a USB device is plugged in, it waits until the device is unplugged. Why one off/on is enough isn't known.

## Results
CWWK P6, N150, macOS Tahoe 26.7.2, 60 Hz HDMI monitor. CPU package power at idle, six 30-second readings each:

| | Without, average | With, best | With, average |
|---|---|---|---|
| Display on | 0.83 W | **0.32 W** | **0.37 W** |
| Display off | 0.77 W | **0.19 W** | **0.32 W** |

"With" is one run, after the display had been turned off and on since startup. One of its display-on readings was a short 0.53 W spike; without it, the average is 0.34 W.

| Check | Result |
|---|---|
| Computer sleep and wake | 2 sleeps without errors. 8 more with the same patch code and Apple's Ice Lake driver |
| USB 3 right after a restart | 5 Gb/s |
| USB 3 after a computer sleep | 5 Gb/s |

The USB 3 checks used one of the two ports. The other port passed with the Ice Lake driver.

## Known limits
- **A USB 3 stick left in keeps waking the computer.** It goes to sleep, wakes after about 4 seconds, and repeats. macOS then says the stick wasn't ejected properly. This was seen in earlier tests with both of Apple's drivers. It isn't tested with this exact version. Eject and unplug USB 3 devices before the computer sleeps.
- **Monitors aren't checked.** A monitor on USB-C uses the same block, and on some boards so does a normal HDMI or DisplayPort socket.

## Will it work on my machine?
Nobody knows yet. The names, addresses and numbers come from this board's BIOS. Check all of these in your own ACPI tables:

| Look for | On this board |
|---|---|
| Controller ID | `8086:464E` (Hackintool, PCIe tab). Don't add another ID to force it |
| ACPI path | `\_SB.PC00.TXHC` |
| Power switch | `\_SB.PC00.D3C`, which calls `TCOF` (off) and `TCON` (on). It may only exist if "D3Cold" for the Type-C subsystem is enabled in the BIOS |
| "Block is off" answer | `\_SB.PC00.TACK` |
| USB driver | `AppleUSBXHCIPCI`, the one macOS picks by itself |
| Wake signal | `0x6D`, the first number in the controller's `_PRW`. If yours differs, change it in the patch |
| `_PS0` and `_PS3` of the controller | both start with a debug line, `ADBG ("CPU XHCI _PS0 Start")` and `ADBG ("CPU XHCI _PS3 Start")`. Each `Find` value below must occur **exactly once** in all your SSDTs together |

If one is missing, stop: the patch won't fit as it is.

First check that you have the problem at all: measure idle power, turn TCSS off in the BIOS, and measure again. No difference means you don't need this.

## Install
Keep a working EFI on a USB stick, and copy your `config.plist` first.

1. Copy `ACPI/SSDT-TCSSIdle.aml` to `EFI/OC/ACPI`.
2. `ACPI > Add`: `SSDT-TCSSIdle.aml`, `Enabled` = `True`.
3. `ACPI > Patch`: two entries, both with `TableSignature` = `53534454` (SSDT) and `Count` = `1`:

   | Comment | Find | Replace |
   |---|---|---|
   | TXHC _PS0 to XPS0 | `1442085F50533008414442470D43505520584843` | `1442085850533008414442470D43505520584843` |
   | TXHC _PS3 to XPS3 | `1444095F50533308414442470D43505520584843` | `1444095850533308414442470D43505520584843` |

4. Restart with no USB 3 devices plugged in.

The patch and both renames go together: switch them all on or all off. Don't combine this with anything else that powers the Type-C block down.

**Check it:**
```bash
ioreg -lw0 -r -n TXHC -d 3 | grep -oE '"UsbRTD3Supported" = [A-Za-z]+'
```
It should show `"UsbRTD3Supported" = Yes`. Then measure idle power, and test a USB 3 stick before and after a computer sleep.

**Undo:** disable the SSDT and both renames, then restart.

## What was tried
All but the last row used Apple's Ice Lake driver (`AppleIntelICLUSBXHCI`, made for the 2020 MacBooks), assigned to this controller by a small kext.

| Attempt | Saves power | USB 3 plug-in |
|---|---|---|
| Ice Lake driver only | no | works |
| + its low-power mode (`_GPE`) | no | works |
| + block kept off while the controller sleeps | yes | not noticed |
| + off/on each time the controller wakes | no | works |
| + block kept off, with the BIOS's plug-in alarm switched on | yes | USB 2 speed only |
| + off/on once while the ports are empty, then plug-in detection back on | yes | works |
| + controller's wake signal off before computer sleep, to fix the stick problem | – | stops working after a computer sleep |
| **Same off/on, general driver, no kext (this version)** | **yes** | **works** |

The general driver has the same low-power mode, and it also needs `_GPE`. So the kext wasn't needed.
