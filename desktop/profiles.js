'use strict';
const fs=require('node:fs');
const path=require('node:path');
const {configDir}=require('./network');
const {randomUUID}=require('node:crypto');
const {isDeepStrictEqual:equal}=require('node:util');
const board=require('./keyboard');
const history=new Map();

function lighting({pid,mode,level,speed,type,color,colors,regions,layers,look}) {
  const value={pid,mode,level,speed,type,color,colors,regions,layers};
  if(look)value.look=require('./public/layers').check(look);
  return value;
}
function check(value,model) {
  const byte=n=>Number.isInteger(n) && n>=0 && n<=255;
  const bytes=(arr,size)=>Array.isArray(arr) && arr.length===size && arr.every(byte);
  const validLayer=layer=>{
    if(!bytes(layer,40))return false;
    for(let pos=0;pos<40;pos+=8) {
      const effect=layer[pos];
      const duration=Buffer.from(layer).readUInt32LE(pos+4);
      if(effect>23 || (effect && (duration<100 || duration>3600000)))return false;
    }
    return layer[0]>0;
  };
  if(!value || value.pid!==model.pid || !byte(value.mode) || value.mode>24 ||
     !byte(value.level) || !byte(value.speed) || ![0,1].includes(value.type) ||
     !bytes(value.color,2) || !bytes(value.colors,model.count*3) ||
     !bytes(value.regions,model.count) || !value.regions.every(v=>v<2) ||
     !Array.isArray(value.layers) || value.layers.length!==2 || !value.layers.every(validLayer))
    throw Error('This lighting profile is invalid or belongs to a different keyboard.');
  const checked=lighting(value);
  if(checked.look){
    const {resting}=require('./live');
    const keys=checked.regions.map((r,i)=>r?null:checked.colors.slice(i*3,i*3+2));
    return resting(model,checked,checked.look,keys);
  }
  return checked;
}
function metadata(id) {
  const file=path.join(configDir,'profiles-'+id+'.json');
  if(!history.has(id))history.set(id,{undo:[],redo:[]});
  const h=history.get(id);
  const profiles=fs.existsSync(file)?JSON.parse(fs.readFileSync(file,'utf8')):[];
  const write=()=>{
    fs.mkdirSync(configDir,{recursive:true,mode:0o700});
    const tmp=file+'.'+randomUUID();
    fs.writeFileSync(tmp,JSON.stringify(profiles),{mode:0o600});
    fs.renameSync(tmp,file);
  };
  return {h,profiles,write};
}
function info({h,profiles}) {
  return {profiles:profiles.map(p=>({id:p.id,name:p.name,time:p.time})),undo:!!h.undo.length,redo:!!h.redo.length};
}
function record(h,before,after) {
  if(equal(lighting(before),lighting(after)))return;
  h.undo.push(lighting(before));
  if(h.undo.length>40)h.undo.shift();
  h.redo=[];
}
function run(b,cmd,data,before) {
  const {h,profiles,write}=data;
  const profile=profiles.find(p=>p.id===cmd.id);
  const {action}=cmd;
  if(cmd.pid!==b.model.pid)throw Error('Refresh and try again.');
  if(action==='schedule') {
    if(!profile || typeof cmd.time!=='string' || (cmd.time && !/^([01]\d|2[0-3]):[0-5]\d$/.test(cmd.time)))
      throw Error('Choose a valid time for this profile.');
    if(cmd.time && profiles.some(p=>p.id!==cmd.id && p.time===cmd.time))
      throw Error('Another profile already starts at that time.');
    profile.time=cmd.time || undefined;
    write();return before;
  }
  if(action==='store' || action==='import') {
    const name=typeof cmd.name==='string'?cmd.name.trim():'';
    if (!name || name.length>48 || /[\x00-\x1f]/.test(name))throw Error('Use a profile name of 1 to 48 characters.');
    if(profiles.some(p=>p.name.toLowerCase()===name.toLowerCase()))throw Error('A profile with that name already exists.');
    if(profiles.length>=100)throw Error('The profile library is full.');
    profiles.push({id:randomUUID(),name,value:check(action==='store'?before:cmd.value,b.model)});
    write();return before;
  }
  if(action==='remove') {
    if(!profile)throw Error('The profile has already been removed.');
    profiles.splice(profiles.indexOf(profile),1);write();return before;
  }
  const back=action==='undo',forward=action==='redo';
  const stack=back?h.undo:h.redo;
  const value=check(back || forward?stack.at(-1):action==='load'?profile?.value:cmd.value,b.model);
  try {
    board.restore(b,value);
    const after=board.read(b);
    if(value.look)after.look=value.look;
    const actual=lighting(after);
    if(Math.abs(actual.level-value.level)<=3)actual.level=value.level;
    // In mixed mode the firmware mirrors the active slot into the global controls.
    // Check both effect lists below, ignoring only those two transient fields.
    if(value.mode===24){actual.speed=value.speed;actual.color=value.color}
    if(!equal(actual,value))throw Error('The keyboard could not reproduce this profile.');
    if(back || forward) {
      stack.pop();
      (back?h.redo:h.undo).push(lighting(before));
    } else record(h,before,after);
    return after;
  } catch(error) {
    try {board.restore(b,before)} catch {throw Error('Connection interrupted. Refresh and check your keyboard.')}
    throw error;
  }
}
module.exports={lighting,check,metadata,info,record,run};
