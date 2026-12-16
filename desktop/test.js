'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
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
test('Sharing rejects LAN addresses and unidentified computers',async()=>{
  assert(!net.valid('127.0.0.1'));assert(!net.valid('192.168.1.2'));
  assert(!net.valid('100.128.1.2'));assert(net.valid('100.64.1.2'));
  assert.equal(await net.verify('100.64.1.2',undefined),false);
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
