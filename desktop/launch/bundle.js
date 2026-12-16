'use strict';
// Assemble portable folders from already verified, extracted official Node archives.
// Run npm ci in desktop first, then node launch/bundle.js <platform> <runtime directory> <output directory>.
const fs=require('node:fs'), path=require('node:path');
const {execFileSync}=require('node:child_process');
const [, , platform, runtime, dest]=process.argv;
const root=path.resolve(__dirname,'../..');
if(!['linux-x64','darwin-arm64','darwin-x64','win-x64'].includes(platform) || !runtime || !dest)
  throw Error('Supply a platform, Node runtime directory and destination.');
const win=platform==='win-x64',mac=platform.startsWith('darwin');
const pkg=path.resolve(dest,mac?'KeyGlow RGB.app':'KeyGlow RGB');
const app=path.join(pkg,mac?'Contents/Resources/app':'app');
const copy=(f,to=f,base=root)=>fs.cpSync(path.join(base,f),path.join(app,to),{recursive:true});
const put=(f,content)=>{
  const name=path.join(pkg,f);
  fs.mkdirSync(path.dirname(name),{recursive:true});
  fs.writeFileSync(name,content,{mode:0o755});
};
for (const file of ['LICENSE','docs/icon.png','Sources/OwnEffects.swift','Sources/KeychronModels.swift',
  'desktop/README.md','desktop/public','desktop/main.js','desktop/models.js','desktop/network.js',
  'desktop/keyboard.js','desktop/live.js','desktop/profiles.js','desktop/battery.js','desktop/test.js','desktop/test-device.js','desktop/package.json',
  'desktop/node_modules/pkg-prebuilds']) copy(file);
const binding=win?'HID-win32-x64':mac?'HID-'+platform:'HID_hidraw-'+platform;
for(const file of ['binding-options.js','nodehid.js','package.json','LICENSE-bsd.txt','prebuilds/'+binding])
  copy('desktop/node_modules/node-hid/'+file);
copy('LICENSE','NODE-LICENSE.txt',runtime);
copy(win?'node.exe':'bin/node',win?'node.exe':'node',runtime);
if(!win)fs.chmodSync(path.join(app,'node'),0o755);
if (win) {
  // Wrap the project's original 256 px PNG in an ICO directory.
  const png=fs.readFileSync(path.join(app,'docs/icon.png'));
  const dir=Buffer.from([0,0,1,0,1,0,0,0,0,0,1,0,32,0,0,0,0,0,22,0,0,0]);
  dir.writeUInt32LE(png.length,14);
  put('app/keyglow.ico',Buffer.concat([dir,png]));
  const compiler=path.join(process.env.WINDIR,'Microsoft.NET/Framework64/v4.0.30319/csc.exe');
  execFileSync(compiler,['/nologo','/target:winexe','/platform:x64','/reference:System.Windows.Forms.dll',
    '/reference:System.Drawing.dll','/reference:Microsoft.CSharp.dll','/codepage:65001',
    '/win32icon:'+path.join(app,'keyglow.ico'),'/out:'+path.join(pkg,'KeyGlow RGB.exe'),path.join(__dirname,'Windows.cs')],{stdio:'inherit'});
} else if(mac) {
  fs.copyFileSync(path.join(root,'Resources/AppIcon.icns'),path.join(pkg,'Contents/Resources/AppIcon.icns'));
  put('Contents/MacOS/KeyGlow','#!/bin/sh\ncd "$(dirname "$0")/../Resources/app" || exit 1\nexec ./node desktop/main.js "$@"\n');
  put('Contents/Info.plist','<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>'+
    '<key>CFBundleName</key><string>KeyGlow RGB</string><key>CFBundlePackageType</key><string>APPL</string>'+
    '<key>CFBundleIdentifier</key><string>local.keyglow.panel</string><key>CFBundleExecutable</key><string>KeyGlow</string>'+
    '<key>CFBundleIconFile</key><string>AppIcon</string><key>CFBundleShortVersionString</key><string>2.0.0</string>'+
    '<key>CFBundleVersion</key><string>2</string><key>LSUIElement</key><true/></dict></plist>\n');
} else {
  put('KeyGlow RGB','#!/bin/sh\ncd "$(dirname "$0")/app" || exit 1\nexec ./node desktop/main.js "$@"\n');
}
console.log(pkg);
