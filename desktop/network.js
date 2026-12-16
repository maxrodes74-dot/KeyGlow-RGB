'use strict';
// Sharing is optional. Bind only the local Tailscale IPv4 address, never a LAN address.
// Pin Tailscale machine identities so address reuse cannot silently pair another computer.
const {execFile} = require('node:child_process');
const {promisify} = require('node:util');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const net = require('node:net');
const cli = [
  process.platform === 'win32' && path.join(process.env.ProgramFiles,'Tailscale','tailscale.exe'),
  '/usr/bin/tailscale','/usr/local/bin/tailscale','/opt/homebrew/bin/tailscale',
  '/Applications/Tailscale.app/Contents/MacOS/Tailscale'
].find(p=>p && fs.existsSync(p)) || 'tailscale';
const configDir = process.env.KEYGLOW_CONFIG || path.join(
  process.platform === 'win32' ? process.env.LOCALAPPDATA :
    process.platform === 'darwin' ? path.join(os.homedir(),'Library','Application Support') :
      process.env.XDG_CONFIG_HOME || path.join(os.homedir(),'.config'), 'KeyGlow RGB');
const configFile = path.join(configDir,'peers.json');
const port = Number(process.env.KEYGLOW_PORT || 48731);
const valid = ip => net.isIPv4(ip) && ip.split('.')[0] === '100' && +ip.split('.')[1]>=64 && +ip.split('.')[1]<128;
async function status() {
  const {stdout} = await promisify(execFile)(cli,['status','--json'],{timeout:4000,windowsHide:true,maxBuffer:8e6});
  const {Self,Peer,BackendState} = JSON.parse(stdout);
  if (BackendState !== 'Running') throw Error('Tailscale is offline.');
  return [Self,...Object.values(Peer || {})].map(p=>({
    id:p.ID, name:p.HostName, ip:p.TailscaleIPs.find(valid), os:p.OS, online:p.Online
  }));
}
function save(pins) {
  fs.mkdirSync(configDir,{recursive:true,mode:0o700});
  fs.writeFileSync(configFile,JSON.stringify(pins),{mode:0o600});
}
async function pair(names) {
  if (!names.length) { save([]);return }
  const machines = (await status()).slice(1);
  const pins = names.map(name=>{
    const found = machines.filter(m=>m.ip===name || m.name.toLowerCase()===name.toLowerCase());
    if (found.length!==1 || !found[0].id) throw Error('Unknown or ambiguous Tailscale computer: '+name);
    return found[0].id;
  });
  save([...new Set(pins)]);
}
async function load() {
  if (!fs.existsSync(configFile)) return {};
  const pins=JSON.parse(fs.readFileSync(configFile,'utf8'));
  if (!Array.isArray(pins) || !pins.length) return {};
  const [self,...others]=await status();
  const peers=others.filter(p=>p.id && pins.includes(p.id) && valid(p.ip));
  if (!valid(self.ip)) throw Error('Waiting for the Tailscale interface.');
  return {self,peers};
}
async function verify(ip,peer) {
  if (!peer || !peer.id || ip!==peer.ip || !valid(ip)) return false;
  try {
    const {stdout}=await promisify(execFile)(cli,['whois','--json',ip],{timeout:3000,windowsHide:true});
    return JSON.parse(stdout).Node.StableID===peer.id;
  } catch {return false}
}
async function relay(peer,cmd,self) {
  if (!self?.ip || !await module.exports.verify(peer?.ip,peer)) throw Error('This computer is no longer paired.');
  const url = 'http://'+peer.ip+':'+port;
  let res;
  try {
    res=await fetch(url+'/control',{method:'POST',body:JSON.stringify({target:'here',cmd}),
      headers:{'Content-Type':'application/json','X-KeyGlow':'1',Origin:url},
      signal:AbortSignal.timeout(9000),redirect:'error'});
  } catch { throw Error('Open KeyGlow RGB on '+peer.name+' and check Tailscale.') }
  const reply = await res.json();
  if (!res.ok) throw Error(reply.error || 'Check pairing on '+peer.name+'.');
  return reply;
}
async function options() {
  const pins=fs.existsSync(configFile)?JSON.parse(fs.readFileSync(configFile,'utf8')):[];
  const [self,...others]=await status();
  return {self, peers:others.filter(p=>p.id && valid(p.ip)).map(p=>({...p,paired:pins.includes(p.id)}))};
}
async function choose(ids) {
  if (ids.length) {
    const {peers}=await options();
    if(ids.some(id=>!peers.some(p=>p.id===id))) throw Error('A computer has changed. Reopen the list.');
  }
  save([...new Set(ids)]);
}
module.exports={load,status,verify,relay,pair,valid,port,configDir,options,choose};
