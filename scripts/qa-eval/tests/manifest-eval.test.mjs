import test from 'node:test';
import assert from 'node:assert/strict';
import { parseBatchVerdicts, trialSummary } from '../lib/manifest-eval.mjs';
import { DIMENSIONS } from '../lib/judge.mjs';
const verdict = (id) => ({id, ...Object.fromEntries(DIMENSIONS.map(d=>[d,5])), verdict:'pass', why:'Matches the supplied evidence.'});
test('batch judging requires one complete verdict per requested identifier',()=>{
 assert.throws(()=>parseBatchVerdicts(JSON.stringify({verdicts:[verdict('a')]}),['a','b']));
 assert.throws(()=>parseBatchVerdicts(JSON.stringify({verdicts:[verdict('a'),verdict('a')]}),['a','b']));
 assert.throws(()=>parseBatchVerdicts(JSON.stringify({verdicts:[{...verdict('a'), factuality:null}]}),['a']));
 assert.equal(parseBatchVerdicts(JSON.stringify({verdicts:[{...verdict('a'), factuality:1}]}),['a'])[0].verdict,'fail');
});
test('repeat reliability cannot turn one failed or missing trial into a pass',()=>{
 const rows=[{scenario:'a',trial:1,passed:true},{scenario:'a',trial:2,passed:false},{scenario:'a',trial:3,passed:true},{scenario:'b',trial:1,passed:true}];
 const result=trialSummary(rows,3);
 assert.equal(result.allTrialsPassed,0);
 assert.equal(result.incomplete,1);
 assert.equal(result.trialPasses,3);
});
test('duplicate trials and wholly absent scenarios cannot satisfy the release plan',()=>{
 const rows=[{scenario:'a',trial:1,passed:true},{scenario:'a',trial:1,passed:true},{scenario:'a',trial:1,passed:true}];
 const result=trialSummary(rows,3,['a','b']);
 assert.equal(result.allTrialsPassed,0);
 assert.equal(result.incomplete,2);
 assert.equal(result.scenarios,2);
});
