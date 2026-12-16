'use strict';
// Read only battery readings the operating system already has. Do not initiate pairing.
const {promisify}=require('node:util');
const exec=promisify(require('node:child_process').execFile);
const path=require('node:path');
async function output(command,args) {
  return (await exec(command,args,{windowsHide:true,timeout:7500,maxBuffer:2e6})).stdout;
}
async function readBattery() {
  try {
    let number;
    if(process.platform==='win32') {
      const script="Get-PnpDevice -PresentOnly -Class Bluetooth -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -like '*Keychron*' } | Get-PnpDeviceProperty -KeyName '{104EA319-6EE2-4701-BD47-8DDBF425BBE5} 2' -ErrorAction SilentlyContinue | Where-Object { $_.Type -eq 'Byte' } | Select-Object -First 1 -ExpandProperty Data";
      const shell=path.join(process.env.SystemRoot,'System32/WindowsPowerShell/v1.0/powershell.exe');
      number=(await output(shell,['-NoProfile','-NonInteractive','-Command',script])).trim();
    } else if(process.platform==='linux') {
      const blocks=(await output('/usr/bin/upower',['-d'])).split(/^Device:/m);
      number=blocks.find(block=>/keychron/i.test(block))?.match(/percentage:\s+(\d+)%/)?.[1];
    } else if(process.platform==='darwin') {
      const devices=(await output('/usr/sbin/ioreg',['-r','-c','IOHIDDevice','-l','-d','1'])).split(/\+-o /);
      number=devices.find(d=>/keychron/i.test(d) && /"BatteryPercent"/.test(d))?.match(/"BatteryPercent"\s*=\s*(\d+)/)?.[1];
    }
    if(/^\d{1,3}$/.test(number) && +number<=100)return +number;
  } catch {}
  return null;
}
let result,checked=0;
function battery(){
  if(!result||Date.now()-checked>15000){checked=Date.now();result=readBattery()}
  return result;
}
module.exports={battery};
