import { partition } from './retention.mjs';
import assert from 'node:assert/strict';

// Independent check by suffix protection and whole-round pattern matching.
function oracle(s, keep, cap) {
  const groups = s.match(/U[AT]*/g) ?? [];
  const selected = groups.filter(g => g.includes('A')).length - keep;
  const open = groups.length > 0 && !groups.at(-1).includes('A');
  if (!groups.length || (!keep && !open) || selected <= 0) return '';
  let prefix = s.split('U')[0], count = 0;
  for (const g of groups) {
    if (count === selected || !g.includes('A') || prefix.length + g.length > cap) break;
    prefix += g;
    count++;
  }
  return count ? prefix : '';
}

let checked = 0, nonempty = 0;
function visit(s) {
  for (const keep of [0,1,2]) for (const cap of [0,2,5,500]) {
    const x = partition(s,keep,cap);
    assert.equal(x.summarize,oracle(s,keep,cap),JSON.stringify({s,keep,cap}));
    assert.equal(x.summarize+x.retain,s);
    assert.ok(x.summarize.length <= cap);
    if (x.summarize) nonempty++;
    checked++;
  }
  if (s.length < 7) for (const r of 'UAT') visit(s+r);
}
visit('');
console.log(JSON.stringify({checked,nonempty}));
