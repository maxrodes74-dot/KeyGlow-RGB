'use strict';
const board=require('./keyboard');
const L=require('./public/layers');
const {configDir}=require('./network');
const fs=require('node:fs'),path=require('node:path');
const {isDeepStrictEqual:same}=require('node:util');

const painted=s=>s.regions.map((dark,i)=>dark?null:s.colors.slice(i*3,i*3+2));
const baseLayer=(mode,ink,speed)=>[mode,...ink,speed,136,19,0,0,...Array(32).fill(0)];
const hue=(h)=>Math.round(h)%256;
function resting(model,before,settings,keys) {
  const s=L.check(settings), result={...before,look:s};
  if(s.base===24 && (!Array.isArray(keys)||keys.length!==model.count||!keys.every(k=>k===null||L.color(k))))
    throw Error('The painted layout does not match this keyboard.');
  if(L.native(s)){
    result.mode=({tap:18,glow:19,cross:20,ripple:s.palette==='fixed'?22:21})[s.press];
    result.speed=['glow','tap'].includes(s.press)?Math.min(255,Math.round(65.28/L.life(s)-1)):
      Math.round((4+s.travel*.22)*3.8-1);
    result.color=s.ink;
  } else if(s.base===0 && s.press==='none'){
    result.mode=0;
  } else if([1,2].includes(s.base)&&s.press==='none'){
    result.mode=1;result.color=s.tint;
  } else {
    const colors=L.frame(s,model,keys,[],0).colors;
    result.mode=24;result.type=0;
    result.layers=[baseLayer(23,[0,255],127),baseLayer(s.dark||18,s.darkInk||s.ink,s.dark?120:255)];
    result.colors=colors.flatMap(c=>c?[hue(c[0]),c[1],255]:[0,0,0]);
    result.regions=colors.map(c=>c?0:1);
  }
  return result;
}

// The LED buffers never leave this loop. Only the unanimated base may reach the panel or a profile.
class Player {
  constructor(b,state,now=performance.now()) {
    this.b=b;this.state=state;this.s=state.look;
    this.paint=painted(state);this.previous=new Set();this.events=[];
    this.start=now;this.last=-Infinity;this.nextHue=0;
    this.colors=state.colors.slice();this.regions=state.regions.slice();
    this.level=state.level;
  }
  press(key,t){
    this.events.push(L.hit(this.s,key,t,this.nextHue++));
    if(this.events.length>24)this.events.shift();
    this.last=-Infinity;
  }
  draw(frame) {
    const {ask,model}=this.b;
    if(this.state.mode===24) {
      const next=this.colors.slice(),regions=[];
      frame.colors.forEach((c,i)=>{
        if(c){next[i*3]=c[0];next[i*3+1]=c[1];next[i*3+2]=255}
        regions.push(c?0:1);
      });
      for(let i=0;i<model.count;i+=9) {
        const end=Math.min(model.count,i+9);
        const part=next.slice(i*3,end*3);
        if(part.some((v,j)=>v!==this.colors[i*3+j]))ask(168,10,i,end-i,...part);
      }
      for(let i=0;i<model.count;i+=28) {
        const part=regions.slice(i,i+28);
        if(part.some((v,j)=>v!==this.regions[i+j]))ask(168,13,i,part.length,...part);
      }
      this.colors=next;this.regions=regions;
    }
    const value=Math.round(frame.level*this.state.level);
    if(this.level!==value){ask(7,3,1,value);this.level=value}
  }
  step(now) {
    const t=(now-this.start)/1000;
    if(L.reacts(this.s)) {
      const down=this.b.pressed();
      for(const k of this.b.model.keys)if(down.has(k.led)&&!this.previous.has(k.led))this.press(k,t);
      this.previous=down;
    } else if(this.b.transport==='2.4 GHz' && now-this.last<23) {
      // As in Sources/KeychronKeyboard.swift, keep the radio responsive between animation frames.
      this.b.ask(8,3,2);
    }
    if(!this.events.length&&!L.moving(this.s))return;
    if(now-this.last<(this.events.length?14:23))return;
    this.last=now;
    this.events=this.events.filter(e=>t-e.t<L.life(this.s));
    this.draw(L.frame(this.s,this.b.model,this.paint,this.events,t));
  }
  settle(){
    this.events.length=0;this.previous.clear();
    const {ask}=this.b;
    if(this.state.mode===24){
      for(let i=0;i<this.b.model.count;i+=9){
        const part=this.state.colors.slice(i*3,(i+9)*3);
        if(part.some((v,j)=>v!==this.colors[i*3+j]))ask(168,10,i,part.length/3,...part);
      }
      for(let i=0;i<this.b.model.count;i+=28){
        const part=this.state.regions.slice(i,i+28);
        if(part.some((v,j)=>v!==this.regions[i+j]))ask(168,13,i,part.length,...part);
      }
    }
    if(this.level!==this.state.level)ask(7,3,1,Math.min(255,this.state.level+1));
  }
}

let player,timer,rest,error='',onChange=()=>{};
function tick(){
  if(!player)return;
  try {
    player.step(performance.now());
    timer=setTimeout(tick,player.b.transport==='2.4 GHz'?1:6);
    timer.unref();
  }catch(e){
    const old=player;player=null;
    try{old.b.close()}catch{}
    error='The keyboard connection paused. Wake the keyboard and refresh.';
    onChange();
  }
}
function stop(){
  clearTimeout(timer);
  const old=player;player=null;
  if(old)try{old.settle()}finally{old.b.close()}
}
function fallback(state) {
  const s=state.look;
  if(!s)return state;
  const v={...state};
  if(L.breath(s)){
    const speed=Math.min(255,Math.round(262.144/L.period(s)));
    if(s.base===2){
      v.mode=2;v.color=s.tint;v.speed=speed;
    }else{
      v.type=1;
      v.layers=[baseLayer(23,[0,255],speed),state.layers[1]];
    }
    v.level=Math.round(state.level*s.high/100);
  }else if(s.base===1){v.mode=1;v.color=s.tint}
  else if(s.base===5&&s.drift){v.mode=5;v.speed=Math.max(1,Math.round(s.drift*2.55))}
  else if(s.base===0&&L.reacts(s)){v.mode=({ripple:22,cross:20,glow:19,sweep:18})[s.press];v.color=s.ink}
  return v;
}
function show(b,state) {
  const s=state.look;
  if(needsPlayer(state)) {
    player=new Player(b,state);
    try{player.step(performance.now())}
    catch(e){player=null;throw e}
    timer=setTimeout(tick,1);timer.unref();
  }
  rest=s?structuredClone(state):null;
  error='';
  return !!player;
}
const needsPlayer=state=>state?.look&&(L.reacts(state.look)||L.moving(state.look));
function matches(physical,v) {
  if(!v||physical.pid!==v.pid||physical.mode!==v.mode)return false;
  if(v.mode===24)return same(physical.layers,v.layers)&&physical.type===v.type&&
    (needsPlayer(v)||same(physical.regions,v.regions)&&same(physical.colors,v.colors));
  return !v.mode||same(physical.color,v.color)&&(v.mode===1||physical.speed===v.speed);
}
// Static lighting can change while another computer has the receiver.
function reconcile(physical){
  if(!player&&!error)rest=matches(physical,rest)?{...physical,look:rest.look}:null;
  return rest||physical;
}
function current(){return rest}
function tryPress(index){
  if(!player||!L.reacts(player.s))return false;
  const k=player.b.model.keys.find(k=>k.led===index);
  if(!k)return false;
  player.press(k,(performance.now()-player.start)/1000);return true;
}
const file=path.join(configDir,'last-look.json');
function remember(state){
  if(!state?.look){if(fs.existsSync(file))fs.unlinkSync(file);return}
  fs.mkdirSync(configDir,{recursive:true,mode:0o700});
  fs.writeFileSync(file,JSON.stringify(state),{mode:0o600});
}
let pendingResume=false;
function resume() {
  pendingResume=false;
  if(player||!fs.existsSync(file))return;
  let b,held=false;
  try{
    b=board.open();
    const saved=JSON.parse(fs.readFileSync(file,'utf8'));
    const checked=require('./profiles').check(saved,b.model);
    const physical=board.read(b);
    if(!matches(physical,checked)&&!matches(physical,fallback(checked))){rest=null;error='';return}
    const state=needsPlayer(checked)?{...physical,...checked}:{...physical,look:checked.look};
    if(needsPlayer(checked))board.restore(b,state);
    held=show(b,state);
  } catch{pendingResume=!b}
  finally{if(b&&!held)b.close()}
}
function quit(){
  stop();
  if(rest?.look && (L.reacts(rest.look)||L.moving(rest.look))){
    let b;
    try{b=board.open();board.restore(b,fallback(rest))}catch{}finally{b?.close()}
  }
}
module.exports={resting,Player,stop,show,current,tryPress,remember,resume,quit,fallback,reconcile,
  retry:()=>{if((pendingResume||error)&&board.devices().length===1)resume()},
  running:()=>!!player,problem:()=>error,notify:fn=>onChange=fn};
