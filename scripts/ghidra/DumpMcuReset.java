// Ghidra headless helper: disassemble the decoded MCU reset handler.
// @category P2000

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */

import ghidra.app.cmd.disassemble.DisassembleCommand;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.Address;
import ghidra.program.model.listing.Instruction;

public class DumpMcuReset extends GhidraScript {
    private void dump(long rawAddress, int count) {
        Address address = toAddr(rawAddress);
        new DisassembleCommand(address, null, true).applyTo(currentProgram, monitor);
        println("Instructions at " + address + ":");
        Instruction instruction = currentProgram.getListing().getInstructionAt(address);
        for (int index = 0; index < count && instruction != null; index++) {
            println(instruction.getAddress() + "  " + instruction);
            instruction = instruction.getNext();
        }
    }

    @Override
    protected void run() throws Exception {
        println("Decoded MCU reset handler:");
        dump(0x08004204L, 40);
        dump(0x08013810L, 40);
    }
}
