// Decompile functions whose names exactly match one of the provided names.
// Headless usage:
//   -postScript DecompileExactFunctions.java onStartUpdateMCU getUpdateFilePath

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */

import java.util.LinkedHashSet;
import java.util.Set;

import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileOptions;
import ghidra.app.decompiler.DecompileResults;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;

public class DecompileExactFunctions extends GhidraScript {
	@Override
	protected void run() throws Exception {
		if (getScriptArgs().length == 0) {
			printerr("Pass one or more exact function names.");
			return;
		}

		Set<String> wanted = new LinkedHashSet<>();
		for (String arg : getScriptArgs()) {
			wanted.add(arg);
		}

		Set<Function> matches = new LinkedHashSet<>();
		FunctionIterator it = currentProgram.getFunctionManager().getFunctions(true);
		while (it.hasNext()) {
			Function fn = it.next();
			if (wanted.contains(fn.getName())) {
				matches.add(fn);
				println("MATCH " + fn.getName() + " @ " + fn.getEntryPoint());
			}
		}

		if (matches.isEmpty()) {
			println("No exact function matches found.");
			return;
		}

		DecompInterface ifc = new DecompInterface();
		DecompileOptions options = new DecompileOptions();
		ifc.setOptions(options);
		ifc.toggleCCode(true);
		ifc.toggleSyntaxTree(true);
		if (!ifc.openProgram(currentProgram)) {
			printerr("Failed to open program in decompiler");
			return;
		}

		for (Function fn : matches) {
			println("\n==== FUNCTION " + fn.getName() + " @ " + fn.getEntryPoint() + " ====");
			DecompileResults res = ifc.decompileFunction(fn, 60, monitor);
			if (!res.decompileCompleted()) {
				printerr("Decompilation failed: " + fn.getName());
				continue;
			}
			println(res.getDecompiledFunction().getC());
		}
	}
}
