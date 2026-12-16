'use strict';
let zoneDraft=null,slot=0,picking=false;
const set=id=>+$(id).value;
const groups={
  'All keys':()=>true, 'WASD':k=>['w','a','s','d'].includes(k.id),
  'Arrows':k=>['left','right','up','down'].includes(k.id),
  'Letters':k=>/^[a-z]$/.test(k.id),'Number row':k=>/^[0-9]$/.test(k.id),
  'Function keys':k=>/^f\d+$/.test(k.id),'Modifiers':k=>/ctrl|alt|shift|win|^fn/.test(k.id),
  'Navigation':k=>['home','pgdn','pgup','del','end','ins'].includes(k.id),
  'Left half':k=>k.x+k.w/2<model.width/2,'Right half':k=>k.x+k.w/2>=model.width/2,
  'Outer keys':k=>k.row===0 || k.row===model.rows-1 || k.x<.5 || k.x+k.w>model.width-1
};
for(const id of ['zoneGroup','keyGroup'])fillSelect($(id),Object.keys(groups).map(name=>({id:name,name})),id==='keyGroup'?'All keys':'WASD');
function selected(id){return model.keys.filter(groups[$(id).value])}
function transform(k,axis) {
  const x=(k.x+k.w/2-.5)/(model.width-1.5), y=k.row/(model.rows-1);
  return Math.min(1,Math.max(0,[x,y,(x+y)/2,Math.hypot(x-.5,y-.5)*1.5][axis]));
}
function blend(a,b,t){
  const dh=((b[0]-a[0]+384)%256)-128;
  return [Math.round(a[0]+dh*t+256)%256, Math.round(a[1]+(b[1]-a[1])*t)];
}
$('gradient').onclick=()=>{
  const subset=selected('keyGroup'),values=subset.map(k=>transform(k,$('axis').selectedIndex));
  const lo=Math.min(...values),hi=Math.max(...values);
  subset.forEach((k,i)=>keys[k.led]=blend(brush,hsv($('end').value),(values[i]-lo)/(hi-lo||1)));
  dirty=true;commit();
};
$('paintGroup').onclick=()=>{
  for(const k of selected('keyGroup'))keys[k.led]=erasing?null:brush;
  dirty=true;commit();
};
$('pick').onclick=()=>{picking=!picking;attr($('pick'),picking)};
$('hex').onchange=()=>{
  const v=$('hex').value.trim().replace(/^#/,'');
  if(/^[a-f\d]{6}$/i.test(v))changeColor('#'+v);
  else {status('Use six digits, for example #FF8040.',true);$('hex').value=hex(brush)}
};
$('hex').onkeydown=e=>{if(e.key==='Enter')e.target.blur()};
function lighting() {
  const {pid,mode,level,speed,type,color,colors,regions,layers}=state;
  return structuredClone({pid,mode,level,speed,type,color,colors,regions,layers,...(state.look?{look:state.look}:{})});
}
function step(effect,color,speed,seconds=5) {
  const time=1000*seconds;
  return [effect,...color,speed,time&255,(time>>>8)&255,(time>>>16)&255,0];
}
const layer=(...args)=>[...step(...args),...Array(32).fill(0)];
const duration=s=>Math.round((s[4]+256*s[5]+65536*s[6]+16777216*s[7])/1000);
function prepareZones(){
  zoneDraft=lighting();delete zoneDraft.look;slot=0;
  if(mode!==25 && !(state.mode===24 && state.regions.some(Boolean))) {
    const base=state.mode===24?state.layers[0][0]:state.mode || 5;
    zoneDraft.layers=[layer(base,base===23?[0,255]:brush,state.speed),layer(1,[6,245],120)];
    zoneDraft.regions.fill(0);
    for(const k of model.keys.filter(groups.WASD))zoneDraft.regions[k.led]=1;
  }
  zoneDraft.mode=24;
  $('zone').value='1';
}
function zoneSteps(){
  const list=zoneDraft.layers[set('zone')],out=[];
  for(let i=0;i<40 && list[i];i+=8)out.push(list.slice(i,i+8));
  return out;
}
function zoneOptions() {
  const steps=zoneSteps();
  if(!steps.length)return;
  slot=Math.max(0,Math.min(steps.length-1,slot));
  const current=steps[slot];
  const options=[{id:1,name:'Solid'},{id:2,name:'Breathe'},...group.effects,...presses,{id:23,name:'Painted keys'}];
  fillSelect($('zoneEffect'),options,current[0]);
  fillSelect($('slot'),steps.map((s,i)=>({id:i,name:(i+1)+' · '+options.find(x=>x.id===s[0])?.name})),slot);
  $('zoneColor').value=hex(current.slice(1,3));
  $('zoneColor').disabled=![1,2,3,18,19,20,22].includes(current[0]);
  $('zoneRate').value=current[3];$('seconds').value=duration(current);
  sliderFill($('zoneRate'));
  $('addSlot').disabled=steps.length>=5;$('dropSlot').disabled=steps.length<=1;
  zoneSummary();
}
function zoneSummary(){
  const count=zoneDraft.regions.filter(Boolean).length;
  $('zoneText').textContent='A · '+(model.count-count)+' keys     B · '+count+' keys';
  $('mix').disabled=!count || count===model.count;
}
function zonePreview(k) {
  const side=zoneDraft.regions[k.led],layer=zoneDraft.layers[side];
  const i=side===set('zone')?slot*8:0;
  const id=layer[i];
  if(id===23)return zoneDraft.colors.slice(k.led*3,k.led*3+2);
  if([1,2,3,18,19,20,22].includes(id))return layer.slice(i+1,i+3);
  if(id===17)return [108,255];
  return [Math.round(transform(k,id===6?1:0)*240),220];
}
function zoneKey(el){
  const i=+el.dataset.led;
  zoneDraft.regions[i]=set('zone');
  tint(el,zonePreview(model.keys.find(k=>k.led===i)));zoneSummary();
  el.classList.toggle('zoneB',set('zone')===1);
}
function updateZone(steps){
  zoneDraft.layers[set('zone')]=steps.flat().concat(Array(40-steps.length*8).fill(0));
  zoneOptions();draw();
}
$('zone').onchange=()=>{slot=0;zoneOptions();draw()};
$('slot').onchange=()=>{slot=set('slot');zoneOptions();draw()};
$('assign').onclick=()=>{
  for(const k of selected('zoneGroup'))zoneDraft.regions[k.led]=set('zone');
  zoneSummary();draw();
};
$('swap').onclick=()=>{zoneDraft.regions=zoneDraft.regions.map(v=>1-v);zoneSummary();draw()};
$('addSlot').onclick=()=>{const steps=zoneSteps();slot=steps.length;steps.push(step(10,[0,255],90));updateZone(steps)};
$('dropSlot').onclick=()=>{const steps=zoneSteps();steps.splice(slot,1);updateZone(steps)};
for(const id of ['zoneEffect','zoneColor','zoneRate','seconds'])$(id).onchange=()=>{
  const steps=zoneSteps();
  steps[slot]=step(set('zoneEffect'),hsv($('zoneColor').value),set('zoneRate'),Math.min(600,Math.max(1,Math.round(set('seconds')))));
  updateZone(steps);
};
$('mix').onclick=()=>apply({action:'scene',value:zoneDraft});

const presets=[
  ['Solid + Glow',[145,255],[0,0],{base:1,press:'glow'}],
  ['Breathe + Ripple',[183,210],[111,225],{base:2,press:'ripple',low:25,high:80}],
  ['Ocean',[138,255],[182,225],0],
  ['Sunset',[5,230],[216,250],2],
  ['Northern lights',[92,230],[168,250],1],
  ['Violet halo',[215,166],[170,255],3],
  ['Warm white',[26,72],[26,72],0],
  ['WASD',[155,245],[10,255],4],
  ['Night',[18,214],[18,214],5],
  ['Moving accents',[138,250],[8,240],6]
];
function preset(a,b,axis) {
  const value=lighting();
  if(typeof axis==='object'){
    value.look={...Layers.defaults,...axis,tint:a,ink:b};
    return value;
  }
  delete value.look;
  value.mode=24;value.type=0;
  value.layers=[layer(23,[0,255],110),layer(19,b,60)];
  value.regions.fill(0);
  if(axis===5)value.level=33;
  for(const k of model.keys) {
    let color=axis>=4?(groups.WASD(k)||groups.Arrows(k)?b:a):blend(a,b,transform(k,axis));
    value.colors.splice(k.led*3,3,...color,255);
    if(axis===6 && (groups.WASD(k) || groups.Arrows(k)))value.regions[k.led]=1;
  }
  if(axis===6)value.layers[1]=layer(4,b,80);
  return value;
}
for(const [name,a,b,axis] of presets) {
  const button=document.createElement('button');
  const swatch=document.createElement('i');
  swatch.style.background='linear-gradient(120deg,'+hex(a)+','+hex(b)+')';
  button.append(swatch,name);
  button.onclick=()=>{const value=preset(a,b,axis);$('profiles').close();apply({action:'scene',value})};
  $('presets').append(button);
}
function updateProfiles({profiles=[],undo,redo,timeZone}) {
  hide('tools',false);
  $('undo').disabled=!undo;$('redo').disabled=!redo;
  $('savedOn').textContent='Saved on '+(target==='here'?group.here:group.peers.find(p=>p.id===target)?.name)+'. Includes brightness and lighting. Idle timers stay unchanged.';
  hide('timing',!profiles.length);
  $('zoneName').textContent='Use the connected computer’s clock ('+timeZone+'). Keep KeyGlow RGB running and the keyboard connected at that time.';
  fillSelect($('timedProfile'),profiles,profiles.find(p=>p.id===$('timedProfile').value)?.id || profiles[0]?.id);
  $('timedProfile').onchange=()=>$('time').value=profiles.find(p=>p.id===$('timedProfile').value)?.time||'';
  $('timedProfile').onchange();
  $('saved').replaceChildren(...profiles.map(p=>{
    const row=document.createElement('div');row.className='row';
    const use=document.createElement('button');use.textContent=p.name+(p.time?' · '+p.time:'');use.title='Apply '+p.name;
    use.onclick=()=>{$('profiles').close();apply({action:'load',id:p.id})};
    const remove=document.createElement('button');remove.textContent='Remove';
    remove.onclick=async()=>{
      if(remove.textContent!=='Confirm'){remove.textContent='Confirm';return}
      if(await apply({action:'remove',id:p.id}))$('profileStatus').textContent='Removed '+p.name+'.';
    };
    row.append(use,remove);return row;
  }));
}
async function scheduleAt(time){
  if(await apply({action:'schedule',id:$('timedProfile').value,time}))
    $('profileStatus').textContent=time?'This profile will start daily at '+time+'.':'Daily schedule removed.';
}
$('timeSet').onclick=()=>{if($('time').value)scheduleAt($('time').value);else $('profileStatus').textContent='Choose a time first.'};
$('timeClear').onclick=()=>scheduleAt('');
$('library').onclick=()=>{$('profileStatus').textContent='';$('profiles').showModal()};
$('undo').onclick=()=>apply({action:'undo'});
$('redo').onclick=()=>apply({action:'redo'});
for(const el of document.querySelectorAll('[data-close]'))el.onclick=()=>el.closest('dialog').close();
$('profileForm').onsubmit=async e=>{
  e.preventDefault();
  if(await apply({action:'store',name:$('name').value})) {
    $('profileStatus').textContent='Saved '+$('name').value+'.';$('name').value='';
  }
};
$('export').onclick=()=>{
  const name=$('name').value.trim() || 'KeyGlow RGB';
  const url=URL.createObjectURL(new Blob([JSON.stringify({version:1,name,value:lighting()})],{type:'application/json'}));
  const a=document.createElement('a');a.href=url;a.download=name.replace(/[^\w -]/g,'_')+'.json';a.click();
  setTimeout(()=>URL.revokeObjectURL(url),1000);
};
$('import').onclick=()=>$('file').click();
$('file').onchange=async e=>{
  const file=e.target.files[0];e.target.value='';if(!file)return;
  try{
    if(file.size>10000)throw Error();
    const {version,name,value}=JSON.parse(await file.text());
    if(version!==1 || !value)throw Error();
    if(await apply({action:'import',name:$('name').value.trim() || name,value}))$('profileStatus').textContent='Imported. Choose the profile to try it.';
  }catch{$('profileStatus').textContent='Choose a KeyGlow RGB profile file.'}
};
function deviceDialog(title,rows) {
  $('infoTitle').textContent=title;
  $('report').textContent='';
  $('deviceInfo').replaceChildren(...rows.flatMap(([label,value])=>{
    const k=document.createElement('dt'),v=document.createElement('dd');
    k.textContent=label;v.textContent=value;
    return [k,v];
  }));
  $('info').showModal();
}
$('details').onclick=()=>deviceDialog('Device details',[
  ['Keyboard',model.name],['Layout',model.variant],['Connection',state.transport],
  ['Computer',$('host').selectedOptions[0].text],['Lights',model.count],
  ['Brightness',$('pct').textContent],['Lights off after',$('idle').selectedOptions[0].text],
  ['Deep sleep after',Math.round(state.sleep/60)+' min']
]);
const tested=new Set();
function testID(code){
  if(/^Key[A-Z]$/.test(code))return code.slice(3).toLowerCase();
  if(/^Digit\d$/.test(code))return code.slice(5);
  return ({Escape:'esc',Backquote:'grave',Delete:'del',PageUp:'pgup',PageDown:'pgdn',ControlLeft:'lctrl',ControlRight:'rctrl',MetaLeft:'win',AltLeft:'lalt',AltRight:'ralt',ShiftLeft:'lshift',ShiftRight:'rshift',CapsLock:'caps',BracketLeft:'lbracket',BracketRight:'rbracket',Equal:'equals'})[code] || code.toLowerCase().replace('arrow','');
}
function tally(){ $('testCount').textContent=tested.size+' of '+model.keys.filter(k=>k.usage>=0).length+' standard keys seen' }
$('resetTest').onclick=()=>{
  tested.clear();tally();
  const layout=$('testBoard');
  layout.style.aspectRatio=$('board').style.aspectRatio;
  layout.replaceChildren(...Array.from($('board').children,old=>{
    const el=old.cloneNode(true);el.tabIndex=-1;el.disabled=true;tint(el,null);return el;
  }));
};
$('testKeys').onclick=()=>{if(!connected)return status('Connect a keyboard to load its layout.',true);$('tester').showModal()};
$('tester').onclose=()=>{tested.clear();$('testBoard').replaceChildren()};
$('tester').onkeydown=e=>{
  if(e.key==='Tab' && e.shiftKey)return;
  if(e.key==='Escape' && tested.has('esc')){$('tester').close();return}
  e.preventDefault();
  const k=model.keys.find(k=>k.id===testID(e.code));
  if(k && k.usage>=0){tested.add(k.id);tint($('testBoard').querySelector('[data-led="'+k.led+'"]'),[108,200]);tally()}
};
$('testKeys').addEventListener('click',()=>{if(connected)$('resetTest').click()});
async function tuning(action,params={}) {
  $('tuneFields').disabled=true;
  $('tuneStatus').textContent='Reading the keyboard…';
  try {
    const response=await settings(action,undefined,{pid:state.pid,...params});
    const v=response.values;
    if(action!=='inspect')revision=response.revision;
    state.sleep=v.sleep;
    for(const id of ['usb','radio'])fillSelect($(id),[8000,4000,2000,1000,500,250,125].map((hz,i)=>({id:i,name:hz+' Hz'})),v[id]);
    $('press').value=v.press;$('release').value=v.release;
    const times=[15,30,60,90,120,180,240,360,480,720].map(m=>m*60).filter(t=>t>=v.idle);
    if(!times.includes(v.sleep))times.push(v.sleep);
    fillSelect($('sleep'),times.map(t=>({id:t,name:t%3600?t/60+' min':t/3600+' hr'})),v.sleep);
    $('tuneStatus').textContent=action==='inspect'?'Current settings read from the keyboard.':'Settings confirmed by the keyboard.';
    $('tuneFields').disabled=false;
  } catch(e){$('tuneStatus').textContent=e.message;$('tuneFields').disabled=action==='inspect'}
}
$('advanced').onclick=()=>{$('tune').showModal();tuning('inspect')};
$('rates').onclick=()=>tuning('rates',{usb:set('usb'),radio:set('radio')});
$('delay').onclick=()=>{if($('press').value && $('release').value)tuning('delay',{press:set('press'),release:set('release')})};
$('sleepSet').onclick=()=>tuning('sleep',{sleep:set('sleep')});
async function refreshBattery(manual=false) {
  if(manual){
    deviceDialog('Battery',[['Keyboard',model.name],['Connection',state.transport]]);
    $('report').textContent='Checking for a Bluetooth reading…';
    $('battery').setAttribute('aria-expanded','true');
  }
  try {
    const {level}=await settings('battery');
    if(target!=='here'||!connected)return;
    hide('batteryLevel',level===null);
    $('batteryLevel').textContent=level===null?'':level+'%';
    $('batteryLevel').classList.toggle('low',level!==null&&level<20);
    if(manual&&$('infoTitle').textContent==='Battery')$('report').textContent=level===null?'No Bluetooth reading available. The cable and receiver don’t report battery level.':'Last Bluetooth reading · '+level+'%';
  }catch(e){if(manual&&$('infoTitle').textContent==='Battery')$('report').textContent=e.message}
}
$('info').onclose=()=>$('battery').removeAttribute('aria-expanded');
$('battery').onclick=()=>refreshBattery(true);
setInterval(()=>{if(connected&&!document.hidden&&target==='here'&&!group.remote)refreshBattery()},300000);
document.addEventListener('keydown',event=>{
  if(document.querySelector('dialog[open]') || !connected || working ||
      event.target.matches('input,textarea,select') || !(event.ctrlKey || event.metaKey))return;
  if(!['z','y'].includes(event.key.toLowerCase()))return;
  event.preventDefault();
  $(event.shiftKey || event.key.toLowerCase()==='y'?'redo':'undo').click();
});
// Drawing the preview is independent of the controller's hardware timer.
let paused=matchMedia('(prefers-reduced-motion: reduce)').matches;
function motionLabel(){$('motion').textContent=paused?'Play preview':'Pause preview'}
motionLabel();
$('motion').onclick=()=>{paused=!paused;motionLabel()};
function animated(k,t) {
  const x=(k.x+k.w/2)/model.width,y=(k.row+.5)/model.rows;
  const dx=x-.5,dy=(y-.5)*model.rows/model.width,r=Math.hypot(dx,dy);
  const angle=Math.atan2(dy,dx)/(2*Math.PI)+.5;
  const seed=(k.led*73%97)/97;
  const hue=h=>[((h%1)+1)%1*256,240];
  if(mode===3)return [brush,.22+.78*Math.abs(Math.cos((r*1.8-angle+t)*Math.PI))];
  if(mode===17)return [[103,255],Math.max(.07,1-((y-2*t+k.col*.381)%1+1)%1*2)];
  if(mode===16)return [preview(k),1];
  if(mode===14 || mode===15) {
    const phase=(t*.85+seed);
    const bright=mode===15?Math.pow(.5+.5*Math.cos(6.28*phase),4):1;
    return [hue(seed+Math.floor(phase)*.39),Math.max(.08,bright)];
  }
  const field={4:0,5:x,6:-y*.65,7:x+Math.abs(y-.5)*.5,8:-r*2.6,
    9:-Math.hypot(Math.abs(dx)-.25,dy)*4,10:angle,11:r*2-angle,
    12:dx*Math.cos(6.28*t)+dy*Math.sin(6.28*t),13:2*angle};
  return [hue(field[mode]-t),1];
}
setInterval(()=>{
  if(!connected || working || document.hidden || document.querySelector('dialog[open]'))return;
  if(!mockHits.length&&(paused||$('motion').hidden))return;
  const now=performance.now(),t=now/1000*(.04+set('speed')/500);
  if(layered()){showAnimation(now);return}
  const caps=$('board').children;
  model.keys.forEach((k,i)=>{
    const [color,strength]=animated(k,t);
    if(!caps[i])return;
    tint(caps[i],color,strength);
  });
},66);
