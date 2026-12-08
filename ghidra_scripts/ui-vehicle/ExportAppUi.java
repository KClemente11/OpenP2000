// Bounded UI/config export. Generated pseudocode is not original source. @category P2000

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */
import ghidra.app.script.GhidraScript;
import ghidra.app.decompiler.*;
import ghidra.program.model.listing.*;
import java.io.*;
import java.nio.file.*;
public class ExportAppUi extends GhidraScript {
 public void run() throws Exception {
  String[] args=getScriptArgs(); Path out=Path.of(args[0]);
  DecompInterface di=new DecompInterface(); DecompileOptions opts=new DecompileOptions(); opts.setMaxPayloadMBytes(64); di.setOptions(opts); di.openProgram(currentProgram);
  try(PrintWriter w=new PrintWriter(Files.newBufferedWriter(out))) {
   w.println("/* Ghidra pseudocode: inferred types and calling convention are provisional. */");
   for(Function f:currentProgram.getFunctionManager().getFunctions(true)) {
    String n=f.getName(true);
    if(f.isExternal()) continue;
    boolean selected=false;
    for(int i=1;i<args.length;i++) if(n.contains(args[i])) selected=true;
    if(!selected) continue;
    DecompileResults r=di.decompileFunction(f,60,monitor);
    w.printf("\n/* %s @ %s */\n",n,f.getEntryPoint());
    for(Instruction ins:currentProgram.getListing().getInstructions(f.getBody(),true)) {
     if(n.contains("MCUAdapter_MsnDecoder::getSetItemValueTexts") || n.contains("MCUAdapter_MsnDecoder::getSetItemText")) w.println("/* ASM "+ins.getAddress()+" "+ins+" */");
    }
    w.println(r.decompileCompleted()&&r.getDecompiledFunction()!=null?r.getDecompiledFunction().getC():"/* FAILURE: "+r.getErrorMessage()+" */");
   }
  } finally {di.dispose();}
 }
}
