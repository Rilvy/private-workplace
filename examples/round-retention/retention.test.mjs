import test from 'node:test';
import assert from 'node:assert/strict';
import { partition } from './retention.mjs';
test('complete rounds',()=>assert.deepEqual(partition('UATAUAU'), {summarize:'UATA',retain:'UAU'}));
test('unanswered latest user',()=>assert.equal(partition('UAUT',0).retain,'UT'));
test('an incomplete intermediate round blocks later progress',()=>assert.equal(partition('UAUTUAUA').summarize,'UA'));
test('historical zero without an open request keeps all',()=>assert.equal(partition('UAUA',0).summarize,''));
test('one oversized round stalls the batch',()=>assert.equal(partition('U'+'T'.repeat(499)+'AUA').summarize,''));
test('leading tools count against the cap',()=>assert.equal(partition('TUAUA',1,2).summarize,''));
test('reject unsupported inputs',()=>{
  for (const args of [['X'],['UA',-1],['UT',0,1.5],[{}]]) assert.throws(()=>partition(...args));
});
