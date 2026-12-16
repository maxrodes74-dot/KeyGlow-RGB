'use strict';
// The native and cross-platform apps read the same model and effect tables.
const fs = require('node:fs');
const path = require('node:path');
const source = name => fs.readFileSync(path.join(__dirname, '..', 'Sources', name + '.swift'), 'utf8');
const pattern = /KeychronModel\(productID: (0x[\da-f]+), name: "([^"]+)", variant: "(\w+)", lights: (\d+), rows: (\d+), columns: (\d+), unitsWide: ([\d.]+),\s*keys: "([^"]+)"\)/gi;
const models = Array.from(source('KeychronModels').matchAll(pattern), m => {
  const [, pid, name, variant, count, rows, cols, width, data] = m;
  const keys = data.split(' ').map(spec => {
    const [id, label, row, col, led, usage, left, w] = spec.split(':');
    return {id, label, row:+row, col:+col, led:+led, usage:+usage, x:left/100, w:w/100};
  });
  return {pid:+pid, name, variant, count:+count, rows:+rows, cols:+cols, width:+width, keys};
});
const effects = Array.from(source('OwnEffects').matchAll(/OwnEffect\(id: (\d+), name: "([^"]+)", about: "([^"]+)"/g),
  ([,id,name,about]) => ({id:+id,name,about}));
if (!models.some(m => m.pid === 0x1210) || effects.length !== 15) throw Error('Check the Swift keyboard tables.');
function matches(model, rows) {
  const wanted = Array.from({length:model.rows}, () => Array(model.cols).fill(255));
  for (const key of model.keys) {
    if (!wanted[key.row] || key.col >= model.cols || key.led >= model.count) return false;
    wanted[key.row][key.col] = key.led;
  }
  return wanted.every((row,r) => row.every((led,c) => rows[r]?.[c] === led));
}
module.exports = { models, effects, matches };
