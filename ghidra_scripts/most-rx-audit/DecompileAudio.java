/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Yoni Gozman
 */
import java.io.PrintWriter;
import ghidra.app.cmd.disassemble.DisassembleCommand;
import ghidra.app.cmd.function.CreateFunctionCmd;
import ghidra.app.decompiler.*;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.*;
import ghidra.program.model.listing.*;
public class DecompileAudio extends GhidraScript {
protected void run() throws Exception {
long[] funcs={0x80316094L,0x8031603cL,0x80316aacL,0x80316a98L,0x80316af8L,0x8031661cL,0x803165a4L,0x80315d00L,0x80315cdcL,0x80315c78L,0x80315c34L,0x80315bbcL,0x803159fcL,0x803158a8L,0x80315874L,0x80316140L,0x80315fe0L,0x80313d38L,0x80313d90L,0x803164ccL,0x80316590L,0x803164c4L,0x803164d4L,0x803164bcL,0x80316548L,0x80316c30L,0x80316c1cL,0x80316c74L,0x80316c54L,0x803187b0L,0x803185a8L};
DecompInterface dc=new DecompInterface();dc.openProgram(currentProgram);
try(PrintWriter w=new PrintWriter(getScriptArgs()[0])) {
for(long f:funcs){Address a=toAddr(f);new DisassembleCommand(a,null,true).applyTo(currentProgram,monitor);new CreateFunctionCmd(a).applyTo(currentProgram,monitor);Function fn=getFunctionAt(a);w.println("\n## Function "+a);if(fn==null){w.println("NO FUNCTION");continue;}DecompileResults r=dc.decompileFunction(fn,60,monitor);if(r.decompileCompleted())w.println(r.getDecompiledFunction().getC());for(Instruction i:currentProgram.getListing().getInstructions(fn.getBody(),true))w.println(i.getAddress()+" "+i);}
}dc.dispose();}}
