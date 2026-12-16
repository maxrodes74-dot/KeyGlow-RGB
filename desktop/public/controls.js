'use strict';
let look={...Layers.defaults},nativeWave=false,effectSpeed=127,rememberedPaint=null;
let identity='',tuneOpen=false,mockHits=[],cycleIndex=0,epoch=0;
const layered=()=>!nativeWave && [0,1,2,5,24].includes(mode);
const spectrumPoint=c=>c[1]<10?271:c[0];
const spectrumColor=i=>i>255?[0,Math.round(255*(271-i)/16)]:[i,255];
function readLayerControls(reset) {
  const device=target+':'+model.pid,changed=identity!==device;
  if(changed){rememberedPaint=null;identity=device;look={...Layers.defaults}}
  nativeWave=false;
  if(state.look) {
    look=Layers.check(state.look);
    mode=look.base;
    if(mode===24)rememberedPaint=keys.slice();
  }else if(mode===25 || mode>=3&&mode<=17){
    nativeWave=mode===5;
    effectSpeed=state.mode===24?state.layers[0][3]:state.speed;
  }else{
    look=Layers.infer(state);
    mode=look.base;
    if(mode===24)rememberedPaint=keys.slice();
    // A native press effect was selected in the earlier release. Keep its color and give
    // the background a contrasting default when the user chooses a lit base.
    if(state.mode>=18&&state.mode<=22 && Math.abs(look.ink[0]-look.tint[0])<24)look.tint=[0,0];
  }
  mockHits=[];
  epoch=performance.now();
}
function ranges(){
  const lo=+$('low').value,hi=+$('high').value;
  $('fillRange').style.left=lo+'%';
  $('fillRange').style.right=(100-hi)+'%';
  $('rangeText').textContent=lo+'% – '+hi+'%';
  $('sizeValue').textContent=$('size').value+'%';
  $('lifeValue').textContent=(.35+Number($('duration').value)*.029).toFixed(2)+' s';
  $('travelValue').textContent=$('travel').value+'%';
}
function displayLayers(){
  const active=layered(),show=active&&look.press!=='none',soft=Layers.native(look);
  const custom=active&&(Layers.reacts(look)||Layers.moving(look));
  $('save').textContent=custom?'Save base to keyboard':'Save to keyboard';
  $('save').title=custom?'Save the closest effect the keyboard can run alone. Profiles keep the full look.':'Keep this lighting after power off';
  hide('pressPanel',!active);hide('independent',active);
  attr($('zoneToggle'),mode===25);
  $('board').classList.toggle('reactive',show);
  hide('motion',!active?mode===25:!(Layers.moving(look)||show));
  hide('breathRange',!active||!Layers.breath(look));
  for(const name of ['size','duration','travel','low','high'])$(name).value=look[name];
  $('speed').min=active?0:1;$('speed').max=active?100:255;
  $('speed').value=active?(mode===5?look.drift:look.pace):effectSpeed;
  $('speedLabel').textContent=mode===5&&active?'Drift':'Speed';
  hide('speedRow',active?!(Layers.breath(look)||mode===5):mode===25);
  if(active) {
    $('ink').value=hex(look.ink);
    $('inkHue').value=spectrumPoint(look.ink);
    $('soft').checked=look.soft;
    $('palette').value=look.palette;
    for(const b of $('reactions').children)attr(b,b.dataset.press===look.press);
    hide('fine',!show);
    hide('pressOptions',!show);
    hide('softRow',mode!==0||!['glow','ripple','cross'].includes(look.press));
    hide('palette',soft&&look.press!=='ripple');
    $('palette').querySelector('[value=cycle]').disabled=soft;
    $('palette').querySelector('[value=random]').textContent=soft?'Rainbow':'Random';
    $('inkHue').classList.toggle('faded',look.palette!=='fixed');
    hide('sizeRow',soft||look.press==='tap');
    hide('lifeRow',soft&&!['glow','tap'].includes(look.press));
    hide('travelRow',['glow','tap'].includes(look.press));
    hide('tweaks',!tuneOpen);
    $('fine').setAttribute('aria-expanded',String(tuneOpen));
    $('reactionHelp').textContent=soft?'The keyboard handles the fade.':
      same(look.tint,look.ink)&&look.palette==='fixed'&&[1,2].includes(mode)?
      'Choose a different press color to see the effect.':'KeyGlow runs this effect locally while open.';
    $('try').textContent=soft?'Preview':'Try it';
  }
  ranges();
}
function applyLook(){
  const v={...look};
  if(v.base===24) {
    v.dark=+$('dark').value||18;
    v.darkInk=hsv($('pressColor').value);
  }
  return apply({action:'look',look:v,keys:v.base===24?keys:undefined});
}
function chooseReaction(name) {
  const changed=look.press!==name;
  look.press=name;
  if(changed && name!=='none'){
    if(look.base!==0)look.soft=false;
    if([1,2].includes(look.base)&&same(look.ink,look.tint))look.ink=look.tint[1]<60?[150,255]:[0,0];
    if(Layers.native(look)&&name!=='ripple')look.palette='fixed';
  }
  return applyLook();
}
function tryKey(k) {
  if(!k||working||look.press==='none')return;
  if(paused){paused=false;motionLabel()}
  const t=(performance.now()-epoch)/1000;
  mockHits.push(Layers.hit(look,k,t,cycleIndex++));
  if(!Layers.native(look))send({action:'tryPress',led:k.led}).catch(e=>status(e.message,true));
}
function showAnimation(now){
  if(drag||!model)return;
  const t=(now-epoch)/1000;
  mockHits=mockHits.filter(e=>t-e.t<Layers.life(look));
  const {colors,level}=Layers.frame(look,model,keys,mockHits,t);
  const caps=$('board').children;
  model.keys.forEach((k,i)=>{
    if(!caps[i])return;
    const c=colors[k.led];
    tint(caps[i],c);
    caps[i].style.opacity=c?String(.19+.81*level):'1';
  });
}
for(const b of $('reactions').children)b.onclick=()=>chooseReaction(b.dataset.press);
$('fine').onclick=()=>{tuneOpen=!tuneOpen;displayLayers()};
$('zoneToggle').onclick=()=>mode===25?connect(false):choose(25);
$('try').onclick=()=>tryKey(model.keys.find(k=>k.id==='h')||model.keys[Math.floor(model.keys.length/2)]);
$('clearPaint').onclick=()=>{keys.fill(null);dirty=true;commit()};
$('baseHue').oninput=()=>{const v=spectrumColor(+$('baseHue').value);$('color').value=hex(v);$('hex').value=hex(v).toUpperCase()};
$('baseHue').onchange=()=>changeColor($('color').value);
$('inkHue').oninput=()=>$('ink').value=hex(spectrumColor(+$('inkHue').value));
$('inkHue').onchange=$('ink').onchange=()=>{look.ink=hsv($('ink').value);look.palette='fixed';applyLook()};
$('palette').onchange=()=>{look.palette=$('palette').value;applyLook()};
$('soft').onchange=()=>{look.soft=$('soft').checked;if(look.soft&&(look.press!=='ripple'||look.palette==='cycle'))look.palette='fixed';applyLook()};
for(const name of ['low','high','size','duration','travel']){
  const el=$(name);
  el.oninput=()=>{
    if(name==='low')el.value=Math.min(+el.value,+$('high').value);
    if(name==='high')el.value=Math.max(+el.value,+$('low').value);
    ranges();
  };
  el.onchange=()=>{look[name]=+el.value;applyLook()};
}
$('fillRange').parentElement.addEventListener('pointerdown',e=>{
  if(e.target.tagName==='INPUT'||working)return;
  const r=e.currentTarget.getBoundingClientRect();
  const x=Math.min(100,Math.max(0,Math.round(100*(e.clientX-r.left)/r.width)));
  const el=$(x<(look.low+look.high)/2?'low':'high');el.value=x;el.oninput();el.onchange();
});
connect(true);
