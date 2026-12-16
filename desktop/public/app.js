'use strict';
const $=id=>document.getElementById(id);
const hide=(id,value)=>$(id).hidden=Boolean(value);
const labels={esc:'esc',grave:'\u0060',minus:'−',equals:'=',backspace:'⌫',tab:'tab',lbracket:'[',rbracket:']',
  backslash:'\\',caps:'caps',semicolon:';',quote:"'",enter:'↵',lshift:'⇧',rshift:'⇧',comma:',',period:'.',slash:'/',
  lctrl:'ctrl',rctrl:'ctrl',win:'win',rwin:'win',lalt:'alt',ralt:'alt',fn:'fn',space:'',up:'↑',down:'↓',left:'←',
  right:'→',del:'del',ins:'ins',home:'hm',end:'end',pgup:'pgUp',pgdn:'pgDn',knob:'◉'};
const presses=[{id:18,name:'Tap'},{id:19,name:'Glow'},{id:20,name:'Cross'},{id:21,name:'Rainbow ripple'},{id:22,name:'Ripple'}];
const swatches=['#ff304f','#ff8000','#ffdb00','#60ff00','#00ef83','#00e3ff','#1681ff','#733bff','#ff25e2','#ffffff'];
const attr=(el,on)=>el.setAttribute('aria-pressed',String(on));
function sliderFill(el){
  const min=Number(el.min)||0,max=Number(el.max)||100;
  el.style.setProperty('--value',100*(Number(el.value)-min)/(max-min)+'%');
}
document.addEventListener('input',event=>{
  if(event.target.type==='range')sliderFill(event.target);
});
let group,model,state,mode,keys=[],brush=[148,255],erasing=false,drag=false,working=false,connected=false;
let target='here',pending=0,dirty=false,refreshAfter=0;
let revision,checking=false,statusTimeout,zoneOverview=false;
function status(text,error=false) {
  clearTimeout(statusTimeout);
  $('message').textContent=text;
  $('message').classList.toggle('error',error);
  if(text&&!error)statusTimeout=setTimeout(()=>{$('message').textContent=''},2800);
}
function hex([h,s]) {
  const f=n=>{const k=(n+h*6/256)%6;return Math.round(255-s*Math.max(0,Math.min(k,4-k,1))).toString(16).padStart(2,'0')};
  return '#'+f(5)+f(3)+f(1);
}
function hsv(str) {
  const [r,g,b]=str.slice(1).match(/../g).map(c=>parseInt(c,16));
  const v=Math.max(r,g,b), d=v-Math.min(r,g,b);
  const angle=!d?0:v===r?(g-b)/d:v===g?2+(b-r)/d:4+(r-g)/d;
  return [(Math.round(angle*256/6)+256)%256,v?Math.round(d/v*255):0];
}
const same=(a,b)=>a && b && a[0]===b[0] && a[1]===b[1];
function fillSelect(el,items,selected) {
  el.replaceChildren(...items.map(({id,name})=>new Option(name,id)));
  el.value=String(selected);
}
function updateBusy(on) {
  working=on;
  $('controls').disabled=on || !connected;
  $('host').disabled=on;
  $('refresh').disabled=on;
  $('tools').inert=on;
  $('editors').inert=on||!connected;
  for(const id of ['details','advanced','testKeys','battery'])$(id).disabled=on||!connected;
}
async function send(cmd,where=target) {
  const response=await fetch('/control',{method:'POST',body:JSON.stringify({target:where,cmd}),
    headers:{'Content-Type':'application/json','X-KeyGlow':'1'},signal:AbortSignal.timeout(12500)});
  const value=await response.json();
  if (!response.ok) throw Error(value.error || 'No response.');
  return value;
}
async function hosts() {
  group=await (await fetch('/hosts')).json();
  hide('settings',group.remote);
  const options=[{id:'here',name:group.here},
    ...group.peers.map(p=>({id:p.id,name:p.name+(p.online?'':' · Offline')}))];
  if(!options.some(p=>p.id===target)) target='here';
  fillSelect($('host'),options,target);
  $('scope').textContent=group.sharing || (group.remote || target!=='here'?'Via Tailscale':group.peers.length?'Tailscale sharing on':'Local control');
}
async function connect(auto=false) {
  if(working)return;
  const seq=++pending;
  connected=false;updateBusy(true);
  try {
    await hosts();
    const targets=[target,...(auto?group.peers.filter(p=>p.online && p.id!==target).map(p=>p.id):[])];
    let result,err;
    for(const id of targets) {
      try {result=await send({action:'read'},id);target=id;break} catch(e) {err??=e}
    }
    if (!result) throw err;
    if(seq!==pending)return;
    $('host').value=target;
    $('host').title=target==='here'&&!group.remote?'This computer · '+group.here:'Computer with the keyboard';
    if(target!=='here')$('scope').textContent='Via Tailscale';
    connected=true;
    render(result,true);
    hide('battery',group.remote || target!=='here');
    hide('batteryLevel',true);
    if(!group.remote&&target==='here')refreshBattery();
    status('');
  } catch(e) {
    status(e.message,true);
    $('device').textContent='Keyboard unavailable';
    $('link').textContent='';
    hide('tools',true);
    hide('battery',true);
    hide('advanced',true);
    $('board').replaceChildren();hide('empty',false);document.querySelector('.plate').hidden=true;
    hide('controls',true);
  } finally {updateBusy(false)}
}
async function apply(cmd) {
  if(!connected || working)return;
  updateBusy(true);
  const save=cmd.action==='save';
  status(save?'Saving to the keyboard…':'');
  try {
    const result=await send({...cmd,pid:state.pid,revision});
    render(result,['load','undo','redo','scene'].includes(cmd.action));
    const messages={save:'Saved to keyboard.',idle:'Idle timer updated.',undo:'Undone',redo:'Redone'};
    const custom=state.look&&(Layers.reacts(state.look)||Layers.moving(state.look));
    if(custom)messages.save='Base saved to keyboard. Save the full look in Profiles.';
    status(messages[cmd.action] || '');
    return true;
  } catch(e) {status(e.message+' Refresh to read the current settings.',true);$('profileStatus').textContent=e.message;return false}
  finally {updateBusy(false);refreshAfter=Date.now()+3000}
}
function category(id) {
  if(id===5 && nativeWave)return 10;
  if(id===23 || id===24)return 24;
  if(id>=18 && id<=22)return 19;
  if(id>=3 && id<=17 && id!==5)return 10;
  return id;
}
function render(response,reset) {
  ({model,state}=response);
  revision=response.revision;
  updateProfiles(response);
  hide('advanced',group.remote || target!=='here' || state.pid!==0x1210);
  zoneDraft=null;picking=false;attr($('pick'),false);
  document.querySelector('.plate').hidden=false;hide('empty',true);hide('controls',false);
  $('device').textContent=model.name;
  $('link').textContent=model.variant+'  ·  '+state.transport;
  mode=state.mode;
  keys=Array.from({length:model.count},(_,i)=>mode===24 && state.regions[i]===1 ? null : state.colors.slice(3*i,3*i+2));
  if(mode===24 && state.layers[0][0]!==23 && !state.regions.some(Boolean)) mode=state.layers[0][0];
  if(state.mode===24 && ((state.regions.some(Boolean) && (state.layers[0][0]!==23 || !presses.some(p=>p.id===state.layers[1][0]))) ||
     state.layers.some(l=>l[8]!==0))) {mode=25;prepareZones()}
  readLayerControls(reset);
  if (reset || category(mode)!==24) {
    brush=category(mode)===24 ? keys.find(Boolean)||state.color :
      layered()?look.tint:state.mode===24?state.layers[0].slice(1,3):state.color;
    erasing=false;
  }
  $('level').value=Math.round(state.level*100/255);
  $('level').disabled=mode===0 && look.press==='none';
  $('speed').value=state.mode===24 ? state.layers[0][3]||1 : state.speed||1;
  $('breath').checked=Boolean(state.type);
  if(layered())$('breath').checked=look.paintPulse;
  $('pressColor').value=hex(state.layers[1].slice(1,3));
  fillSelect($('dark'),presses,presses.some(p=>p.id===state.layers[1][0])?state.layers[1][0]:18);
  const times=[60,120,300,600,900,1200,1800,2700,3600];
  if(!times.includes(state.idle))times.push(state.idle);
  fillSelect($('idle'),times.sort((a,b)=>a-b).map(v=>({id:v,name:v%60?v+' sec':v/60+' min'})),state.idle);
  display();
}
function amounts() {
  $('pct').textContent=$('level').value+'%';
  $('rate').textContent=layered()?(mode===5?(+$('speed').value===0?'Still':$('speed').value+'%'):
    (9-Number($('speed').value)*.075).toFixed(1)+' s'):Math.round(100*$('speed').value/255)+'%';
}
function setBrush(value) {
  brush=value;erasing=false;
  $('color').value=hex(value);attr($('erase'),false);
  $('hex').value=hex(value).toUpperCase();
  $('baseHue').value=spectrumPoint(value);
  Array.from($('swatches').children).forEach((b,i)=>b.classList.toggle('picked',same(value,hsv(swatches[i]))));
}
function display() {
  const tab=category(mode),paint=tab===24;
  hide('motion',!(mode>=2 && mode<=22 || (paint && $('breath').checked)));
  $('board').classList.toggle('reactive',tab===19);
  const zones=mode===25&&!zoneOverview;
  $('keysTitle').textContent=zones?'Lighting zones':'Keys';
  hide('modes',zones);
  $('board').classList.toggle('paint',paint || zones);
  hide('zones',!zones);hide('paintTools',!paint);
  if(zones)zoneOptions();
  const effect=group.effects.find(e=>e.id===mode);
  for(const b of $('modes').children)attr(b,+b.dataset.mode===tab);
  hide('listRow',tab!==10 && tab!==19);
  if(tab===10 || tab===19) {
    $('listLabel').textContent=tab===10?'Animation':'On press';
    fillSelect($('list'),tab===10?group.effects:presses,mode);
    $('about').textContent=effect?.about || 'Click a key above to preview the reaction.';
  }
  hide('colors',!paint && ![1,2,3,18,19,20,22].includes(mode));
  hide('erase',!paint);hide('fill',!paint);hide('clearPaint',!paint);hide('paintRow',!paint);
  $('colorLabel').textContent=paint?'Brush':'Color';
  hide('speedRow',zones || mode===0 || mode===1 || (paint && !$('breath').checked && keys.every(Boolean)));
  $('hint').textContent=paint?'Click or drag across the keys to paint.':
    mode===25?(zones?'Drag across the keyboard to assign keys to the selected zone.':'Zones are active. Select a lighting style to replace them.'):'';
  displayLayers();
  amounts();
  for(const el of document.querySelectorAll('input[type=range]'))sliderFill(el);
  const previous=erasing;
  setBrush(brush);erasing=previous;attr($('erase'),erasing);
  draw();
}
function preview(key) {
  if(mode===25)return zonePreview(key);
  const x=(key.x+key.w/2)/model.width, y=(key.row+.5)/model.rows;
  const d=Math.hypot(x-.5,(y-.5)*.4);
  const angle=Math.atan2((y-.5)*.4,x-.5)/(2*Math.PI)+.5;
  const seed=(key.led*73%97)/97;
  const rainbow=t=>[((t%1)+1)%1*256,235];
  if(category(mode)===24)return keys[key.led];
  if(mode===0)return null;
  if(mode===16)return d>.36?null:rainbow(d*.95);
  if(mode===17)return seed>.56?[103,243]:null;
  if(mode===15 && seed>.5)return null;
  if(mode>=18 && mode<=22) {
    const on=mode===18?key.id==='h':mode===19? d<.12:
      mode===20?Math.abs(x-.47)<.035 || key.row===3:Math.abs(d-.18)<.048;
    return on?(mode===21?rainbow(angle):brush):null;
  }
  const hues={4:.58,5:x,6:y*.7,7:x+Math.abs(y-.5)/2,8:d*2.6,9:Math.abs(d-.25)*4,10:angle,
    11:d*1.8-angle,12:.6+x*.45+y,13:x*.9+2*y,14:seed,15:seed};
  return hues[mode]!==undefined?rainbow(hues[mode]):brush;
}
function tint(el,value,strength=1) {
  // Dim the keycap without fading out its legend.
  const base=[39,47,62];
  const [r,g,b]=value?Layers.rgb(value).map((v,i)=>Math.round(base[i]+(v-base[i])*strength)):base;
  el.style.backgroundColor='rgb('+r+','+g+','+b+')';
  el.style.color=(r*.27+g*.63+b*.10)>128?'#0a1425':'#f6f9ff';
}
function draw() {
  const width=Math.max(...model.keys.map(k=>k.x+k.w));
  const height=model.rows+.18;
  const box=$('board');
  box.style.aspectRatio=width+'/'+height;
  box.replaceChildren(...model.keys.map(k=>{
    const el=document.createElement('button');
    el.className='cap'+(k.id==='knob'?' knob':'');
    const label=labels[k.id] ?? (k.label || (k.id.length<=3?k.id.toUpperCase():k.id.slice(0,4)));
    el.textContent=label;el.title=k.id;el.dataset.led=k.led;el.setAttribute('aria-label',k.id);
    el.tabIndex=(category(mode)===24||mode===25&&!zoneOverview||layered()&&look.press!=='none')?0:-1;
    el.style.left=(k.x+.042)*100/width+'%'; el.style.width=(k.w-.084)*100/width+'%';
    el.style.top=(k.row+.042+(k.row===0?0:.18))*100/height+'%';
    el.style.height=.916*100/height+'%';
    if(label.length>=4 && k.w<=1)el.style.fontSize='1.53cqw';
    tint(el,preview(k));
    if(mode===25 && zoneDraft.regions[k.led])el.classList.add('zoneB');
    el.onclick=e=>{
      if(layered() && mode!==24 && look.press!=='none'){tryKey(k);return}
      if(e.detail===0 && (category(mode)===24 || mode===25&&!zoneOverview) && !working){paintKey(el);commit()}
    };
    return el;
  }));
}
function paintKey(el) {
  if(!el?.classList.contains('cap'))return;
  if(mode===25){zoneKey(el);return}
  if(picking) {
    const selected=keys[+el.dataset.led];
    if(selected)setBrush(selected);
    picking=false;attr($('pick'),false);drag=false;return;
  }
  const value=erasing?null:brush;
  keys[+el.dataset.led]=value;tint(el,value);dirty=true;
}
function commit() {
  if(!dirty)return;
  dirty=false;
  look.paintPulse=$('breath').checked;
  return applyLook();
}
function choose(id,fromList=false) {
  if(working || !connected)return;
  nativeWave=id===5 && fromList;
  zoneOverview=false;
  if(id===25){prepareZones();mode=25;display();status('');return}
  if(category(id)===24){
    if(category(mode)!==24) {
      keys=rememberedPaint || Array.from({length:model.count},()=>look.tint);
    }
    look.base=24;return applyLook();
  } else if([0,1,2,5].includes(id)&&!nativeWave) {
    look.base=id;
    return applyLook();
  } else {
    return apply({action:'effect',mode:id,speed:fromList?+$('speed').value:effectSpeed,color:brush});
  }
}
$('board').onpointerdown=e=>{
  if((category(mode)!==24 && (mode!==25||zoneOverview)) || working || e.button!==0)return;
  e.preventDefault();drag=true;paintKey(e.target);
};
window.onpointermove=e=>{if(drag)paintKey(document.elementFromPoint(e.clientX,e.clientY))};
window.onpointerup=window.onpointercancel=()=>{if(drag){drag=false;commit()}};
$('refresh').onclick=()=>connect(target==='here');
$('host').onchange=()=>{target=$('host').value;zoneOverview=false;connect()};
for(const el of $('modes').children)el.onclick=()=>choose(+el.dataset.mode);
$('list').onchange=()=>choose(+$('list').value,true);
$('level').oninput=$('speed').oninput=amounts;
$('level').onchange=()=>apply({action:'level',value:Math.round(+$('level').value*255/100)});
$('idle').onchange=()=>apply({action:'idle',value:+$('idle').value});
$('speed').onchange=()=>{
  if(!layered()){effectSpeed=+$('speed').value;return choose(mode,true)}
  if(mode===5)look.drift=+$('speed').value;else look.pace=+$('speed').value;
  applyLook();
};
$('save').onclick=()=>apply({action:'save'});
$('fill').onclick=()=>{keys.fill(erasing?null:brush);dirty=true;commit()};
$('erase').onclick=()=>{erasing=!erasing;attr($('erase'),erasing)};
for(const id of ['dark','pressColor','breath'])$(id).onchange=()=>{dirty=true;commit()};
function changeColor(color) {
  if(color==='#000000'){
    if(category(mode)===24){erasing=true;attr($('erase'),true);return}
    return choose(0);
  }
  setBrush(hsv(color));
  if(category(mode)===24)return;
  if(layered()){look.tint=brush;applyLook()}else choose(mode,true);
}
$('color').onchange=()=>changeColor($('color').value);
for(const c of swatches) {
  const el=document.createElement('button');
  el.title=c;el.setAttribute('aria-label',c);el.style.background=c;el.onclick=()=>changeColor(c);
  $('swatches').append(el);
}
setInterval(async()=>{
  if(document.hidden || checking || working || drag || Date.now()<refreshAfter || document.querySelector('dialog[open]'))return;
  if(!connected){connect(target==='here');return}
  checking=true;
  try {
    const old=revision,from=target;
    const result=await send({action:'detect'});
    if(working || old!==revision || from!==target || drag)return;
    if(!result.detected)await connect(target==='here');
    else if(result.revision!==revision) {
      await connect(false);
      if(connected)status('Lighting updated.');
    }
  }catch{status('Connection interrupted. Check that KeyGlow RGB is open and refresh.',true)}
  finally{checking=false}
},7000);
async function settings(action,ids,options={}) {
  const response=await fetch('/settings',{method:'POST',headers:{'Content-Type':'application/json','X-KeyGlow':'1'},
    body:JSON.stringify({action,ids,...options})});
  const value=await response.json();
  if(!response.ok)throw Error(value.error);
  return value;
}
$('settings').onclick=async()=>{
  $('computers').showModal();
  $('peers').textContent='Checking Tailscale…';
  $('address').textContent='';
  $('pair').disabled=true;
  try {
    const {self,peers}=await settings('list');
    $('peers').replaceChildren(...peers.map(p=>{
      const label=document.createElement('label'),check=document.createElement('input');
      check.type='checkbox';check.value=p.id;check.checked=p.paired;
      label.append(check,p.name+' · '+p.os+(p.online?'':' · Offline'));
      return label;
    }));
    $('address').textContent='Paired computers can also open http://'+self.ip+':'+group.port+' in a browser.';
    $('pair').disabled=false;
  } catch {
    $('peers').textContent='Tailscale is unavailable. You can still use a local keyboard.';
    $('address').textContent='Save an empty list to turn off sharing.';
    $('pair').disabled=false;
  }
};
$('close').onclick=()=>$('computers').close();
$('pair').onclick=async()=>{
  try {
    await settings('pair',Array.from($('peers').querySelectorAll(':checked'),el=>el.value));
    $('computers').close();target='here';await connect(true);
  } catch(e){$('address').textContent=e.message}
};
$('quit').onclick=async()=>{
  try {
    await settings('quit');
    $('computers').close();
    document.querySelector('main').textContent='KeyGlow RGB has quit. You can close this window.';
    window.close();
  }catch(e){$('address').textContent=e.message}
};
