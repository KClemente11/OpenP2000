// Reports basic information about the currently opened program.

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */

import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.Address;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;
import ghidra.program.model.listing.InstructionIterator;
import ghidra.program.model.mem.MemoryBlock;
import ghidra.program.model.listing.Data;
import ghidra.program.model.data.StringDataInstance;

public class ReportProgramSummary extends GhidraScript {
	@Override
	protected void run() throws Exception {
		println("Program: " + currentProgram.getName());
		println("Language: " + currentProgram.getLanguageID());
		println("Compiler: " + currentProgram.getCompilerSpec().getCompilerSpecID());
		println("Image base: " + currentProgram.getImageBase());
		println("Min address: " + currentProgram.getMinAddress());
		println("Max address: " + currentProgram.getMaxAddress());

		println("Memory blocks:");
		for (MemoryBlock block : currentProgram.getMemory().getBlocks()) {
			println("  " + block.getName() + " " + block.getStart() + " -> " + block.getEnd() +
				" size=" + block.getSize() + " loaded=" + block.isLoaded() + " execute=" + block.isExecute());
		}

		int functionCount = 0;
		FunctionIterator functions = currentProgram.getFunctionManager().getFunctions(true);
		for (Function f : functions) {
			functionCount++;
		}
		println("Function count: " + functionCount);

		int instructionCount = 0;
		InstructionIterator instructions = currentProgram.getListing().getInstructions(true);
		while (instructions.hasNext()) {
			instructions.next();
			instructionCount++;
		}
		println("Instruction count: " + instructionCount);

		int definedDataCount = 0;
		int stringCount = 0;
		for (Data data : currentProgram.getListing().getDefinedData(true)) {
			definedDataCount++;
			if (StringDataInstance.isString(data)) {
				stringCount++;
			}
		}
		println("Defined data count: " + definedDataCount);
		println("Defined string count: " + stringCount);

		Address entry = currentProgram.getSymbolTable().getExternalEntryPointIterator().hasNext()
			? currentProgram.getSymbolTable().getExternalEntryPointIterator().next()
			: null;
		println("External entry point: " + entry);
	}
}
