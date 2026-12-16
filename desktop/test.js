'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const temp=fs.mkdtempSync(path.join(os.tmpdir(),'keyglow-checks-'));
process.env.KEYGLOW_CONFIG=temp;
require('node:test').after(()=>fs.rmSync(temp,{recursive:true,force:true}));
const http=require('node:http');
const {models,effects}=require('./models');
const {devices,validate,identify,permitted}=require('./keyboard');
const {handler}=require('./main');
const net=require('./network');
const q1=models.find(m=>m.pid===0x1210);

test('The editor and keyboard tools have unique, reachable controls',()=>{
  const source=file=>fs.readFileSync(path.join(__dirname,'public',file),'utf8');
  const html=source('index.html');
  const refs=[...html.matchAll(/\bid="([^"]+)"/g)].map(m=>m[1]);
  const ids=new Set(refs);
  assert.equal(ids.size,refs.length);
  const sidebar=html.match(/<aside\b[^>]*>[\s\S]*?<\/aside>/)?.[0];
  assert(sidebar);
  assert.doesNotMatch(sidebar,/<details\b/);
  for(const id of ['testKeys','advanced','battery','details','library','zoneToggle','settings'])
    assert(sidebar.includes('id="'+id+'"'),id);
  for(const file of ['app.js','studio.js','controls.js'])
    for(const [,id] of source(file).matchAll(/(?:\$|\bhide)\('([^']+)'/g))
      assert(ids.has(id),file+' refers to missing #'+id);
});

test('Native HID library can enumerate devices on this operating system',()=>{
  assert.ok(Array.isArray(devices()));
});
test('Shared maps and firmware effect catalog',()=>{
  assert.equal(q1.count,82);
  assert.equal(q1.keys.find(k=>k.id==='w').led,32);
  assert.equal(models.length,new Set(models.map(m=>m.pid)).size);
  assert.deepEqual(effects.map(e=>e.id).sort((a,b)=>a-b),Array.from({length:15},(_,i)=>i+3));
});
test('Receiver and cable use the actual six rows. A bad position blocks writes',()=>{
  const map=Array.from({length:6},()=>Array(15).fill(255));
  q1.keys.forEach(k=>map[k.row][k.col]=k.led);
  const ask=(a,b,r)=>{assert.equal(a,168);return b===5?[82]:map[r]};
  assert.equal(identify(0xd028,ask),q1);
  assert.equal(identify(q1.pid,ask),q1);
  map[0][5]=100;
  assert.throws(()=>identify(0xd028,ask));
  assert.throws(()=>identify(q1.pid,()=>[81]));
});
test('No arbitrary vendor requests, remapping, reset, or oversized values',()=>{
  for(const packet of [[0x0a],[0x02,1],[0xa8,4],[7,1],[0xa7,3]])assert.ok(!permitted(packet));
  for(const cmd of [{action:'raw'}, {action:'level',value:256},{action:'idle',value:1},
    {action:'effect',mode:255,speed:8,color:[0,255]},{action:'paint',keys:[[12,0]]},
    {action:'save',pid:3}])assert.throws(()=>validate({pid:q1.pid,...cmd},q1));
  validate({pid:q1.pid,action:'idle',value:600},q1);
});
test('Dark and lit keys use the same framing as the native app',()=>{
  const sent=[];
  const {change}=require('./keyboard');
  const keys=Array(82).fill([160,255]);keys[2]=null;
  change({model:q1,ask:(...args)=>{sent.push(args);return []}},
    {pid:q1.pid,action:'paint',keys,dark:22,color:[12,100],speed:90,breathe:true});
  assert(sent.every(p=>permitted(p)&&p.length<=32));
  assert.equal(sent.filter(p=>p[0]===168 && p[1]===10).length,10);
  assert.deepEqual(sent.filter(p=>p[0]===168 && p[1]===13).flatMap(p=>p.slice(4)),keys.map(c=>c?0:1));
  assert.deepEqual(sent.at(-1),[7,3,2,24]);
});
test('Idle timer preserves the deep sleep timer',()=>{
  const sent=[];
  require('./keyboard').change({model:q1,ask:(...args)=>{sent.push(args);return [88,2,32,28]}},
    {pid:q1.pid,action:'idle',value:900});
  assert.deepEqual(sent,[[167,11],[167,12,132,3,32,28]]);
});
test('Local typing controls preserve unrelated settings and confirm read-back',()=>{
  const {tuning,change}=require('./keyboard');
  let usb=3,radio=3,press=0,release=50,sleep=7200;
  const calls=[];
  const b={model:q1,ask:(a,id,x,y,l,h)=>{
    assert.equal(a,167);
    if(id===13)return [64,31,127,usb,0,64,31,127,radio,0,125,0,64,64,1];
    if(id===5)return [1,press,release];
    if(id===11)return [88,2,sleep&255,sleep>>8];
    if(id===12){assert.deepEqual([x,y],[88,2]);sleep=l+256*h}
    if(id===6){press=x;release=y}
    if(id===14){usb=x;radio=y;assert.equal(l,6)}
    calls.push(id);
  }};
  const set=(action,params={})=>tuning(b,{pid:q1.pid,action,...params});
  assert.equal(set('inspect').sleep,7200);
  set('rates',{usb:3,radio:3});
  assert.throws(()=>set('sleep',{sleep:100}));
  assert.throws(()=>set('rates',{usb:9,radio:0}));
  assert.throws(()=>set('delay',{press:0,release:0}));
  assert.throws(()=>change(b,{pid:q1.pid,action:'rates',usb:3,radio:5}));
  assert.deepEqual(calls,[]);
  assert.equal(set('rates',{usb:2,radio:4}).usb,2);
  assert.equal(set('delay',{press:3,release:10}).release,10);
  assert.equal(set('sleep',{sleep:3600}).sleep,3600);
  assert.deepEqual(calls,[14,6,12]);
});
test('Sharing rejects LAN addresses and unidentified computers',async()=>{
  assert(!net.valid('127.0.0.1'));assert(!net.valid('192.168.1.2'));
  assert(!net.valid('100.128.1.2'));assert(net.valid('100.64.1.2'));
  assert.equal(await net.verify('100.64.1.2',undefined),false);
});
function sample() {
  const layer=[1,155,255,80,136,19,0,0,...Array(32).fill(0)];
  return {pid:q1.pid,level:175,mode:24,speed:80,type:0,color:[155,255],layers:[layer,layer.slice()],
    colors:Array(246).fill(200),regions:Array(82).fill(0),idle:600,sleep:7200,transport:'USB'};
}
const L=require('./public/layers');
const live=require('./live');
const Z=require('./public/zones');
test('Zones opens without recoloring any keys and restores the exact starting Glow after clearing B',()=>{
  const look={...L.defaults,tint:[133,255],ink:[252,210],press:'glow',duration:100,size:51};
  const source=live.resting(q1,sample(),look);
  const z=new Z.Editor(source);
  assert.deepEqual(z.value.layers[0].slice(0,3),[1,...look.tint]);
  assert.deepEqual(z.value.layers[1].slice(0,3),[1,...look.ink]);
  assert.equal(z.value.regions.filter(Boolean).length,0);
  z.group([32,46,47,48]);
  assert.equal(require('./profiles').check(z.picture(182),q1).regions.filter(Boolean).length,4);
  assert.equal(z.picture(182).look,undefined);
  z.accept();
  assert.equal(z.dirty,false);
  z.group([32,46,47,48],true);
  assert.deepEqual(z.picture(183),{...source,level:183});
  assert(z.moveHistory(false));assert.equal(z.dirty,false);
  assert(z.moveHistory(true));assert.equal(z.dirty,true);
  z.reset();assert.equal(z.dirty,false);
  assert.equal(source.regions.some(Boolean),false);
});
test('Dragging adds or subtracts a whole stroke, with no duplicate edits, even on the way back',()=>{
  const z=new Z.Editor(sample());
  const trace=(from,to)=>Z.trace({x:from,y:0},{x:to,y:0},.2,x=>z.visit(Math.floor(x)));
  z.start(1);trace(1.5,5.5);trace(5.5,2.5);z.finish();
  assert.deepEqual(z.value.regions.slice(0,7),[0,1,1,1,1,1,0]);
  assert.equal(z.undo.length,1);
  z.start(2);trace(2.5,8.5);z.finish(true);
  assert.equal(z.undo.length,1);assert.equal(z.value.regions[5],1);
  z.start(5);trace(5.5,3.5);z.finish();
  assert.deepEqual(z.value.regions.slice(0,7),[0,1,1,0,0,0,0]);
  z.start(0,true);trace(.5,5.5);z.finish();
  assert(!z.dirty);
  z.moveHistory(false);assert(z.redo.length);
  z.swap();assert(!z.redo.length);
  z.side=0;z.erasing=true;z.start(1);z.finish();
  assert.equal(z.value.regions[1],1);
});
test('Single zones, five timed steps and a painted surface with dark keys round trip',()=>{
  const keys=q1.keys.map((_,i)=>i===4?null:[53,205]);
  const source=live.resting(q1,sample(),{...L.defaults,base:24,dark:19},keys);
  const z=new Z.Editor(source);
  assert.equal(z.value.regions[4],1);
  assert.deepEqual(z.value.colors,source.colors);
  const check=()=>require('./profiles').check(z.picture(180),q1);
  const all=q1.keys.map(k=>k.led);
  z.group(all);
  assert.equal(check().mode,19);
  assert.equal(check().regions.some(Boolean),false);
  const sequence=[.1,1,2.5,300,3600].map((seconds,i)=>Z.step(i+1,[145,255],120,seconds));
  assert(z.replace(sequence,4));
  assert(!z.replace([...sequence,sequence[0]],5));
  assert.equal(z.slot,4);
  assert.deepEqual(Z.steps(check().layers[0]).map(Z.duration),[.1,1,2.5,300,3600]);
  assert.equal(check().mode,24);
  assert.equal(Z.isSplit(check()),true);
  z.group([0,1],true);
  assert.deepEqual(new Z.Editor(check()).value,check());
});
test('A switch on either side of a row maps to the corresponding light',()=>{
  const {switches}=require('./keyboard');
  const pressed=switches(q1,(...packet)=>{
    assert.deepEqual(packet,[2,3,0]);
    assert(permitted(packet));
    return [0,0,0,0,0,4,2,0,0,0,0,0];
  });
  assert.deepEqual([...pressed].sort(),[32,54]);
  for(const p of [[2,3],[2,3,1],[2,3,0,0],[2,4,0]])assert(!permitted(p));
});
test('Solid stays lit under Glow. A held key triggers once, then fades to the original color',()=>{
  const down=new Set(),sent=[];
  const s=live.resting(q1,sample(),{...L.defaults,press:'glow'});
  const before=structuredClone(s);
  const player=new live.Player({model:q1,pressed:()=>new Set(down),ask:(...args)=>sent.push(args)},s,0);
  player.step(0);
  assert.equal(sent.length,0);
  down.add(32);player.step(20);
  assert.equal(player.colors[32*3+1],0);
  assert.equal(player.colors[81*3+1],255);
  assert.deepEqual(s,before);
  player.step(2000);
  assert.deepEqual(player.colors,s.colors);
  player.step(2030);assert.equal(player.events.length,0);
  down.clear();player.step(2050);down.add(32);player.step(2080);
  assert.equal(player.events.length,1);
  assert(sent.length>0 && sent.every(p=>permitted(p)&&p.length<=32));
  assert.equal(live.fallback(s).mode,1);
});
test('Overlapping presses do not cut a long Glow short during fast typing',()=>{
  const s=live.resting(q1,sample(),{...L.defaults,tint:[133,255],ink:[0,255],press:'glow',size:51,duration:100});
  const first=q1.keys.find(k=>k.id==='esc'),far=q1.keys.find(k=>k.id==='right');
  const player=new live.Player({model:q1,ask(){},pressed:()=>new Set()},s,0);
  player.press(first,0);
  const original=player.events[0];
  for(let i=1;i<=66;i++){
    const t=i/20;
    player.press(far,t);
    player.step(t*1000);
    const expected=L.frame(s.look,q1,[],[original],t).colors[first.led];
    assert.deepEqual(player.colors.slice(first.led*3,first.led*3+2),expected);
  }
  assert(!player.events.includes(original));
  player.step(6700);assert.deepEqual(player.colors,s.colors);
  for(let i=0;i<200;i++)player.press(first,7);
  assert.equal(player.events.length,96);
});
test('A receiver streams between I/O turns and cancels pending work on stop',async t=>{
  let reads=0;
  const s=live.resting(q1,sample(),{...L.defaults,press:'glow'});
  t.after(()=>{live.stop();live.show(null,{})});
  live.show({model:q1,transport:'2.4 GHz',pressed(){reads++;return new Set()},ask(){},close(){}},s);
  const turn=()=>new Promise(resolve=>setImmediate(resolve));
  for(let i=0;i<5;i++)await turn();
  assert(reads>=6);
  live.stop();
  const count=reads;
  await turn();assert.equal(count,reads);
});
test('Glow writes only changed spans, even across old nine-key boundaries',()=>{
  const sent=[];
  const s=live.resting(q1,sample(),{...L.defaults,press:'glow'});
  const player=new live.Player({model:q1,ask:(...p)=>sent.push(p)},s,0);
  const colors=Array(q1.count).fill(s.look.tint);
  colors[8]=colors[9]=[37,170];colors[81]=[2,255];
  player.draw({level:1,colors});
  assert.deepEqual(sent,[[168,10,8,2,37,170,255,37,170,255],[168,10,81,1,2,255,255]]);
  player.draw({level:1,colors});assert.equal(sent.length,2);
  player.settle();assert.equal(sent.length,4);
});
test('Breathe respects both brightness limits and speed independently of the press effect',()=>{
  for(const pace of [0,40,100]){
    const s={...L.defaults,base:2,low:25,high:68,pace,press:'glow'};
    const period=L.period(s);
    assert.equal(period,9-pace*.075);
    assert.equal(L.scale(s,0),.25);
    assert.equal(L.scale(s,period/2),.68);
    assert.equal(L.scale(s,period),.25);
    assert.equal(L.scale({...s,base:1},0),1);
    const level=live.fallback(live.resting(q1,sample(),s)).level;
    assert.equal(level,Math.round(sample().level*.68));
  }
  for(const patch of [{high:101},{low:-1},{low:97},{size:1.5},{ink:[0]},{press:'bad'},{palette:'bad'}])
    assert.throws(()=>L.check({...L.defaults,...patch}));
});
test('Press effects can overlay painted keys. Drift can stop and soft fade is native only on dark keys',()=>{
  const paint=Array(q1.count).fill([43,200]);paint[31]=null;
  for(const press of ['tap','glow','ripple','sweep','cross']){
    const s={...L.defaults,press,base:24};
    const event=L.hit(s,q1.keys.find(k=>k.led===32),0);
    const picture=L.frame(s,q1,paint,[event],0);
    assert.deepEqual(picture.colors[32],[0,0]);
    assert.deepEqual(L.frame(s,q1,paint,[event],5).colors,paint);
  }
  const soft={...L.defaults,base:0,press:'glow',soft:true};
  assert.equal(live.resting(q1,sample(),soft).mode,19);
  assert(!L.reacts(soft));assert(L.reacts({...soft,base:1}));
  const rainbow={...L.defaults,base:5};
  const pulse={...L.defaults,base:24,paintPulse:true,pace:40};
  const steady=live.resting(q1,sample(),pulse,paint);
  const saved=live.fallback(steady);
  assert.equal(steady.type,0);assert.equal(saved.type,1);
  assert.equal(saved.layers[0][3],44);
  delete saved.look;
  assert.equal(L.infer(saved).paintPulse,true);
  assert(Math.abs(L.period(L.infer(saved))-6)<.1);
  assert.deepEqual(L.frame(rainbow,q1,[],[],0),L.frame(rainbow,q1,[],[],2));
  assert.notDeepEqual(L.frame({...rainbow,drift:40},q1,[],[],1),L.frame(rainbow,q1,[],[],1));
});
test('Profile, undo, redo and restart keep both layers without saving individual presses',async t=>{
  const board=require('./keyboard'),{operate}=require('./main');
  let current=sample();
  t.mock.method(board,'open',()=>({model:q1,close(){},ask(){},pressed:()=>new Set()}));
  t.mock.method(board,'read',()=>structuredClone(current));
  t.mock.method(board,'restore',(_b,v)=>{current={...current,...v};delete current.look});
  t.after(()=>{live.stop();live.show(null,{});live.remember(null)});
  const cmd=(action,params={})=>operate({pid:q1.pid,action,...params});
  const look={...L.defaults,base:2,low:16,high:72,press:'glow',palette:'cycle'};
  const initial=await cmd('look',{look});
  assert((await cmd('tryPress',{led:32})).played);
  const stored=await cmd('store',{name:'Layers'});
  assert.deepEqual(stored.state,initial.state);
  const id=stored.profiles[0].id;
  await cmd('look',{look:{...L.defaults,base:1}});
  assert.deepEqual((await cmd('undo')).state.look,look);
  assert.equal((await cmd('redo')).state.look.base,1);
  assert.deepEqual((await cmd('load',{id})).state.look,look);
  live.quit();assert.equal(current.mode,2);
  live.resume();assert(live.running());
  assert.deepEqual((await cmd('read')).state.look,look);
  await cmd('remove',{id});
});
test('Profiles contain lighting only and reject invalid effect IDs, timing, colors and maps',()=>{
  const profiles=require('./profiles');
  const input=sample();
  assert.equal(profiles.check(input,q1).idle,undefined);
  for(const mutate of [s=>s.colors.pop(),s=>s.colors[0]=256,s=>s.type=9,s=>s.layers[0][0]=24,
    s=>s.layers[1][7]=255,s=>s.regions[1]=2,s=>s.mode=27,s=>s.pid=0]) {
    const s=sample();mutate(s);assert.throws(()=>profiles.check(s,q1));
  }
});
test('Profiles persist, a daily event runs once and stale panel changes are refused',async t=>{
  const board=require('./keyboard');
  const {operate,schedule}=require('./main');
  let current=sample(),writes=0;
  t.mock.method(board,'open',()=>({model:q1,close(){}}));
  t.mock.method(board,'devices',()=>[{}]);
  t.mock.method(board,'read',()=>structuredClone(current));
  t.mock.method(board,'restore',(_b,v)=>{writes++;current={...current,...v}});
  const command=(action,params={})=>operate({pid:q1.pid,action,...params});
  const stored=await command('store',{name:'Day'});
  const id=stored.profiles[0].id;
  await assert.rejects(command('store',{name:'day'}));
  await assert.rejects(command('schedule',{id,time:'24:72'}));
  await command('schedule',{id,time:'13:35'});
  await assert.rejects(command('remove',{id,revision:stored.revision}),/Another panel/);
  current.level=100;
  await schedule(new Date(2026,3,1,13,34));assert.equal(writes,0);
  await schedule(new Date(2026,3,1,13,35));
  await schedule(new Date(2026,3,1,13,35,22));
  assert.equal(writes,1);assert.equal(current.level,175);
  await command('undo');assert.equal(current.level,100);
  await command('redo');assert.equal(current.level,175);
  await command('schedule',{id,time:''});
  await schedule(new Date(2026,3,2,13,35));assert.equal(writes,3);
  await command('remove',{id});assert.equal((await command('read')).profiles.length,0);
});
test('Remote commands target only the peer selected in the panel',async t=>{
  const peer={id:'example',ip:'100.64.1.2'};
  t.mock.method(net,'verify',async(ip,p)=>ip===peer.ip && p.id===peer.id);
  const calls=[];
  t.mock.method(globalThis,'fetch',async(url,opts)=>{
    calls.push({url,body:JSON.parse(opts.body),origin:opts.headers.Origin,redirect:opts.redirect});
    return Response.json({ok:true});
  });
  const cmd={action:'read'};
  await net.relay(peer,cmd,{ip:'100.64.1.1'});
  assert.deepEqual(calls,[{url:'http://100.64.1.2:48731/control',body:{target:'here',cmd},
    origin:'http://100.64.1.2:48731',redirect:'error'}]);
  await assert.rejects(net.relay({...peer,id:'changed'},cmd,{ip:'100.64.1.1'}));
  assert.equal(calls.length,1);
});
test('Control endpoints require the right host, origin and app header',async t=>{
  const serve=async(ip)=>{
    const server=http.createServer(handler(ip));
    await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
    t.after(()=>server.close());
    return server.address().port;
  };
  const local=await serve('127.0.0.1'),remote=await serve('100.64.1.2');
  function call(port,headers={},path='/control'){
    return new Promise((resolve,reject)=>{
      const req=http.request({host:'127.0.0.1',port,method:'POST',path,
        headers:{Host:'127.0.0.1:48731',Origin:'http://127.0.0.1:48731','Content-Type':'application/json','X-KeyGlow':'1',...headers}},
        res=>{res.resume();resolve(res.statusCode)});
      req.on('error',reject);req.end(JSON.stringify({target:'here',cmd:{action:'detect'}}));
    });
  }
  assert.equal(await call(local),200);
  assert.equal(await call(local,{Origin:'https://example.org'}),403);
  assert.equal(await call(local,{Host:'localhost'}),403);
  assert.equal(await call(local,{'X-KeyGlow':''}),403);
  assert.equal(await call(remote,{Host:'100.64.1.2:48731',Origin:'http://100.64.1.2:48731'}),403);
  assert.equal(await call(remote,{},'/settings'),403);
});
