// Targeted board initialization export for the inspected Linux 3.4 ARK1680 Image.
// Import as ARM:LE:32:v7 at 0x80008000, disable automatic analysis, then postScript.
// @category P2000

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */

import java.io.PrintWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;

import ghidra.app.cmd.disassemble.DisassembleCommand;
import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileResults;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.Address;
import ghidra.program.model.address.AddressSet;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.Instruction;
import ghidra.program.model.symbol.SourceType;

public class DecompileKernelBoard extends GhidraScript {
    private Function define(String name, long entry, int size) throws Exception {
        Address address = toAddr(entry);
        AddressSet body = new AddressSet(address, address.add(size - 1));
        if (!new DisassembleCommand(address, body, true).applyTo(currentProgram, monitor)) {
            throw new IllegalStateException("Could not disassemble " + name);
        }
        Function function = currentProgram.getFunctionManager().createFunction(
            name, address, body, SourceType.USER_DEFINED);
        if (function == null) {
            throw new IllegalStateException("Could not define " + name);
        }
        return function;
    }

    @Override
    protected void run() throws Exception {
        if (getScriptArgs().length != 1) {
            throw new IllegalArgumentException("Pass the output Markdown path.");
        }
        if (currentProgram.getMemory().getInt(toAddr(0x805e03a0L)) != 4200) {
            throw new IllegalStateException("Wrong image/base: expected machine ID 4200 at 0x805e03a0");
        }
        Function irq = define("ark1680_init_irq", 0x805ccd50L, 0x60);
        Function map = define("ark1680_map_io", 0x805ccdb0L, 0x1c);
        DecompInterface decompiler = new DecompInterface();
        decompiler.toggleCCode(true);
        decompiler.toggleSyntaxTree(true);
        if (!decompiler.openProgram(currentProgram)) {
            throw new IllegalStateException("Could not open ARM kernel in decompiler");
        }
        try (PrintWriter output = new PrintWriter(Files.newBufferedWriter(
                Path.of(getScriptArgs()[0]), StandardCharsets.UTF_8))) {
            output.println("# ARK1680 kernel board initialization — Ghidra pseudocode\n");
            output.println("This is generated C-like pseudocode from the vendor binary, not recovered source code. " +
                "Only the two explicitly bounded ARM functions below were disassembled/decompiled; whole-kernel automatic analysis was disabled. " +
                "Function names were assigned from the board descriptor and their roles; unnamed call targets and inferred types require further analysis. " +
                "Because callees were not analyzed, Ghidra may over-infer parameters and arguments (particularly in map_io); " +
                "the ARM listing is the evidence for actual register setup at each call.\n");
            output.println("- Input: `validation/kernel-inspection/Image` (LZO-extracted ARMv7 Linux 3.4.0).\n" +
                "- SHA-256: `5cb0f674efb2b0b9efe055975533c62c143cf6a4bcfb093f67e6b3508e9eb627`.\n" +
                "- Import: raw binary, `ARM:LE:32:v7`, linked base `0x80008000`.\n" +
                "- Board descriptor: raw `0x5d83a0`, virtual `0x805e03a0`, machine ID `4200` (`0x1068`), name `ARK1680`.\n");
            for (Function function : new Function[] {map, irq}) {
                DecompileResults result = decompiler.decompileFunction(function, 60, monitor);
                if (!result.decompileCompleted() || result.getDecompiledFunction() == null) {
                    throw new IllegalStateException("Decompilation failed: " + function.getName() + ": " + result.getErrorMessage());
                }
                output.println("## " + function.getName() + " @ `0x" + function.getEntryPoint() + "`\n");
                output.println("```c\n" + result.getDecompiledFunction().getC() + "```\n");
                output.println("ARM instruction evidence:\n\n```text");
                for (Instruction instruction : currentProgram.getListing().getInstructions(function.getBody(), true)) {
                    output.println(instruction.getAddress() + "  " + instruction);
                }
                output.println("```\n");
            }
            output.println("## Hardware dependency evidence\n");
            output.println("The map function passes 19 mappings from virtual `0x805e1c90` (raw `0x5d9c90`). " +
                "Each row is the four-word ARM `map_desc` layout: virtual address, physical page frame number, length, type.\n");
            output.println("| Virtual | Physical | Length | Type |\n| --- | --- | --- | --- |");
            for (int index = 0; index < 19; index++) {
                Address row = toAddr(0x805e1c90L + index * 16);
                long virtual = Integer.toUnsignedLong(getInt(row));
                long physical = Integer.toUnsignedLong(getInt(row.add(4))) << 12;
                long length = Integer.toUnsignedLong(getInt(row.add(8)));
                int type = getInt(row.add(12));
                output.printf("| `0x%08x` | `0x%08x` | `0x%x` | %d |%n", virtual, physical, length, type);
            }
            output.println("\nThe IRQ initializer passes controller bases `0xf6000000` and `0xf6100000`, which map to physical " +
                "`0xe0c00000` and `0xe0b00000`. These are vendor board dependencies, so selecting an ARMv7 CPU " +
                "or overriding the machine ID alone cannot make this kernel boot on QEMU's generic ARM board. " +
                "This export does not establish successful kernel boot or safe hardware flashing.");
            output.flush();
            if (output.checkError()) {
                throw new IllegalStateException("Could not write complete Markdown output");
            }
        }
        finally {
            decompiler.dispose();
        }
        println("Successfully decompiled 2 bounded ARM board functions.");
    }
}
