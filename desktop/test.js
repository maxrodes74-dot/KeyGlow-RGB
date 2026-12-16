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
