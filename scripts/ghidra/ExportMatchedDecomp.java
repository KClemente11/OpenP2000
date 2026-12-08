// Export decompiled functions whose symbol names match a regular expression.
// @category P2000

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */

import java.io.File;
import java.io.PrintWriter;
import java.util.regex.Pattern;

import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileResults;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;

public class ExportMatchedDecomp extends GhidraScript {
    @Override
    protected void run() throws Exception {
        String[] arguments = getScriptArgs();
        if (arguments.length != 2) {
            throw new IllegalArgumentException(
                "usage: ExportMatchedDecomp.java OUTPUT_PATH NAME_REGEX");
        }
        File destination = new File(arguments[0]);
        File parent = destination.getParentFile();
        if (parent != null) {
            parent.mkdirs();
        }
        Pattern pattern = Pattern.compile(arguments[1], Pattern.CASE_INSENSITIVE);
        DecompInterface decompiler = new DecompInterface();
        decompiler.toggleCCode(true);
        decompiler.toggleSyntaxTree(true);
        if (!decompiler.openProgram(currentProgram)) {
            throw new IllegalStateException("decompiler could not open program");
        }
        int matched = 0;
        try (PrintWriter output = new PrintWriter(destination, "UTF-8")) {
            output.printf("# Matched decompiler export: %s%n%n", currentProgram.getName());
            FunctionIterator functions = currentProgram.getFunctionManager().getFunctions(true);
            while (functions.hasNext() && !monitor.isCancelled()) {
                Function function = functions.next();
                if (!pattern.matcher(function.getName()).find()) {
                    continue;
                }
                matched++;
                output.printf("## %s @ %s%n%n", function.getName(), function.getEntryPoint());
                DecompileResults result = decompiler.decompileFunction(function, 90, monitor);
                if (result.decompileCompleted() && result.getDecompiledFunction() != null) {
                    output.println("```c");
                    output.println(result.getDecompiledFunction().getC());
                    output.println("```");
                }
                else {
                    output.printf("decompile failed: %s%n", result.getErrorMessage());
                }
                output.println();
            }
            output.printf("Matched: %d%n", matched);
        }
        finally {
            decompiler.dispose();
        }
        println("Exported " + matched + " matching functions to " + destination);
    }
}
