'use strict';
// Shared by the controller and preview. Port of Sources/Studio.swift, including its slider scales.
const Layers=(()=>{
  const wrap=h=>(Math.round(h)%256+256)%256;
  const byte=x=>Number.isInteger(x)&&x>=0&&x<=255;
  const color=v=>Array.isArray(v)&&v.length===2&&v.every(byte);
  const defaults={base:1,tint:[147,255],press:'none',ink:[0,0],palette:'fixed',soft:false,
    size:35,duration:45,travel:45,low:12,high:90,pace:40,drift:0,paintPulse:false};
  function check(input) {
    if(!input || typeof input!=='object')throw Error('Missing lighting settings.');
    const s={};
    for(const key of Object.keys(defaults))s[key]=input[key];
    if(s.base===24){
      s.dark=[18,19,20,21,22].includes(input.dark)?input.dark:18;
      s.darkInk=color(input.darkInk)?input.darkInk:s.ink;
    }
    if(![0,1,2,5,24].includes(s.base)||!color(s.tint)||!color(s.ink)||
      !['none','glow','ripple','sweep','cross','tap'].includes(s.press)||
      !['fixed','random','cycle'].includes(s.palette)||typeof s.soft!=='boolean'||typeof s.paintPulse!=='boolean'||
      !['size','duration','travel','low','high','pace','drift'].every(k=>byte(s[k])&&s[k]<=100)||s.low>s.high)
      throw Error('Check the lighting range and press settings.');
    return s;
  }
  function infer(s) {
    if(s.look)return check(s.look);
    const v={...defaults,tint:s.color};
    if([0,1,2,5,23,24].includes(s.mode))v.base=s.mode===23?24:s.mode;
    if(s.mode===5)v.drift=Math.round(s.speed*100/255);
    if(s.mode===23||s.mode===24)v.paintPulse=!!s.type;
    if(s.mode===2||v.paintPulse) {
      // A firmware breath uses the full brightness range and a period of 262144 / speed ms.
      const speed=s.mode===24?s.layers[0][3]:s.speed;
      v.low=0;v.high=100;
      v.pace=Math.max(0,Math.min(100,Math.round((9-262.144/Math.max(1,speed))/.075)));
    }
    if(s.mode>=18&&s.mode<=22){
      v.base=0;v.ink=s.color;v.tint=[148,255];v.soft=true;
      v.press=['tap','glow','cross','ripple','ripple'][s.mode-18];
      if(s.mode===21)v.palette='random';
      v.travel=Math.round(s.speed*100/255);
    }
    return v;
  }
  const breath=s=>s.base===2 || (s.base===24&&s.paintPulse);
  const period=s=>9-s.pace*.075;
  const life=s=>.35+s.duration*.029;
  const moving=s=>breath(s) || s.base===5&&s.drift>0;
  const native=s=>s.base===0&&(s.press==='tap'||s.soft&&['glow','ripple','cross'].includes(s.press));
  const reacts=s=>s.press!=='none'&&!native(s);
  function scale(s,t) {
    if(!breath(s))return 1;
    return (s.low+(s.high-s.low)*(.5-.5*Math.cos(2*Math.PI*t/period(s))))/100;
  }
  function baseColor(s,key,m,paint,t) {
    switch(s.base){
      case 0:return null;
      case 24:return paint[key.led];
      case 5:return [wrap(256*((key.x+key.w/2)/m.width-(s.drift>0?t*(.04+s.drift*.005):0))),255];
      default:return s.tint;
    }
  }
  function rgb([h,s]) {
    const ch=n=>{const k=(n+6*h/256)%6;return 255-s*Math.max(0,Math.min(k,4-k,1))};
    return [ch(5),ch(3),ch(1)];
  }
  function hs([r,g,b]){
    const v=Math.max(r,g,b),d=v-Math.min(r,g,b);
    const a=!d?0:v===r?(g-b)/d:v===g?2+(b-r)/d:4+(r-g)/d;
    return [wrap(a*256/6),v?Math.round(d*255/v):0];
  }
  function hit(s,k,t,cycle=0) {
    const ink=s.palette==='fixed'?s.ink:[wrap(s.palette==='random'?Math.random()*256:cycle*28.16),255];
    return {x:k.x+k.w/2,y:k.row,spare:Math.max(0,k.w-1)/2,t,rgb:rgb(ink)};
  }
  function addHit(events,event){
    // Leave room for 3.25 s fades even at 20 hits per second, with a
    // fixed ceiling for unusually large bursts of simultaneous input.
    events.push(event);
    if(events.length>96)events.shift();
  }
  function weight(s,k,e,t) {
    const age=t-e.t,fade=Math.max(0,1-age/life(s));
    const dx=Math.abs(k.x+k.w/2-e.x),dy=Math.abs(k.row-e.y),distance=Math.hypot(dx,dy);
    const travel=(4+s.travel*.22)*age;
    let thickness=.35+s.size*.019,offset;
    switch(s.press){
      case 'tap':return distance<.3?fade*fade:0;
      case 'glow':
        if(s.base===0&&!s.soft){
          if(fade*fade<.06)return 0;
          const reach=(.5+s.size*.033)*Math.sqrt(Math.log(fade*fade/.06)/Math.log(1/.06));
          return Math.hypot(Math.max(0,dx-Math.max(0,k.w-1)/2-e.spare),dy)<=reach?fade*fade:0;
        }
        thickness=s.soft&&s.base===0?1:.28+s.size*.026;offset=distance;break;
      case 'ripple':offset=distance-travel;break;
      case 'sweep':offset=dx-travel;break;
      case 'cross':
        if(dy!==0&&dx>k.w/2+e.spare+.1)return 0;
        offset=(dy?dy:dx)-travel;break;
      default:return 0;
    }
    return Math.exp(-offset*offset/(2*thickness*thickness))*fade*fade;
  }
  function frame(s,m,paint,events,t) {
    const colors=Array(m.count).fill(null);
    let level=scale(s,t),peak=0;
    for(const key of m.keys){
      const base=baseColor(s,key,m,paint,t);
      if(!events.length){colors[key.led]=base;continue}
      let total=0,r=0,g=0,b=0;
      for(const e of events){
        const w=weight(s,key,e,t);
        if(w<=.002)continue;
        total+=w;r+=w*e.rgb[0];g+=w*e.rgb[1];b+=w*e.rgb[2];
      }
      if(!total){colors[key.led]=base;continue}
      const cover=Math.min(total,1),bg=base?rgb(base):[0,0,0];
      const mixed=[r,g,b].map((v,i)=>bg[i]*(1-cover)*level+v*cover/total);
      const power=Math.max(...mixed)/255;
      peak=Math.max(power,peak);
      colors[key.led]=base||power>.055?hs(mixed):null;
    }
    if(s.base===0)level=peak;
    return {colors,level};
  }
  return {defaults,check,infer,breath,period,life,moving,native,reacts,scale,baseColor,hit,addHit,frame,color,rgb};
})();
if(typeof module!=='undefined')module.exports=Layers;
