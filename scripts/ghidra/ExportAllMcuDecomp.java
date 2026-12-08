// Export every currently defined MCU function as searchable decompiler output.
// @category P2000

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */

import java.io.File;
import java.io.PrintWriter;

import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileResults;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;

public class ExportAllMcuDecomp extends GhidraScript {
    @Override
    protected void run() throws Exception {
        String[] arguments = getScriptArgs();
        if (arguments.length != 1) {
            throw new IllegalArgumentException("usage: ExportAllMcuDecomp.java OUTPUT_PATH");
        }

        File destination = new File(arguments[0]);
        File parent = destination.getParentFile();
        if (parent != null) {
            parent.mkdirs();
        }

        DecompInterface decompiler = new DecompInterface();
        decompiler.toggleCCode(true);
        decompiler.toggleSyntaxTree(true);
        if (!decompiler.openProgram(currentProgram)) {
            throw new IllegalStateException("decompiler could not open MCU program");
        }

        int completed = 0;
        int failed = 0;
        try (PrintWriter output = new PrintWriter(destination, "UTF-8")) {
            output.printf("# Full MCU decompiler export: %s%n%n", currentProgram.getName());
            FunctionIterator functions = currentProgram.getFunctionManager().getFunctions(true);
            while (functions.hasNext() && !monitor.isCancelled()) {
                Function function = functions.next();
                output.printf("## %s @ %s (%d bytes)%n%n", function.getName(),
                    function.getEntryPoint(), function.getBody().getNumAddresses());
                DecompileResults result = decompiler.decompileFunction(function, 60, monitor);
                if (result.decompileCompleted() && result.getDecompiledFunction() != null) {
                    output.println("```c");
                    output.println(result.getDecompiledFunction().getC());
                    output.println("```");
                    completed++;
                }
                else {
                    output.printf("decompile failed: %s%n", result.getErrorMessage());
                    failed++;
                }
                output.println();
            }
            output.printf("%nCompleted: %d; failed: %d%n", completed, failed);
        }
        finally {
            decompiler.dispose();
        }

        println("Exported " + completed + " functions (" + failed + " failed) to " + destination);
    }
}
