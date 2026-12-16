'use strict';
const {models, matches} = require('./models');
const HID = require('node-hid');
const VENDOR = 0x3434, RECEIVER = 0xd028;
const fail = message => {throw Error(message)};

function devices() {
  return HID.devices(VENDOR, 0).filter(d =>
    d.vendorId === VENDOR && d.usagePage === 0xff60 && d.usage === 0x61 &&
    (d.productId === RECEIVER || models.some(m => m.pid === d.productId)));
}

// Only this module constructs reports. No endpoint accepts raw HID bytes.
function permitted(packet) {
  const [a,b,c]=packet;
  if(a===2)return b===3 && c===0 && packet.length===3;
  if (a === 0xa8) return [2,5,6,7,8,9,10,12,13,14,15].includes(b);
  if (a === 0xa7) return [5,6,11,12,13,14].includes(b);
  return b === 3 && (a === 9 || ([7,8].includes(a) && [1,2,3,4].includes(c)));
}
function request(handle, bytes) {
  if (!permitted(bytes) || bytes.length > 32 || !bytes.every(byte)) fail('Invalid lighting request.');
  const packet = Buffer.alloc(33); // Report ID 0 precedes each 32-byte report.
  packet.set(bytes, 1);
  const [a,b,c] = bytes;
  for (let i = 0; i < 3; i++) {
    if (handle.write(packet) < 32) fail('Keyboard disconnected while writing.');
    const end = Date.now() + 350;
    while (Date.now() < end) {
      let response = Array.from(handle.readTimeout(Math.max(1, end - Date.now())));
      if (!response.length) break;
      if (response.length === 33 && response[0] === 0) response.shift();
      if (response.length !== 32 || response[1] !== b) continue;
      if (response[0] === 255) fail('Keyboard does not support this lighting command.');
      if (response[0] !== a || ((a === 7 || a === 8) && response[2] !== c)) continue;
      if ((a === 0xa8 || a === 0xa7) && response[2] !== 0) fail('Keyboard refused the request.');
      return response.slice(3);
    }
  }
  fail('No answer from the keyboard. Wake it with a key, then reconnect.');
}

function identify(pid, ask) {
  const count = ask(0xa8,5)[0];
  const possible = models.filter(m => m.count === count && (pid === RECEIVER || m.pid === pid));
  if (!possible.length) fail('Unexpected light count. No changes sent.');
  const map = Array.from({length: Math.min(...possible.map(m=>m.rows))}, (_,r) => ask(0xa8,6,r,255,255,255));
  const found = possible.find(m => matches(m,map));
  if (!found) fail('The light positions do not match a supported keyboard. Try its cable.');
  return found;
}
// Switch-test replies use a big-endian bit mask in each row.
function switches(model,ask){
  const width=Math.ceil(model.cols/8);
  if(width*model.rows>28)throw Error('Switch positions are unavailable for this layout.');
  const bits=ask(2,3,0),lit=new Set();
  for(const k of model.keys) {
    const index=(k.row+1)*width-1-Math.floor(k.col/8);
    if(bits[index] & (1<<(k.col%8)))lit.add(k.led);
  }
  return lit;
}
function open() {
  const found = devices();
  if (!found.length) fail('Connect the Keychron cable or 2.4 GHz receiver and wake the keyboard.');
  if (found.length > 1) fail('Unplug the extra Keychron receiver or cable to select one keyboard.');
  const device = found[0];
  let handle;
  try { handle = process.platform==='darwin' ? new HID.HID(device.path,{nonExclusive:true}) : new HID.HID(device.path); } catch {
    fail(process.platform==='linux' ? 'No USB access. Check the Keychron hidraw permissions.' :
      'Cannot open the Keychron. Close any other keyboard editor and retry.');
  }
  const ask = (...args) => request(handle,args);
  try {
    const model = identify(device.productId, ask);
    // Keychron's switch-test report contains physical switches, independent of the OS layout.
    // This is consumed only by the local renderer while a reaction is selected.
    const pressed=()=>switches(model,ask);
    return {model, ask, pressed, transport:device.productId === RECEIVER ? '2.4 GHz' : 'USB', close:()=>handle.close()};
  } catch(e) {handle.close();throw e}
}
const byte = n => Number.isInteger(n) && n >= 0 && n <= 255;
const u16 = n => [n & 255, n >> 8];
const parts = (n,size,fn) => {
  const out=[];
  for (let i=0;i<n;i+=size) out.push(...fn(i,Math.min(n-i,size)));
  return out;
};
function timers(ask) {
  const [a,b,c,d] = ask(0xa7,11);
  return {idle:a+b*256, sleep:c+d*256};
}
function read(board) {
  const {model,ask,transport} = board;
  const n = model.count;
  const get = id => ask(8,3,id);
  const level = get(1)[0], mode = get(2)[0], speed = get(3)[0], color = get(4).slice(0,2);
  const type = ask(0xa8,7)[0];
  const colors = parts(n,9,(i,k)=>ask(0xa8,9,i,k).slice(0,k*3));
  const regions = parts(n,28,(i,k)=>ask(0xa8,12,i,k).slice(0,k));
  const layers = [0,1].map(layer => parts(5,3,(i,k)=>ask(0xa8,14,layer,i,k).slice(0,8*k)));
  return {pid:model.pid,transport,level,mode,speed,color,type,colors,regions,layers,...timers(ask)};
}
function setPicture({ask,model}, {type,colors,regions,layers}) {
  ask(0xa8,8,type);
  for (let r=0;r<2;r++) {
    parts(5,3,(i,k)=>ask(0xa8,15,r,i,k,...layers[r].slice(i*8,(i+k)*8)));
  }
  parts(model.count,9,(i,k)=>ask(0xa8,10,i,k,...colors.slice(i*3,(i+k)*3)));
  parts(model.count,28,(i,k)=>ask(0xa8,13,i,k,...regions.slice(i,i+k)));
}
const solidLayer = (effect, [h,s], speed) => [effect,h,s,speed,136,19,0,0,...Array(32).fill(0)];
function validColor(s) {return Array.isArray(s) && s.length === 2 && s.every(byte)}
function validate(cmd,model) {
  if (cmd.pid !== model.pid) fail('Keyboard changed. Refresh before editing.');
  switch (cmd.action) {
    case 'level': if (byte(cmd.value)) return; break;
    case 'idle': if (Number.isInteger(cmd.value) && cmd.value >= 60 && cmd.value<=3600) return; break;
    case 'effect':
      if (byte(cmd.mode) && cmd.mode<=22 && validColor(cmd.color) && byte(cmd.speed)) return;
      break;
    case 'paint':
      if (Array.isArray(cmd.keys) && cmd.keys.length === model.count && cmd.keys.every(k=>k===null || validColor(k)) &&
        [18,19,20,21,22].includes(cmd.dark) && validColor(cmd.color) && byte(cmd.speed) && typeof cmd.breathe==='boolean') return;
      break;
    case 'save': return;
  }
  fail('Invalid setting.');
}
function change(board,cmd) {
  const {ask,model} = board;
  validate(cmd,model);
  switch (cmd.action) {
    case 'level':
      if (ask(8,3,2)[0]===0) fail('Choose a lighting effect before adjusting brightness.');
      ask(7,3,1,cmd.value);
      break;
    case 'idle': {
      const {sleep} = timers(ask);
      ask(0xa7,12,...u16(cmd.value),...u16(Math.max(sleep,cmd.value)));
      break;
    }
    case 'effect':
      ask(7,3,2,cmd.mode);
      if (cmd.mode) {
        if ([1,2,3,18,19,20,22].includes(cmd.mode)) ask(7,3,4,...cmd.color);
        ask(7,3,3,cmd.speed);
      }
      break;
    case 'paint':
      setPicture(board,{
        type:Number(cmd.breathe),
        colors:cmd.keys.flatMap(k=>k ? [...k,255] : [0,0,0]),
        regions:cmd.keys.map(k=>k ? 0 : 1),
        layers:[solidLayer(23,[0,255],cmd.speed),solidLayer(cmd.dark,cmd.color,cmd.speed)]
      });
      ask(7,3,2,24);
      break;
    case 'save':
      ask(0xa8,2);
      ask(9,3);
      break;
  }
}
// A full lighting state, read locally or validated by profiles.check before applying.
function restore(board,s) {
  if (s.pid!==board.model.pid) fail('Keyboard changed.');
  const {ask}=board;
  setPicture(board,s);
  ask(7,3,2,s.mode || 1);
  if(s.mode!==24){
    ask(7,3,4,...s.color);
    ask(7,3,3,s.speed);
  }
  if (ask(8,3,1)[0]!==s.level) {
    for(const delta of [1,2,0,3,-1]) {
      ask(7,3,1, Math.min(255,Math.max(0,s.level+delta)));
      if(ask(8,3,1)[0]===s.level) break;
    }
  }
  if (!s.mode) ask(7,3,2,0);
}
// Kept outside change(): only the host's local settings panel may use this path.
function tuning(b,cmd) {
  const {ask,model}=b;
  if(model.pid!==cmd.pid || model.pid!==0x1210)fail('These settings require a local Q1 Ultra 8K ANSI.');
  function get(){
    const rate=ask(0xa7,13), delay=ask(0xa7,5);
    const ok=i=>rate[i]===64 && rate[i+1]===31 && rate[i+2]===127 && rate[i+3]<=6 && rate[i+4]===0;
    if(!ok(0) || !ok(5) || delay[0]!==1)fail('This firmware reports a different settings format.');
    return {usb:rate[3],radio:rate[8],press:delay[1],release:delay[2],...timers(ask)};
  }
  const before=get();
  if(cmd.action==='inspect')return before;
  const {usb,radio,press,release,sleep}=cmd;
  const valid=(v,min,max)=>Number.isInteger(v) && v>=min && v<=max;
  const group=cmd.action;
  if(group==='rates' && valid(usb,0,6) && valid(radio,0,6)){
    if(usb===before.usb && radio===before.radio)return before;
    ask(0xa7,14,usb,radio,6);
  } else if(group==='delay' && valid(press,0,50) && valid(release,1,50)) {
    if(press===before.press && release===before.release)return before;
    ask(0xa7,6,press,release);
  } else if(group==='sleep' && valid(sleep,Math.max(60,before.idle),43200)){
    if(sleep===before.sleep)return before;
    ask(0xa7,12,...u16(before.idle),...u16(sleep));
  } else fail('Check the selected values. Deep sleep must follow lights out.');
  const result=get();
  const fields={rates:['usb','radio'],delay:['press','release'],sleep:['sleep']}[group];
  if(fields.some(k=>result[k]!==cmd[k]))fail('The keyboard did not confirm these settings.');
  return result;
}
module.exports = {devices, open, read, change, restore, validate, permitted, identify, tuning, switches};
