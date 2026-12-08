// Bounded analysis of the demo footer; generated output is not original source.
// @category P2000

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */
import ghidra.app.script.GhidraScript;
import ghidra.app.decompiler.*;
import ghidra.program.model.listing.*;
import java.io.*;
public class ExportDemoFooter extends GhidraScript {
 public void run() throws Exception {
  DecompInterface di=new DecompInterface(); di.openProgram(currentProgram);
  try(PrintWriter out=new PrintWriter(getScriptArgs()[0])) {
   long[] entries={0x77238L,0x774b8L,0x793ccL,0x79674L};
   for(long entry:entries) {
    Function f=getFunctionAt(toAddr(entry));
    if(f==null) throw new IllegalStateException("Missing function: "+entry);
    DecompileResults result=di.decompileFunction(f,60,monitor);
    out.println("/* "+f.getName(true)+" @ "+f.getEntryPoint()+" */");
    out.println(result.getDecompiledFunction().getC());
    for(Instruction i:currentProgram.getListing().getInstructions(f.getBody(),true)) out.println("// "+i.getAddress()+" "+i);
   }
  }finally{di.dispose();}
 }
}
