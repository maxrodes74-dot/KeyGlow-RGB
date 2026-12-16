'use strict';
// Test the packaged file layout on the actual OS without installing the app.
const fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const {execFileSync}=require('node:child_process');
const key=(process.platform==='win32'?'win':process.platform)+'-'+process.arch;
const mac=process.platform==='darwin',win=process.platform==='win32';
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'keyglow-portable-'));
try {
  const runtime=path.join(tmp,'runtime');
  fs.mkdirSync(path.join(runtime,'bin'),{recursive:true});
  fs.copyFileSync(process.execPath,path.join(runtime,win?'node.exe':'bin/node'));
  // Disposable fixture. Real distributors must include the official release license.
  fs.writeFileSync(path.join(runtime,'LICENSE'),'Temporary packaging smoke test only.');
  execFileSync(process.execPath,[path.join(__dirname,'bundle.js'),key,runtime,tmp],{stdio:'inherit'});
  const pkg=path.join(tmp,mac?'KeyGlow RGB.app':'KeyGlow RGB');
  const app=path.join(pkg,mac?'Contents/Resources/app':'app');
  if(mac)execFileSync('/usr/bin/plutil',['-lint',path.join(pkg,'Contents/Info.plist')],{stdio:'inherit'});
  if(!win)fs.accessSync(path.join(pkg,mac?'Contents/MacOS/KeyGlow':'KeyGlow RGB'),fs.constants.X_OK);
  const exe=path.join(app,win?'node.exe':'node');
  execFileSync(exe,['--test','desktop/test.js'],{cwd:app,stdio:'inherit'});
} finally {
  fs.rmSync(tmp,{force:true,recursive:true,maxRetries:4,retryDelay:500});
}
