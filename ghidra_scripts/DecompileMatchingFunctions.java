// Decompile functions whose names contain one of the provided substrings.
// Headless usage:
//   -postScript DecompileMatchingFunctions.java checkMCUUpdateFile tryOpenUpdateFile

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */

import java.util.ArrayList;
import java.util.List;

import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileOptions;
import ghidra.app.decompiler.DecompileResults;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.symbol.Symbol;
import ghidra.program.model.symbol.SymbolIterator;
import ghidra.program.model.symbol.SymbolTable;

public class DecompileMatchingFunctions extends GhidraScript {
	@Override
	protected void run() throws Exception {
		if (getScriptArgs().length == 0) {
			printerr("Pass one or more substrings to match function/symbol names.");
			return;
		}

		List<String> needles = new ArrayList<>();
		for (String arg : getScriptArgs()) {
			needles.add(arg);
		}

		SymbolTable table = currentProgram.getSymbolTable();
		List<Function> matches = new ArrayList<>();
		SymbolIterator it = table.getAllSymbols(true);
		while (it.hasNext()) {
			Symbol sym = it.next();
			String name = sym.getName();
			for (String needle : needles) {
				if (name.contains(needle)) {
					Function fn = getFunctionContaining(sym.getAddress());
					if (fn != null && !matches.contains(fn)) {
						matches.add(fn);
						println("MATCH " + needle + " -> " + fn.getName() + " @ " + fn.getEntryPoint());
					}
				}
			}
		}

		if (matches.isEmpty()) {
			println("No matching functions found.");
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
