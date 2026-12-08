// Export a reproducible first-pass analysis of the decoded P2000 MCU image.
// @category P2000

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */

import java.io.File;
import java.io.PrintWriter;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

import ghidra.app.cmd.disassemble.DisassembleCommand;
import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileResults;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.Address;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;
import ghidra.program.model.mem.Memory;
import ghidra.program.model.symbol.SourceType;
import ghidra.program.model.symbol.Reference;
import ghidra.program.model.symbol.ReferenceIterator;

public class ExportMcuAnalysis extends GhidraScript {
    private static final long IMAGE_BASE = 0x08000000L;
    private static final long IMAGE_END = 0x08020000L;
    private static final long RESET_ADDRESS = 0x0800422cL;

    private boolean isImageCodePointer(long value) {
        long address = value & ~1L;
        return (value & 1L) != 0 && address >= IMAGE_BASE && address < IMAGE_END;
    }

    private Function ensureFunction(Address address, String name) throws Exception {
        Function function = getFunctionAt(address);
        if (function == null) {
            function = getFunctionContaining(address);
        }
        if (function != null) {
            return function;
        }
        new DisassembleCommand(address, null, true).applyTo(currentProgram, monitor);
        function = createFunction(address, name);
        if (function != null && function.getName().startsWith("FUN_")) {
            function.setName(name, SourceType.USER_DEFINED);
        }
        return function;
    }

    private void writeDecompile(PrintWriter output, DecompInterface decompiler, Function function) {
        if (function == null) {
            return;
        }
        output.printf("\n## %s @ %s%n%n", function.getName(), function.getEntryPoint());
        DecompileResults results = decompiler.decompileFunction(function, 60, monitor);
        if (!results.decompileCompleted() || results.getDecompiledFunction() == null) {
            output.printf("decompile failed: %s%n", results.getErrorMessage());
            return;
        }
        output.println("```c");
        output.println(results.getDecompiledFunction().getC());
        output.println("```");
    }

    @Override
    protected void run() throws Exception {
        String[] arguments = getScriptArgs();
        if (arguments.length != 1) {
            throw new IllegalArgumentException("usage: ExportMcuAnalysis.java OUTPUT_PATH");
        }

        File destination = new File(arguments[0]);
        File parent = destination.getParentFile();
        if (parent != null) {
            parent.mkdirs();
        }

        Memory memory = currentProgram.getMemory();
        Address base = toAddr(IMAGE_BASE);
        List<Function> vectorFunctions = new ArrayList<>();

        try (PrintWriter output = new PrintWriter(destination, "UTF-8")) {
            output.println("# Ghidra MCU analysis export");
            output.println();
            output.printf("Program: `%s`%n%n", currentProgram.getName());
            output.println("## Vector table");
            output.println();
            output.println("| Index | Stored value | Target | Function |");
            output.println("| ---: | ---: | ---: | --- |");

            for (int index = 0; index < 32; index++) {
                long value = Integer.toUnsignedLong(memory.getInt(base.add(index * 4L)));
                String targetText = "-";
                String functionName = "-";
                if (isImageCodePointer(value)) {
                    Address target = toAddr(value & ~1L);
                    targetText = target.toString();
                    Function function = ensureFunction(target, String.format("vector_%02d", index));
                    if (function != null) {
                        vectorFunctions.add(function);
                        functionName = function.getName();
                    }
                }
                output.printf("| %d | `0x%08x` | `%s` | `%s` |%n", index, value, targetText, functionName);
            }

            Function reset = ensureFunction(toAddr(RESET_ADDRESS), "reset_handler");
            Set<Function> selected = new LinkedHashSet<>();
            if (reset != null) {
                selected.add(reset);
            }
            long[] startupTargets = {
                0x08004204L, 0x08013810L, 0x08013a58L,
                0x08013740L, 0x080137bcL
            };
            for (long target : startupTargets) {
                Function function = ensureFunction(toAddr(target), String.format("startup_%08x", target));
                if (function != null) {
                    selected.add(function);
                }
            }
            long[] peripheralTargets = {
                0x08001222L, 0x08002b18L, 0x08002f7aL, 0x08006788L,
                0x080084ceL, 0x080087a0L, 0x080092beL, 0x08009a12L,
                0x0800a1b2L, 0x0800a264L, 0x0800bc84L
            };
            for (long target : peripheralTargets) {
                Function function = ensureFunction(toAddr(target), String.format("peripheral_%08x", target));
                if (function != null) {
                    selected.add(function);
                }
            }
            for (Function function : new ArrayList<>(selected)) {
                selected.addAll(function.getCalledFunctions(monitor));
            }

            output.println("\n## Function inventory\n");
            FunctionIterator functions = currentProgram.getFunctionManager().getFunctions(true);
            int functionCount = 0;
            while (functions.hasNext()) {
                functions.next();
                functionCount++;
            }
            output.printf("Ghidra-defined functions: **%d**%n%n", functionCount);

            output.println("| Function | Entry | Size |\n| --- | ---: | ---: |");
            functions = currentProgram.getFunctionManager().getFunctions(true);
            while (functions.hasNext()) {
                Function function = functions.next();
                output.printf("| `%s` | `%s` | %d |%n", function.getName(),
                    function.getEntryPoint(), function.getBody().getNumAddresses());
            }

            output.println("Reset/peripheral analysis selection:");
            selected.stream()
                .sorted(Comparator.comparing(function -> function.getEntryPoint().getOffset()))
                .forEach(function -> output.printf("- `%s` at `%s`, %d bytes%n",
                    function.getName(), function.getEntryPoint(), function.getBody().getNumAddresses()));

            output.println("\nSelected-function callers:\n");
            output.println("| Function | Callers |");
            output.println("| --- | --- |");
            for (Function function : selected) {
                List<String> callers = function.getCallingFunctions(monitor).stream()
                    .sorted(Comparator.comparing(item -> item.getEntryPoint().getOffset()))
                    .map(item -> String.format("`%s@%s`", item.getName(), item.getEntryPoint()))
                    .toList();
                output.printf("| `%s@%s` | %s |%n", function.getName(), function.getEntryPoint(),
                    String.join(", ", callers));
            }

            output.println("\n## Known peripheral-base literals\n");
            output.println("| Peripheral family | Base | Count | Literal offsets | Referencing functions |");
            output.println("| --- | ---: | ---: | --- | --- |");
            Map<Long, String> peripheralBases = new LinkedHashMap<>();
            peripheralBases.put(0x40000000L, "TIMER1/TIM2");
            peripheralBases.put(0x40000400L, "TIMER2/TIM3");
            peripheralBases.put(0x40000800L, "TIMER3/TIM4");
            peripheralBases.put(0x40000c00L, "TIMER4/TIM5");
            peripheralBases.put(0x40001000L, "TIMER5/TIM6");
            peripheralBases.put(0x40001400L, "TIMER6/TIM7");
            peripheralBases.put(0x40003000L, "FWDGT/IWDG");
            peripheralBases.put(0x40004400L, "USART1/USART2");
            peripheralBases.put(0x40004800L, "USART2/USART3");
            peripheralBases.put(0x40004c00L, "UART3/UART4");
            peripheralBases.put(0x40005000L, "UART4/UART5");
            peripheralBases.put(0x40005400L, "I2C0/I2C1");
            peripheralBases.put(0x40006400L, "CAN0/CAN1");
            peripheralBases.put(0x40006800L, "CAN1/CAN2");
            peripheralBases.put(0x40010800L, "GPIOA");
            peripheralBases.put(0x40010c00L, "GPIOB");
            peripheralBases.put(0x40011000L, "GPIOC");
            peripheralBases.put(0x40011400L, "GPIOD");
            peripheralBases.put(0x40011800L, "GPIOE");
            peripheralBases.put(0x40011c00L, "GPIOF");
            peripheralBases.put(0x40012000L, "GPIOG");
            peripheralBases.put(0x40012c00L, "ADC0");
            peripheralBases.put(0x40013400L, "TIMER0/TIM1");
            peripheralBases.put(0x40013800L, "SPI0/SPI1");
            peripheralBases.put(0x40021000L, "RCU/RCC");
            peripheralBases.put(0x40022000L, "FMC/FLASH");
            long imageLength = memory.getBlock(base).getSize();
            for (Map.Entry<Long, String> peripheral : peripheralBases.entrySet()) {
                List<String> offsets = new ArrayList<>();
                Set<String> users = new LinkedHashSet<>();
                for (long offset = 0; offset + 4 <= imageLength; offset += 4) {
                    long value = Integer.toUnsignedLong(memory.getInt(base.add(offset)));
                    if (value == peripheral.getKey()) {
                        offsets.add(String.format("`0x%05x`", offset));
                        ReferenceIterator references = currentProgram.getReferenceManager()
                            .getReferencesTo(base.add(offset));
                        while (references.hasNext()) {
                            Reference reference = references.next();
                            Function user = getFunctionContaining(reference.getFromAddress());
                            if (user != null) {
                                users.add(String.format("`%s@%s`", user.getName(), user.getEntryPoint()));
                            }
                        }
                    }
                }
                if (!offsets.isEmpty()) {
                    output.printf("| %s | `0x%08x` | %d | %s | %s |%n",
                        peripheral.getValue(), peripheral.getKey(), offsets.size(),
                        String.join(", ", offsets), String.join(", ", users));
                }
            }

            output.println("\n## Decompiled reset-path functions");
            DecompInterface decompiler = new DecompInterface();
            decompiler.toggleCCode(true);
            decompiler.toggleSyntaxTree(true);
            if (!decompiler.openProgram(currentProgram)) {
                throw new IllegalStateException("decompiler could not open the MCU program");
            }
            for (Function function : selected.stream().limit(32).toList()) {
                writeDecompile(output, decompiler, function);
            }
            decompiler.dispose();
        }

        println("Exported MCU analysis to " + destination.getAbsolutePath());
    }
}
