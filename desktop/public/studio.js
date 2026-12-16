'use strict';
let picking=false;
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
$('pick').onclick=()=>{picking=!picking;attr($('pick'),picking);erasing=false;attr($('erase'),false)};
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
const {step,layer,duration}=ZoneTools;
const zoneSessions=new Map();
let zoneEditor,zoneVisible=false,zoneKeyId='',lastResponse,liveUndo=false,liveRedo=false;
const zoneName=i=>i?'B':'A';
const zoneView=()=>connected&&mode===25&&!zoneOverview;
const zoneChanged=()=>zoneView()&&zoneEditor.dirty;
const zoneEffects=()=>[{id:1,name:'Solid'},{id:2,name:'Breathe'},...group.effects,...presses,{id:23,name:'Painted keys'}];
const zoneLabel=id=>zoneEffects().find(x=>x.id===id)?.name||'Effect';
const useColor=id=>[1,2,3,18,19,20,22].includes(id);

// Keep unfinished work per computer and keyboard. Brightness, idle time,
// library actions and navigation must not replace the layout being edited.
function syncZones(action){
  const key=target+':'+model.pid,changed=zoneKeyId!==key;
  const mixed=mode===25;
  zoneKeyId=key;
  zoneEditor=zoneSessions.get(key);
  if(changed)zoneVisible=zoneEditor?.open??mixed;
  if(action==='zones'){
    zoneEditor.accept();
    zoneVisible=true;
  }else if(['load','scene','undo','redo'].includes(action)){
    zoneVisible=mixed;
    zoneSessions.delete(key);zoneEditor=null;
  }else if(zoneEditor&&!zoneEditor.dirty&&!zoneEditor.redo.length&&
    !['level','idle','save','navigate','store','import','remove','schedule'].includes(action)){
    // A different look or an external change becomes the new starting point.
    const now=lighting(),last=zoneEditor.active;
    if(!last||JSON.stringify({...last,level:now.level})!==JSON.stringify(now)){
      zoneSessions.delete(key);zoneEditor=null;
    }
  }
  if(!zoneEditor){
    zoneEditor=new ZoneTools.Editor(lighting());
    zoneSessions.set(key,zoneEditor);
  }
  zoneEditor.open=zoneVisible;
  zoneEditor.active=lighting();
  zoneOverview=mixed&&!zoneVisible;
  if(zoneVisible)mode=25;
  $('zoneToggle').classList.toggle('edited',zoneEditor.dirty);
  hide('mix',!zoneVisible);hide('resetZones',!zoneVisible);
  $('save').disabled=false;
}
function switchZones(show){
  if(!connected||working||drag)return;
  zoneVisible=show;
  render(lastResponse,false,'navigate');
  window.scrollTo(0,0);
}
function zonePreview(k) {
  const v=zoneOverview?state:zoneEditor.value;
  const side=v.regions[k.led],list=v.layers[side],i=zoneOverview?0:zoneEditor.slots[side]*8;
  const id=list[i];
  if(id===23)return v.colors.slice(k.led*3,k.led*3+2);
  // A press effect only lights up while typing. In particular, don't
  // repaint keys the user erased in Paint when switching views.
  if(id>=18&&id<=22)return null;
  return effectPreview(k,id,list.slice(i+1,i+3));
}
function zoneSwatch(side,item){
  if(useColor(item[0]))return hex(item.slice(1,3));
  if(item[0]===17)return hex([108,255]);
  if(item[0]===23){
    const colors=new Set(model.keys.filter(k=>zoneEditor.value.regions[k.led]===side)
      .map(k=>hex(zoneEditor.value.colors.slice(k.led*3,k.led*3+2))));
    if(colors.size===1)return [...colors][0];
  }
  return 'linear-gradient(125deg,#fe7763,#fce882,#37d6c3,#8274ff)';
}
function zoneCounts(count){
  for(const [id,n] of [['zoneA',model.count-count],['zoneB',count]]){
    $(id).querySelector('small').textContent=n+(n===1?' key':' keys');
  }
}
function zoneInfo(){
  const z=zoneEditor,active=z.side,letter=zoneName(active),other=zoneName(1-active);
  const count=z.value.regions.filter(Boolean).length;
  for(const side of [0,1]){
    const card=$(side?'zoneB':'zoneA');
    const item=z.value.layers[side].slice(8*z.slots[side]);
    card.querySelector('i').style.background=zoneSwatch(side,item);
    card.querySelector('span').textContent=zoneLabel(item[0]);
    attr(card,active===side);
    card.dataset.tip='Edit zone '+zoneName(side);
  }
  zoneCounts(count);
  const subset=selected('zoneGroup');
  $('assign').disabled=subset.every(k=>z.value.regions[k.led]===active);
  $('unassign').disabled=subset.every(k=>z.value.regions[k.led]!==active);
  $('assign').dataset.tip='Add '+$('zoneGroup').value+' to zone '+letter;
  $('unassign').dataset.tip='Remove '+$('zoneGroup').value+' from zone '+letter;
  $('clearZone').disabled=!(active?count:model.count-count);
  $('clearZone').dataset.tip='Clear zone '+letter+' and return its keys to '+other;
  $('zoneEraser').dataset.tip='Erase from '+letter+' to '+other+'. Right-drag also erases.';
  attr($('zonePen'),!z.erasing);attr($('zoneEraser'),z.erasing);
  $('board').classList.toggle('erasing',z.erasing);
  const dirty=z.dirty;
  $('zoneToggle').classList.toggle('edited',dirty);
  $('zoneToggle').dataset.tip=dirty?'Return to your zone draft':'Edit lighting zones';
  $('resetZones').disabled=!dirty;
  $('mix').disabled=!dirty;
  $('save').disabled=dirty;
  const custom=!dirty&&state.look&&(Layers.moving(state.look)||Layers.reacts(state.look));
  $('save').textContent=custom?'Save base to keyboard':'Save to keyboard';
  $('save').title=dirty?'Apply your edits before saving to the keyboard.':
    custom?'Save the base only. Profiles keep the full look.':'Keep these lights after power off';
  syncHistory();
}
function zoneOptions(){
  const z=zoneEditor,list=z.list,item=list[z.slot];
  fillSelect($('zoneEffect'),zoneEffects(),item[0]);
  hide('zoneTint',!useColor(item[0]));
  hide('zoneSpeed',[1,23].includes(item[0]));
  $('zoneHue').value=spectrumPoint(item.slice(1,3));
  $('zoneColor').value=hex(item.slice(1,3));
  $('zoneHex').value=$('zoneColor').value.toUpperCase();
  $('zoneRate').value=item[3];sliderFill($('zoneRate'));
  $('zonePercent').textContent=Math.round(item[3]*100/255)+'%';
  $('seconds').value=duration(item);
  $('slots').replaceChildren(...list.map((part,i)=>{
    const button=document.createElement('button');
    const dot=document.createElement('i');dot.style.background=zoneSwatch(z.side,part);
    button.append(dot,String(i+1));
    const label=zoneLabel(part[0]);
    button.dataset.tip=label+(list.length>1?' · '+duration(part)+' s':'');
    button.setAttribute('aria-label','Step '+(i+1)+' · '+label);
    attr(button,i===z.slot);
    button.onclick=()=>{z.slot=i;refreshZones()};
    return button;
  }));
  $('addSlot').disabled=list.length>=5;
  hide('zoneTime',list.length<=1);hide('dropSlot',list.length<=1);
  zoneInfo();
}
function markZone(el){
  const led=+el.dataset.led,side=zoneOverview?state.regions[led]:zoneEditor.value.regions[led];
  el.classList.toggle('zoneB',side===1);
  if(zoneOverview)return;
  const remove=side===zoneEditor.side;
  const next=zoneName(zoneEditor.destination(led));
  el.setAttribute('aria-pressed',String(remove));
  if(zoneEditor.erasing&&!remove){
    delete el.dataset.mark;
    el.dataset.tip='Already in '+zoneName(side);
    el.setAttribute('aria-label',el.dataset.key+', zone '+zoneName(side));
    return;
  }
  el.dataset.mark=remove?'−':'+';
  el.dataset.tip=remove?'Click or drag to remove from '+zoneName(zoneEditor.side):'Paint '+next+' · Right-drag to erase';
  el.setAttribute('aria-label',el.dataset.key+', zone '+zoneName(side)+'. Move to '+next);
}
function refreshZones(){
  zoneOptions();
  for(const el of $('board').children){
    tint(el,zonePreview(model.keys.find(k=>k.led===+el.dataset.led)));
    markZone(el);
  }
}
function syncHistory(){
  const local=zoneView()&&(zoneEditor.undo.length||zoneEditor.redo.length);
  $('undo').disabled=local?!zoneEditor.undo.length:!liveUndo;
  $('redo').disabled=local?!zoneEditor.redo.length:!liveRedo;
  $('undo').title=local?'Undo zone edit · Ctrl Z':'Undo lighting change';
  $('redo').title=local?'Redo zone edit · Ctrl Shift Z':'Redo lighting change';
}
function historyEdit(forward){
  if(!connected||working||drag)return;
  if(zoneView()&&(zoneEditor.undo.length||zoneEditor.redo.length)){
    if(zoneEditor.moveHistory(forward))refreshZones();
  }else return apply({action:forward?'redo':'undo'});
}
for(const side of [0,1]){
  const button=$(side?'zoneB':'zoneA');
  button.onclick=()=>{zoneEditor.side=side;zoneEditor.erasing=false;refreshZones()};
  button.onpointerenter=()=>{$('board').dataset.highlight=String(side)};
  button.onpointerleave=()=>{delete $('board').dataset.highlight};
}
$('zonePen').onclick=()=>{zoneEditor.erasing=false;refreshZones()};
$('zoneEraser').onclick=()=>{zoneEditor.erasing=!zoneEditor.erasing;refreshZones()};
$('zoneGroup').onchange=zoneInfo;
for(const name of ['assign','unassign','clearZone'])$(name).onclick=()=>{
  const keys=name==='clearZone'?model.keys:selected('zoneGroup');
  zoneEditor.group(keys.map(k=>k.led),name!=='assign');
  refreshZones();
};
$('swap').onclick=()=>{zoneEditor.swap();refreshZones()};
$('resetZones').onclick=()=>{zoneEditor.reset();refreshZones()};
$('addSlot').onclick=()=>{
  const list=zoneEditor.list;
  if(list.length>=5)return;
  list.push(step(10,[0,255],90));
  zoneEditor.replace(list,list.length-1);refreshZones();
};
$('dropSlot').onclick=()=>{
  const list=zoneEditor.list;
  if(list.length<=1)return;
  list.splice(zoneEditor.slot,1);
  zoneEditor.replace(list);refreshZones();
};
function updateStep(data){
  const list=zoneEditor.list;
  Object.assign(list[zoneEditor.slot],data);
  zoneEditor.replace(list);refreshZones();
}
$('zoneEffect').onchange=()=>updateStep({0:set('zoneEffect')});
$('zoneRate').oninput=()=>$('zonePercent').textContent=Math.round(set('zoneRate')*100/255)+'%';
$('zoneRate').onchange=()=>updateStep({3:set('zoneRate')});
$('seconds').onchange=()=>{
  if(!$('seconds').value)return zoneOptions();
  const seconds=Math.min(3600,Math.max(.1,set('seconds')));
  const [id,h,s,speed]=zoneEditor.list[zoneEditor.slot];
  updateStep(step(id,[h,s],speed,seconds));
};
function changeZoneColor(color){
  const [h,s]=hsv(color);updateStep({1:h,2:s});
}
function previewZoneColor(){
  const color=$('zoneColor').value,side=zoneEditor.side;
  $('zoneHex').value=color.toUpperCase();
  $(side?'zoneB':'zoneA').querySelector('i').style.background=color;
  $('slots').children[zoneEditor.slot].querySelector('i').style.background=color;
  if(set('zoneEffect')>=18)return;
  const ink=hsv(color);
  for(const el of $('board').children)if(zoneEditor.value.regions[+el.dataset.led]===side)tint(el,ink);
}
$('zoneHue').oninput=()=>{
  $('zoneColor').value=hex(spectrumColor(set('zoneHue')));
  previewZoneColor();
};
$('zoneColor').oninput=previewZoneColor;
$('zoneHue').onchange=$('zoneColor').onchange=()=>changeZoneColor($('zoneColor').value);
$('zoneHex').onchange=()=>{
  const v=$('zoneHex').value.trim().replace(/^#/,'');
  if(/^[a-f\d]{6}$/i.test(v))changeZoneColor('#'+v);
  else zoneOptions();
};
for(const id of ['zoneHex','seconds'])$(id).onkeydown=e=>{
  if(e.key==='Enter')e.target.blur();
  if(e.key==='Escape'){zoneOptions();e.target.blur()}
};
$('mix').onclick=()=>{
  if(zoneChanged())return apply({action:'scene',value:zoneEditor.picture(state.level)},'zones');
};
function profilePicture(){
  return zoneChanged()?zoneEditor.picture(state.level):lighting();
}

// A stroke takes its intent from the first key and keeps it across gaps,
// revisited keys and rapid movement. Only the completed stroke enters Undo.
const boardView=$('board');
function canDraw(){return connected&&!working&&(zoneView()||category(mode)===24)}
function keyEdit(el,erase=false){
  if(!canDraw()||drag)return;
  if(zoneView()){
    zoneEditor.start(+el.dataset.led,erase);zoneEditor.finish();refreshZones();
  }else{
    const id=el.dataset.led;
    paintKey(el,erase||erasing);
    if(dirty)commit()?.then(()=>boardView.querySelector('[data-led="'+id+'"]')?.focus({preventScroll:true}));
  }
}
function visitKey(el){
  if(!el?.classList.contains('cap')||el.parentElement!==boardView)return;
  const led=+el.dataset.led;
  if(!zoneView()){paintKey(el,drag.erase);return}
  const changed=zoneEditor.stroke?zoneEditor.visit(led):zoneEditor.start(led,drag.erase);
  if(!changed)return;
  tint(el,zonePreview(model.keys.find(k=>k.led===led)));
  markZone(el);
  const count=zoneEditor.value.regions.filter(Boolean).length;
  zoneCounts(count);
}
function moveStroke(e){
  const r=boardView.getBoundingClientRect();
  if(e.clientX<r.left||e.clientX>=r.right||e.clientY<r.top||e.clientY>=r.bottom){
    drag.point=null;return;
  }
  const point={x:e.clientX,y:e.clientY};
  ZoneTools.trace(drag.point,point,Math.max(3,r.width/model.width/4),
    (x,y)=>visitKey(document.elementFromPoint(x,y)));
  drag.point=point;
}
function endStroke(cancel=false){
  if(!drag)return;
  const {pointerId,original}=drag;
  drag=false;boardView.classList.remove('drawing');
  if(boardView.hasPointerCapture(pointerId))boardView.releasePointerCapture(pointerId);
  if(zoneView()){zoneEditor.finish(cancel);refreshZones()}
  else if(cancel){keys=original;dirty=false;draw()}
  else commit();
}
boardView.onpointerdown=e=>{
  if(!canDraw()||drag||!e.isPrimary||![0,2,5].includes(e.button))return;
  e.preventDefault();hideTip();
  if(picking&&e.button===0&&!zoneView()){
    paintKey(e.target,false);return;
  }
  const erase=e.button!==0||(!zoneView()&&erasing);
  drag={pointerId:e.pointerId,erase,original:zoneView()?null:keys.slice(),point:null};
  boardView.setPointerCapture(e.pointerId);
  boardView.classList.add('drawing');
  moveStroke(e);
};
boardView.onpointermove=e=>{
  if(!drag||e.pointerId!==drag.pointerId)return;
  for(const point of e.getCoalescedEvents?.()||[])moveStroke(point);
  moveStroke(e);
};
boardView.onpointerup=e=>{
  if(!drag||e.pointerId!==drag.pointerId)return;
  moveStroke(e);endStroke();
};
boardView.onlostpointercapture=boardView.onpointercancel=e=>{
  if(drag&&e.pointerId===drag.pointerId)endStroke(true);
};
boardView.oncontextmenu=e=>{if(zoneView()||category(mode)===24)e.preventDefault()};
window.addEventListener('blur',()=>endStroke(true));
document.addEventListener('keydown',e=>{
  if(e.key==='Escape') {
    hideTip();
    if(drag){e.preventDefault();endStroke(true)}
    else if(zoneView()&&zoneEditor.erasing&&!document.querySelector('dialog[open]')){
      zoneEditor.erasing=false;refreshZones();
    }
    return;
  }
  if(!connected||working||drag||e.target.parentElement!==boardView)return;
  if(canDraw()&&['Backspace','Delete'].includes(e.key)){e.preventDefault();keyEdit(e.target,true);return}
  if(!['ArrowUp','ArrowDown','ArrowLeft','ArrowRight'].includes(e.key))return;
  e.preventDefault();
  const current=model.keys.find(k=>k.led===+e.target.dataset.led);
  const x=k=>k.x+k.w/2;
  const down=e.key==='ArrowDown',up=e.key==='ArrowUp',right=e.key==='ArrowRight';
  const row=current.row+(down?1:up?-1:0);
  const choices=model.keys.filter(k=>k.row===row&&(up||down||(right?x(k)>x(current):x(k)<x(current))));
  choices.sort((a,b)=>Math.abs(x(a)-x(current))-Math.abs(x(b)-x(current)));
  if(choices[0])boardView.querySelector('[data-led="'+choices[0].led+'"]').focus();
});

// A delayed tip keeps the keyboard clear while drawing. Keyboard focus gets
// the same help, and neither a disabled button nor a tip intercepts a stroke.
let tipTimer,tipTarget;
function hideTip(){
  clearTimeout(tipTimer);
  tipTarget?.removeAttribute('aria-describedby');tipTarget=null;
  hide('tip',true);
}
function showTip(el){
  if(tipTarget===el||drag)return;
  hideTip();
  if(!el)return;
  tipTarget=el;
  tipTimer=setTimeout(()=>{
    if(!el.isConnected||drag||!el.dataset.tip||!el.getClientRects().length)return;
    const tip=$('tip'),box=el.getBoundingClientRect();
    tip.textContent=el.dataset.tip;tip.hidden=false;
    el.setAttribute('aria-describedby','tip');
    tip.style.left=Math.max(8,Math.min(innerWidth-tip.offsetWidth-12,box.left+(box.width-tip.offsetWidth)/2))+'px';
    tip.style.top=(box.top>=tip.offsetHeight+13?box.top-tip.offsetHeight-8:box.bottom+8)+'px';
  },450);
}
document.addEventListener('pointerover',e=>{if(e.pointerType!=='touch')showTip(e.target.closest('[data-tip]'))});
document.addEventListener('pointerout',e=>{if(!e.relatedTarget)hideTip()});
document.addEventListener('pointerdown',hideTip,true);
document.addEventListener('focusin',e=>{if(e.target.matches(':focus-visible'))showTip(e.target.closest('[data-tip]'))});
document.addEventListener('focusout',hideTip);
window.addEventListener('blur',hideTip);
window.addEventListener('scroll',hideTip,true);
window.addEventListener('resize',hideTip);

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
  liveUndo=undo;liveRedo=redo;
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
$('undo').onclick=()=>historyEdit(false);
$('redo').onclick=()=>historyEdit(true);
for(const el of document.querySelectorAll('[data-close]'))el.onclick=()=>el.closest('dialog').close();
$('profileForm').onsubmit=async e=>{
  e.preventDefault();
  const cmd=zoneChanged()?{action:'import',value:profilePicture()}:{action:'store'};
  if(await apply({...cmd,name:$('name').value})) {
    $('profileStatus').textContent='Saved '+$('name').value+'.';$('name').value='';
  }
};
$('export').onclick=()=>{
  const name=$('name').value.trim() || 'KeyGlow RGB';
  const url=URL.createObjectURL(new Blob([JSON.stringify({version:1,name,value:profilePicture()})],{type:'application/json'}));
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
    const el=old.cloneNode(true);el.tabIndex=-1;el.disabled=true;
    for(const a of ['data-mark','data-tip','aria-pressed','aria-describedby'])el.removeAttribute(a);
    el.classList.remove('zoneB');el.setAttribute('aria-label',el.dataset.key);
    tint(el,null);return el;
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
      event.target.matches('input:not([type=range]),textarea') || !(event.ctrlKey || event.metaKey))return;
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
function previewFrame(now) {
  requestAnimationFrame(previewFrame);
  if(!connected || working || document.hidden || document.querySelector('dialog[open]'))return;
  if(!mockHits.length&&(paused||$('motion').hidden))return;
  const t=now/1000*(.04+set('speed')/500);
  if(layered()){showAnimation(now);return}
  const caps=$('board').children;
  model.keys.forEach((k,i)=>{
    const [color,strength]=animated(k,t);
    if(!caps[i])return;
    tint(caps[i],color,strength);
  });
}
requestAnimationFrame(previewFrame);
