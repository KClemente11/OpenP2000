// Complete local launcher implementation export. @category P2000

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */
import ghidra.app.script.GhidraScript;
import ghidra.app.decompiler.*;
import ghidra.program.model.listing.*;
import ghidra.program.model.mem.*;
import ghidra.program.model.symbol.*;
import java.io.*;
import java.nio.file.*;
public class ExportSharedUi extends GhidraScript {
 public void run() throws Exception {
  Path dir=Path.of(getScriptArgs()[0]); Files.createDirectories(dir);
  DecompInterface di=new DecompInterface(); di.openProgram(currentProgram);
  try(PrintWriter c=new PrintWriter(Files.newBufferedWriter(dir.resolve("shared_ui_decompiled.c")));
      PrintWriter t=new PrintWriter(Files.newBufferedWriter(dir.resolve("shared_ui_functions.tsv")));
      PrintWriter a=new PrintWriter(Files.newBufferedWriter(dir.resolve("shared_ui_disassembly.txt")));
      PrintWriter s=new PrintWriter(Files.newBufferedWriter(dir.resolve("shared_ui_strings.tsv")))) {
   c.println("/* Generated Ghidra pseudocode; not original source; inferred types/ABI provisional. */");
   t.println("address\tname\tprototype\tbody_bytes\texternal\tthunk\tdecompiled\tcalled_functions");
   int n=0,ok=0;
   for(Function f:currentProgram.getFunctionManager().getFunctions(true)) {
    MemoryBlock block=currentProgram.getMemory().getBlock(f.getEntryPoint());
    if(f.isExternal() || block==null || !block.isExecute() || block.getName().equals(".plt")) continue;
    String fn=f.getName(true);
    String[] wanted={"PlayListDlg::", "UpdateDialog::", "AirConditionDlg::", "OptionListDialog::", "MsnChooseDialog::", "LoadingDlg::", "TipsDialog::", "StatusBar::", "Ui_UpdateDialog::", "Ui_AirConditionDlg::", "Ui_OptionListDialog::", "Ui_MsnChooseDialog::", "Ui_StatusBar::", "Ui_LoadingDlg::"};
    boolean keep=false;for(String prefix:wanted)if(fn.startsWith(prefix))keep=true;
    if(fn.equals("MsnMainWindow::getResourceName")||fn.equals("MsnWindowManager::home")||fn.equals("MsnWindowManager::back"))keep=true;
    if(!keep || fn.contains("~") || fn.endsWith("metaObject") || fn.endsWith("qt_metacall") || fn.endsWith("qt_metacast"))continue;
    n++; DecompileResults r=di.decompileFunction(f,90,monitor);
    boolean done=r.decompileCompleted()&&r.getDecompiledFunction()!=null; if(done)ok++;
    StringBuilder calls=new StringBuilder(); for(Function g:f.getCalledFunctions(monitor)){if(calls.length()>0)calls.append(";");calls.append(g.getName(true));}
    t.printf("%s\t%s\t%s\t%d\t%s\t%s\t%s\t%s%n",f.getEntryPoint(),f.getName(true),f.getPrototypeString(false,false),f.getBody().getNumAddresses(),f.isExternal(),f.isThunk(),done,calls);
    c.printf("\n/* FUNCTION %s @ %s */\n",f.getName(true),f.getEntryPoint());
    c.println(done?r.getDecompiledFunction().getC():"/* FAILURE: "+r.getErrorMessage()+" */");
    a.printf("\nFUNCTION %s @ %s\n",f.getName(true),f.getEntryPoint());
    for(Instruction i:currentProgram.getListing().getInstructions(f.getBody(),true)) a.println(i.getAddress()+"  "+i);
   }
   for(Data d:currentProgram.getListing().getDefinedData(true))if(d.hasStringValue())s.println(d.getAddress()+"\t"+d.getDefaultValueRepresentation());
   println("EXPORT implementations="+n+" decompiled="+ok);
  }finally{di.dispose();}
 }
}
