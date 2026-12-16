'use strict';
// Deliberately separate from npm test. Requires the real board and a present operator.
const assert = require('node:assert/strict');
const {open,read,change,restore} = require('./keyboard');
if (!process.argv.includes('--live')) throw Error('Pass --live to temporarily change the lights.');
const b = open();
try {
  const s = read(b);
  const set = command => {change(b,{pid:s.pid,...command});return read(b)};
  console.log(b.model.name, b.transport, b.model.count, 'lights');
  try {
    const level = s.level>90 ? s.level-30 : 130;
    if (s.mode) assert(Math.abs(set({action:'level', value:level}).level-level)<=4);
    for(const mode of [1,2,5,10,20,22,0,1]) {
      const actual = set({action:'effect',mode,color:[143,240],speed:114});
      assert.equal(actual.mode,mode);
      if (mode) assert.equal(actual.speed,114);
      console.log('Read back effect',mode);
    }
    const keys = b.model.keys.map((_,i)=>i===0?null:[i*3%256,200]);
    const result=set({action:'paint',keys,dark:19,color:[115,255],speed:80,breathe:false});
    assert.equal(result.mode,24);
    assert.deepEqual(result.regions,keys.map(k=>k?0:1));
    assert.deepEqual(result.colors,keys.flatMap(k=>k?[...k,255]:[0,0,0]));
    assert.equal(result.layers[1][0],19);
    console.log('Verified all key colors and regions');
  } finally {
    restore(b,s);
    assert.deepEqual(read(b),s);
    console.log('Restored and verified the complete starting state.');
  }
} finally {b.close()}
