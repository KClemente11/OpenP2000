// @category P2000

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */
import ghidra.app.script.GhidraScript;
import ghidra.app.decompiler.*;
import ghidra.program.model.listing.*;
import java.io.*;
import java.nio.file.*;
public class ExportCoreScreens extends GhidraScript {
 public void run() throws Exception {
  Path dir=Path.of(getScriptArgs()[0]); Files.createDirectories(dir);
  String prefix=getScriptArgs()[1];
  String[] classes=(getScriptArgs()[2]+",CPreviewLayer,CPlayBackLayer,CFlagLayer,CTipsLayer,CKanImage,CApplicationWnd,CDvrFileList,CAnyMsgBoxLayer").split(",");
  DecompInterface di=new DecompInterface(); di.openProgram(currentProgram);
  try(PrintWriter c=new PrintWriter(Files.newBufferedWriter(dir.resolve(prefix+".selected.c")));
      PrintWriter t=new PrintWriter(Files.newBufferedWriter(dir.resolve(prefix+".functions.tsv")));
      PrintWriter a=new PrintWriter(Files.newBufferedWriter(dir.resolve(prefix+".selected.asm")))) {
   c.println("/* Ghidra pseudocode, not original source; inferred types/ABI provisional. */");
   t.println("address\tname\tdecompiled\tcalled_functions");
   int n=0,ok=0;
   for(Function f:currentProgram.getFunctionManager().getFunctions(true)) {
    if(f.isExternal())continue;
    String name=f.getName(true); boolean selected=name.equals("DvrReadConfig")||name.equals("DvrWriteConfig")||name.equals("MsnCoreApp::checkFactoryConfig")||name.equals("MsnCoreApp::showVersionDlg")||name.equals("TouchKeyMonitor::onTouchCalibrateTimeout");
    for(String cls:classes)if(name.startsWith(cls+"::"))selected=true;
    if(!selected)continue;
    n++; DecompileResults r=di.decompileFunction(f,60,monitor);
    boolean done=r.decompileCompleted()&&r.getDecompiledFunction()!=null;if(done)ok++;
    StringBuilder calls=new StringBuilder();for(Function g:f.getCalledFunctions(monitor)){if(calls.length()>0)calls.append(";");calls.append(g.getName(true));}
    t.printf("%s\t%s\t%s\t%s%n",f.getEntryPoint(),name,done,calls);
    c.printf("\n/* FUNCTION %s @ %s */\n",name,f.getEntryPoint());
    c.println(done?r.getDecompiledFunction().getC():"/* FAILURE: "+r.getErrorMessage()+" */");
    a.printf("\nFUNCTION %s @ %s\n",name,f.getEntryPoint());
    for(Instruction i:currentProgram.getListing().getInstructions(f.getBody(),true))a.println(i.getAddress()+"  "+i);
   }
   println("EXPORT "+prefix+" implementations="+n+" decompiled="+ok);
  }finally{di.dispose();}
 }
}
