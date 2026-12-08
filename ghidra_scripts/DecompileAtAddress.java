// Decompile functions at explicit entry addresses.
// Headless usage:
//   -postScript DecompileAtAddress.java 0003d0f8 00042714

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */

import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileOptions;
import ghidra.app.decompiler.DecompileResults;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.Address;
import ghidra.program.model.listing.Function;

public class DecompileAtAddress extends GhidraScript {
	@Override
	protected void run() throws Exception {
		if (getScriptArgs().length == 0) {
			printerr("Pass one or more function entry addresses.");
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

		for (String arg : getScriptArgs()) {
			Address addr = toAddr(arg);
			if (addr == null) {
				printerr("Bad address: " + arg);
				continue;
			}
			Function fn = getFunctionAt(addr);
			if (fn == null) {
				fn = getFunctionContaining(addr);
			}
			if (fn == null) {
				printerr("No function found at " + arg);
				continue;
			}
			println("\n==== FUNCTION " + fn.getName() + " @ " + fn.getEntryPoint() + " ====");
			DecompileResults res = ifc.decompileFunction(fn, 90, monitor);
			if (!res.decompileCompleted()) {
				printerr("Decompilation failed: " + fn.getName());
				continue;
			}
			println(res.getDecompiledFunction().getC());
		}
	}
}
