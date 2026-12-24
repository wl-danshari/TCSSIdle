/*
 * EXPERIMENT, only together with TCSSNative.kext.
 * Apple's Ice Lake USB driver (AppleIntelICLUSBXHCI) turns on its low-power mode (RTD3) only if the
 * controller has an ACPI object _GPE: the wake signal it uses. This BIOS doesn't have one.
 * 0x6D is the signal the BIOS itself gives TXHC in _PRW. macOS only; Linux doesn't see it.
 */
DefinitionBlock ("", "SSDT", 2, "N150", "TXHCGPE", 0x00000001)
{
    External (\_SB.PC00.TXHC, DeviceObj)

    If (_OSI ("Darwin"))
    {
        Scope (\_SB.PC00.TXHC)
        {
            Name (_GPE, 0x6D)
        }
    }
}
