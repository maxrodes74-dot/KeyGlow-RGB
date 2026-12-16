'use strict';
// A zone is one of the keyboard's two effect lists. A light always belongs
// to exactly one list, so erasing moves it to the other one.
const ZoneTools=(()=>{
  const copy=value=>structuredClone(value);
  const equal=(a,b)=>JSON.stringify(a)===JSON.stringify(b);
  function step(effect,color,speed,seconds=5) {
    const time=Math.round(seconds*1000);
    return [effect,...color,speed,time&255,(time>>>8)&255,(time>>>16)&255,0];
  }
  const layer=(...args)=>[...step(...args),...Array(32).fill(0)];
  function duration(item){
    return (item[4]+256*item[5]+65536*item[6]+16777216*item[7])/1000;
  }
  function steps(list){
    const out=[];
    for(let i=0;i<40 && list[i];i+=8)out.push(list.slice(i,i+8));
    return out;
  }
  function isSplit(s){
    return s.mode===24&&!s.look&&(
      s.layers.some(l=>l[8]!==0)||
      s.regions.some(Boolean)&&(s.layers[0][0]!==23||s.layers[1][0]<18||s.layers[1][0]>22)
    );
  }
  function seed(s){
    const value=copy(s),look=s.look;
    delete value.look;
    value.mode=24;
    // Retain existing paint, dark keys, zone assignments and sequences.
    if(isSplit(s)||(s.mode===24&&s.regions.some(Boolean)&&look?.base!==0))return value;
    if(!look&&s.mode===24&&s.layers[0][0]!==23)return value;
    const base=look?.base??s.mode;
    let effect=base||18,color=look?.tint??s.color,speed=s.speed;
    if(base===24||base===23||base===5&&look&&!look.drift) {
      effect=23;
      color=[0,255];
    }else if(base===2&&look){
      speed=Math.round(262.144/(9-look.pace*.075));
    }else if(!base){
      effect=[18,19,20,21,22].includes(s.mode)?s.mode:18;
      color=look?.ink??s.color;
      if(!s.mode)speed=255;
    }
    let accent=look?.palette==='fixed'&&look.press!=='none'?look.ink:[7,245];
    if(equal(accent,color))accent=color[1]<40?[145,255]:[0,0];
    value.regions.fill(0);
    value.layers=[layer(effect,color,speed),layer(1,accent,120)];
    if(effect!==23)value.type=0;
    return value;
  }
  class Editor {
    constructor(source){
      this.source=copy(source);
      this.value=seed(source);
      this.initial=copy(this.value);
      this.saved=copy(this.value);
      this.side=1;
      this.slots=[0,0];
      this.erasing=false;
      this.undo=[];this.redo=[];
      this.stroke=null;
    }
    get dirty(){return !equal(this.saved,this.value)}
    get slot(){return this.slots[this.side]}
    set slot(i){this.slots[this.side]=i}
    get list(){return steps(this.value.layers[this.side])}
    snapshot(){return {value:copy(this.value),side:this.side,slots:this.slots.slice()}}
    record(before){
      if(equal(before.value,this.value))return false;
      this.undo.push(before);
      if(this.undo.length>60)this.undo.shift();
      this.redo.length=0;
      return true;
    }
    edit(fn){
      const before=this.snapshot();
      fn(this.value);
      return this.record(before);
    }
    moveHistory(forward){
      const [from,to]=forward?[this.redo,this.undo]:[this.undo,this.redo];
      if(!from.length||this.stroke)return false;
      to.push(this.snapshot());
      Object.assign(this,from.pop());
      return true;
    }
    reset(){return this.edit(()=>{this.value=copy(this.saved);this.slots=[0,0]})}
    accept(){
      this.saved=copy(this.value);
      this.undo.length=this.redo.length=0;
    }
    destination(led,erase=false){
      return erase||this.erasing||this.value.regions[led]===this.side?1-this.side:this.side;
    }
    start(led,erase=false){
      this.stroke={before:this.snapshot(),to:this.destination(led,erase)};
      return this.visit(led);
    }
    visit(led){
      if(!this.stroke||this.value.regions[led]===this.stroke.to)return false;
      this.value.regions[led]=this.stroke.to;
      return true;
    }
    finish(cancel=false){
      if(!this.stroke)return false;
      const {before}=this.stroke;
      this.stroke=null;
      if(cancel){Object.assign(this,before);return false}
      return this.record(before);
    }
    group(leds,remove=false){
      return this.edit(v=>{for(const i of leds)v.regions[i]=remove?1-this.side:this.side});
    }
    swap(){return this.edit(v=>v.regions=v.regions.map(x=>1-x))}
    replace(list,slot=this.slot){
      if(!list.length||list.length>5)return false;
      return this.edit(v=>{
        v.layers[this.side]=list.flat().concat(Array(40-list.length*8).fill(0));
        this.slot=Math.min(slot,list.length-1);
      });
    }
    // An empty accent is valid. Put back the exact original look when
    // possible, including its press overlay, or use the remaining zone.
    picture(level){
      const value=copy(this.value);
      value.level=level;
      const sole=value.regions[0];
      if(!value.regions.every(r=>r===sole))return value;
      if(!sole&&!this.initial.regions.some(Boolean)&&equal(value.layers[0],this.initial.layers[0]))
        return {...copy(this.source),level};
      if(sole)value.layers.reverse();
      value.regions.fill(0);
      const [effect,h,s,speed]=value.layers[0];
      if(effect!==23&&!value.layers[0][8]){
        value.mode=effect;value.speed=speed;value.color=[h,s];
      }
      return value;
    }
  }
  // Interpolate fast pointer movements in screen coordinates. Avoid
  // connecting the endpoints of separate trips outside the keyboard.
  function trace(from,to,spacing,visit){
    const n=from?Math.max(1,Math.ceil(Math.hypot(to.x-from.x,to.y-from.y)/spacing)):1;
    if(from)for(let i=1;i<n;i++)visit(from.x+(to.x-from.x)*i/n,from.y+(to.y-from.y)*i/n);
    visit(to.x,to.y);
  }
  return {Editor,isSplit,steps,step,layer,duration,trace};
})();
if(typeof module!=='undefined')module.exports=ZoneTools;
