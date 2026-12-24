/*
 * TCSSIdle: lets the Type-C subsystem of an Intel N150 go idle under macOS.
 * Needs two renames in config.plist: TXHC _PS0 -> XPS0 and _PS3 -> XPS3 (see README.md).
 *
 * Part 1: _GPE. Apple's USB driver turns on its low-power mode only if the controller has this
 * object: the number of its wake signal. This BIOS doesn't have one. 0x6D is the signal the BIOS
 * itself gives the controller in _PRW. macOS only; Linux doesn't see it.
 *
 * Part 2: _PS3 and _PS0. When Apple's driver puts the USB controller to sleep:
 *   1. wake it briefly and look at the ports; if something is plugged in, change nothing
 *   2. remember which ports have "wake me when something is plugged in" switched on
 *   3. switch the Type-C block off, wait until its manager (the IOM) answers "off", give it 10 ms
 *      more, and switch it on again (this is what saves the power). No answer: about 1 second
 *   4. switch those wake settings back on, because the off/on wiped them
 *   5. put the controller back to sleep
 * Once per boot and once after each computer sleep is enough. Apple's driver restores all its other
 * settings by itself when it wakes the controller.
 */
DefinitionBlock ("", "SSDT", 2, "N150", "TCSSIDLE", 0x00000001)
{
    External (\_SB.PC00.D3C._ON, MethodObj)         // BIOS: Type-C block on
    External (\_SB.PC00.D3C._OFF, MethodObj)        // BIOS: Type-C block off
    External (\_SB.PC00.TACK, FieldUnitObj)        // the IOM's answer: 1 = block off, 0 = block on
    External (\_SB.PC00.TXHC, DeviceObj)            // the Type-C USB controller
    External (\_SB.PC00.TXHC.BASE, MethodObj)       // BIOS: address of its PCI settings
    External (\_SB.PC00.TXHC.D0D3, FieldUnitObj)    // its power state: 0 = awake, 3 = asleep
    External (\_SB.PC00.TXHC.XPS0, MethodObj)       // original _PS0
    External (\_SB.PC00.TXHC.XPS3, MethodObj)       // original _PS3

    If (_OSI ("Darwin"))                            // Part 1
    {
        Scope (\_SB.PC00.TXHC)
        {
            Name (_GPE, 0x6D)
        }
    }

    Scope (\_SB.PC00.TXHC)                          // Part 2
    {
        Name (CYCN, One)                            // 1 = the off/on cycle is still needed

        OperationRegion (XCFG, SystemMemory, BASE (), 0x0100)
        Field (XCFG, ByteAcc, NoLock, Preserve)
        {
            Offset (0x04), XCMD, 8,                 // bit 1 = registers may be accessed
            Offset (0x75), XPME, 8                  // 0x01 = wake signal on, 0x80 = clear an old one
        }
        Field (XCFG, DWordAcc, NoLock, Preserve)
        {
            Offset (0x10), XBAL, 32, XBAH, 32       // where the USB registers are
        }

        Method (RD32, 1, Serialized)                // read one USB register
        {
            OperationRegion (XREG, SystemMemory, Arg0, 0x04)
            Field (XREG, DWordAcc, NoLock, Preserve) { XVAL, 32 }
            Return (XVAL)
        }

        Method (WR32, 2, Serialized)                // write one USB register
        {
            OperationRegion (XREG, SystemMemory, Arg0, 0x04)
            Field (XREG, DWordAcc, NoLock, Preserve) { XVAL, 32 }
            Store (Arg1, XVAL)
        }

        Method (CYCL, 0, Serialized)
        {
            Name (WAKE, Package (0x08) { 0, 0, 0, 0, 0, 0, 0, 0 })

            Store (Zero, D0D3)                      // 1. controller awake
            Sleep (10)
            Store (XCMD, Local6)
            Or (XCMD, 0x02, XCMD)
            Store (XBAL, Local4)
            Store (XBAH, Local5)
            Or (ShiftLeft (Local5, 32), And (Local4, 0xFFFFFFF0), Local0)

            Store (Zero, Local1)                    // number of ports, 0 = leave everything alone
            If (LNotEqual (Local0, Zero))
            {
                Store (RD32 (Local0), Local2)
                If (LAnd (LNotEqual (Local2, 0xFFFFFFFF), LNotEqual (Local2, Zero)))
                {
                    Store (ShiftRight (RD32 (Add (Local0, 0x04)), 24), Local1)
                    Add (Local0, And (Local2, 0xFF), Local0)    // start of the working registers
                }
            }
            If (LGreater (Local1, 0x08)) { Store (Zero, Local1) }

            Store (Zero, Local2)                    // 2. look at each port
            Store (Local1, Local7)
            While (LLess (Local2, Local7))
            {
                Store (RD32 (Add (Local0, Add (0x0400, Multiply (Local2, 0x10)))), Local3)
                If (And (Local3, One)) { Store (Zero, Local1) }             // something is plugged in
                Store (And (Local3, 0x0E000000), Index (WAKE, Local2))      // its three wake settings
                Increment (Local2)
            }

            If (LNotEqual (Local1, Zero))
            {
                Store (0x80, XPME)                  // 3. asleep, wake signal quiet, block off and on
                Store (0x03, D0D3)
                Sleep (10)
                Store (\_SB.PC00.TACK, Local3)      // must be 0 now, or the answer means nothing
                \_SB.PC00.D3C._OFF ()
                Store (Zero, Local2)                // wait for the answer, 1 second at most
                While (LLess (Local2, 1000))
                {
                    Sleep (One)
                    Increment (Local2)
                    If (LAnd (LEqual (Local3, Zero), LEqual (\_SB.PC00.TACK, One))) { Break }
                }
                Sleep (10)
                \_SB.PC00.D3C._ON ()
                Store (Zero, D0D3)
                Sleep (10)

                If (LNotEqual (XBAL, Local4)) { Store (Local4, XBAL) }
                If (LNotEqual (XBAH, Local5)) { Store (Local5, XBAH) }
                Or (XCMD, 0x02, XCMD)

                Store (Zero, Local2)                // wait until the controller is ready (100 ms at most)
                While (LAnd (And (RD32 (Add (Local0, 0x04)), 0x0800), LLess (Local2, 100)))
                {
                    Sleep (One)
                    Increment (Local2)
                }

                Store (Zero, Local2)                // 4. wake settings back on
                While (LLess (Local2, Local1))
                {
                    Add (Local0, Add (0x0400, Multiply (Local2, 0x10)), Local7)
                    Store (And (RD32 (Local7), 0x0000C200), Local3)         // keep port power and light
                    WR32 (Local7, Or (Local3, DerefOf (Index (WAKE, Local2))))
                    Increment (Local2)
                }
                Store (Zero, CYCN)
            }

            Store (Local6, XCMD)                    // 5. back to sleep, wake signal on
            Store (0x81, XPME)
            Store (0x03, D0D3)
            Sleep (10)
        }

        Method (_PS3, 0, Serialized)                // going to sleep
        {
            XPS3 ()
            If (LAnd (_OSI ("Darwin"), CYCN)) { CYCL () }
        }

        Method (_PS0, 0, Serialized)                // waking up
        {
            // Already awake here = the computer itself just slept, so the cycle is needed again.
            If (LNotEqual (D0D3, 0x03)) { Store (One, CYCN) }
            XPS0 ()
        }
    }
}
