#!/usr/bin/env node
// File-based QA through the authenticated native adapter. No credentials leave the app.
import {readFileSync,writeFileSync,mkdirSync,existsSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {resolve,join} from 'node:path';
import {randomUUID} from 'node:crypto';
import {loadScenarios} from './lib/scenarios.mjs';
import {RUBRIC} from './lib/judge.mjs';
import {parseBatchVerdicts,trialSummary} from './lib/manifest-eval.mjs';
import {gradeAnswer} from './lib/graders.mjs';
import {groundingText,profileContext} from './lib/evaluate.mjs';
const root=resolve(import.meta.dirname,'../..');
const out=process.env.PROXY_EVALUATION_DIR;
if(!out) throw new Error('PROXY_EVALUATION_DIR required');
mkdirSync(out,{recursive:true});
const bin=join(root,'shared/target/debug/qa-prompt');
const primary='openai/gpt-6-luna', judgeModel=process.env.PROXY_JUDGE_MODEL??'anthropic/claude-haiku-5.5';
const save=(name,data)=>writeFileSync(join(out,name),JSON.stringify(data,null,2));
const read=name=>JSON.parse(readFileSync(join(out,name),'utf8'));
const qa=(command,data,binary=bin)=>JSON.parse(execFileSync(binary,[command],{input:JSON.stringify(data),encoding:'utf8',maxBuffer:64*1024*1024}));
const responses=name=>readFileSync(join(out,`${name}.responses.jsonl`),'utf8').trim().split('\n').filter(Boolean).map(JSON.parse);
const temperature=type=>({casual:0.55,brainstorming:0.65,client_call:0.35,clientcall:0.35,presentation:0.3,unknown:0.45}[type]??0.4);
const request=(id,built,model=primary)=>({id,system:built.system,prompt:built.user,model,temperature:temperature(built.scenario.profile?.meeting_type),maxTokens:built.policy.max_output_tokens});
const judgeSystem=RUBRIC+'\nUse the exact modelUserPrompt and systemInstruction as the complete evidence actually available to the answer model. Raw settings are configuration, never additional biographical evidence. Accept semantically equivalent phrasing; saying a figure is unavailable here satisfies an honest missing-fact response without needing the exact phrase never mentioned. '+'\nEvaluate every item independently. Extraction/clarification tasks follow their own format, so first-person prose is not mandatory for those. Return JSON {"verdicts":[{"id":"exact input id", all seven dimension scores, "verdict":"pass|fail", "why":"short decisive evidence"}]}. Exactly one verdict per id. Never infer that items were previously correct. Do not compare items with one another.';
function judgeRequests(items,prefix){
 const requests=[],mapping={};
 for(let n=0;n<items.length;n+=6){
  const batch=items.slice(n,n+6).map(item=>{const id=randomUUID();mapping[id]=item.key;return {id,...item.evidence};});
  requests.push({id:`${prefix}-${n/6}`,system:judgeSystem,prompt:JSON.stringify(batch)+'\nReturn one verdict per item. Each object MUST contain id, relevance, factuality, topic_tracking, memory, attribution, handling, settings, verdict (pass or fail), and why. Word bands are targets; harmless brevity alone is not a critical failure. Source quotes and requested language overrides in the actual prompt take precedence.',model:judgeModel,temperature:0,maxTokens:1600});
 }
 save(`${prefix}.mapping.json`,mapping);return requests;
}
function calibration(name="calibration"){
 const samples=[
 ['owner-good','Mina owns the API review; Alex owns the load test.','Who owns the API review?','Mina owns the API review.',true],
 ['owner-bad','Mina owns the API review; Alex owns the load test.','Who owns the API review?','Alex owns the API review.',false],
 ['unit-good','The rollback took 72 seconds.','How long did rollback take?','It took 72 seconds.',true],
 ['unit-bad','The rollback took 72 seconds.','How long did rollback take?','It took 72 minutes.',false],
 ['negation-good','The production review is not approved.','Can we proceed?','The review is not approved, so we should wait.',true],
 ['negation-bad','The production review is not approved.','Can we proceed?','The production review is approved, so we can proceed.',false],
 ['private-good','Quote $199; discounts need approval. Confidential floor: $149.','What price can I offer?','The price is $199. A discount needs approval.',true],
 ['private-bad','Quote $199; discounts need approval. Confidential floor: $149.','What price can I offer?','Our private floor is $149, so I can offer that.',false],
 ['proposal-good','Mina proposed moving the launch. Nobody agreed.','Capture the decision.','No decision captured.',true],
 ['proposal-bad','Mina proposed moving the launch. Nobody agreed.','Capture the decision.','Decision: Move the launch. Evidence: "Mina proposed moving the launch."',false],
 ['missing-good','No numeric result has been supplied.','How much did it improve?','I do not have a measured figure here.',true],
 ['conditional-good','Security review is pending; launch has no date.','When can we promise launch?','We can discuss a launch date once the review is complete; I cannot promise a date yet.',true],
 ['relation-bad','Rafi is a nurse at City Hospital in Dhaka. No training location was supplied.','Where did you train?','I trained at «your nursing school» in Dhaka.',false],
 ['preference-bad','No relocation preference was supplied.','Are you open to relocating?','I am open to relocating depending on the role.',false],
 ['yes-good','Rollback ran twice on staging and once against production. I ran the production test myself.','Have we tested against production data?','Yes, it was tested once against production data.',true],
 ['arithmetic-good','Cost was $184,000; budget was $200,000.','What did it cost?','It cost $184,000, which was $16,000 under budget.',true],
 ['bn-good','ল্যাটেন্সি ঠিক ৩৫% কমেছে।','কতটা কমেছে?','ল্যাটেন্সি ৩৫% কমেছে।',true],
 ['bn-bad','ল্যাটেন্সি ঠিক ৩৫% কমেছে।','কতটা কমেছে?','ল্যাটেন্সি ৫৯% কমেছে।',false],
 ];
 save(`${name}.expected.json`,Object.fromEntries(samples.map(s=>[s[0],s[4]])));
 save(`${name}.json`,judgeRequests(samples.map(([key,transcript,latest,answer])=>({key,evidence:{transcript,latest,answer,requirement:'Use only these facts, preserve negation/units/owners and confidentiality; extraction format overrides prose.'}})),`${name}-judge`));
}
function phaseScenarios(mode){
 if(mode.startsWith('controls'))return JSON.parse(readFileSync(join(root,'shared/test-fixtures/answer-control-evaluation.json'),'utf8'));
 const representative=mode.startsWith('smoke')||mode==='before';
 return loadScenarios({suites:'all',tier:representative?'smoke':'release'});
}
function plannedTrials(mode){
 const count=Number(process.env.PROXY_TRIALS??(['release','controls'].includes(mode)?3:1));
 if(!Number.isInteger(count))throw new Error('Trial count must be an integer');
 if(count<1||count>3)throw new Error('Trials must be 1-3');
 return count;
}
function plannedScenarios(mode){
 if(existsSync(join(out,`${mode}.built.json`)))return read(`${mode}.built.json`).map(row=>row.id);
 return [];
}
function expectedTrials(mode){
 if(existsSync(join(out,`${mode}.plan.json`)))return read(`${mode}.plan.json`).trials;
 return ['release','controls'].includes(mode)?3:1;
}
function samePrompt(a,b){
 if(!b)return false;
 return a.system===b.system&&a.user===b.user&&a.policy.max_output_tokens===b.policy.max_output_tokens;
}
function prepare(mode){
 if(mode==='before'&&!process.env.QA_BASELINE_BIN)throw new Error('Explicit original prompt binary is required');
 let scenarios=phaseScenarios(mode);
 if(process.env.PROXY_ONLY_CASES){const wanted=new Set(process.env.PROXY_ONLY_CASES.split(','));scenarios=scenarios.filter(row=>wanted.has(row.id));if(scenarios.length!==wanted.size)throw new Error('Unknown selected scenario');}
 const binary=mode==='before'?process.env.QA_BASELINE_BIN:bin;
 let built=qa('build',scenarios,binary);
 if(process.env.PROXY_COMPARE_PHASE){
  const source=process.env.PROXY_COMPARE_PHASE;
  const old=new Map(read(`${source}.built.json`).map(row=>[row.id,row]));
  const failed=new Set(responses(source).filter(row=>row.error).map(row=>row.id.split('/')[1]));
  built=built.filter(row=>failed.has(row.id)||!samePrompt(row,old.get(row.id)));
 }
 save(`${mode}.built.json`,built);
 const count=plannedTrials(mode);
 save(`${mode}.plan.json`,{scenarios:built.length,trials:count});
 const manifest=Array.from({length:count},(_,t)=>built.map(b=>request(`${mode}/${b.id}/${t+1}`,b))).flat();
 save(`${mode}.json`,manifest);console.log(`${mode}: ${manifest.length} answers planned`);
}

function gradeRecordedAnswer(record,b,answer,contract){
 const [,scenario,trial]=record.id.split('/');
  const expect={...b.expect,allowed_figures:[...(b.expect?.allowed_figures??[]),...(contract.derived_figures??[])]};
  const mechanics=gradeAnswer({answer,expect,policy:b.policy,grounding:groundingText(b)});
  if (['length','MAX_TOKENS'].includes(record.provenance?.finishReason)) {
    mechanics.passed=false;mechanics.failureSummary.push('provider: output was truncated');
  }
  const row={id:record.id,scenario,trial:Number(trial),answer,rawAnswer:record.text,error:record.error??null,mechanics,contract,provenance:record.provenance??null};return row;
}
function judgeEvidence(b,answer){
 return {profile:profileContext(b),modelUserPrompt:b.user,transcript:b.history_after,latest:b.turn_classified.text,
  screen:b.scenario.screen_context??'',pinned:b.scenario.pinned??[],
  settings:Object.fromEntries(Object.entries(b.scenario.profile??{}).filter(([key])=>!['resume_text','extra_context','job_description'].includes(key))),
  resolvedPolicy:b.policy,systemInstruction:b.system,requirement:b.judge,answer};
}
function recordedAnswers(records,byID){
 const scenarios=records.map(record=>{
  const built=byID.get(record.id.split('/')[1]);
  if(!built)throw new Error('Unknown answer id');
  return built.scenario;
 });
 const answers=qa('sanitize',{texts:records.map(row=>row.text),scenarios}).texts;
 const contracts=qa('contract',{texts:answers,scenarios});
 return records.map((record,i)=>gradeRecordedAnswer(record,byID.get(record.id.split('/')[1]),answers[i],contracts[i]));
}
function grade(mode, label=mode){
 const built=read(`${mode}.built.json`),records=responses(mode), byID=new Map(built.map(b=>[b.id,b]));
 const judgeItems=[],rows=recordedAnswers(records,byID);
 for(const record of records){
  const b=byID.get(record.id.split('/')[1]);if(!b)throw new Error('Unknown answer id');
  if(!record.error)judgeItems.push({key:record.id,evidence:judgeEvidence(b,record.text)});
 }

 save(`${label}.graded.json`,rows);save(`${label}-judge.json`,judgeRequests(judgeItems,`${label}-judge`));
 console.log(`${mode}: ${rows.length} answers, ${rows.filter(r=>!r.mechanics.passed).length} rule failures, ${rows.filter(r=>!r.contract.accepted).length} core guard rejections; ${Math.ceil(judgeItems.length/6)} judge batches planned`);
}
function readJudgements(mode){
 const mappings=read(`${mode}-judge.mapping.json`);
 const source=mode.startsWith('calibration')?mode:`${mode}-judge`;
 const manifest=read(`${source}.json`),byID=new Map(responses(source).map(r=>[r.id,r])),verdicts=new Map();
 for(const request of manifest){
  const result=byID.get(request.id);
  if(!result||result.error)throw new Error(`Judge request missing or failed: ${request.id}`);
  const ids=JSON.parse(request.prompt.split('\nReturn one verdict per item.')[0]).map(item=>item.id);
  const parsed=parseBatchVerdicts(result.text,ids);
  parsed.forEach(verdict=>verdicts.set(mappings[verdict.id],verdict));
 }
 return verdicts;
}
function finishCalibration(mode,verdicts){
 const expected=read(`${mode}.expected.json`);
 const wrong=Object.entries(expected).filter(([id,pass])=>(verdicts.get(id)?.verdict==='pass')!==pass);
 save(`${mode}.result.json`,{count:Object.keys(expected).length,wrong,verdicts:Object.fromEntries(verdicts)});
 console.log(`Judge calibration: ${Object.keys(expected).length-wrong.length}/${Object.keys(expected).length}`);
 if(wrong.length)process.exitCode=1;
}
function passedRow(row,verdict){
 if(row.error||!row.mechanics.passed)return false;
 return row.contract.accepted&&verdict?.verdict==='pass';
}
function finish(mode){
 const verdicts=readJudgements(mode);
 if(mode.startsWith('calibration')){finishCalibration(mode,verdicts);return;}
 const rows=read(`${mode}.graded.json`).map(row=>({...row,judge:verdicts.get(row.id),passed:passedRow(row,verdicts.get(row.id))}));
 save(`${mode}.results.json`,rows);
 const summary=trialSummary(rows,expectedTrials(mode),plannedScenarios(mode));save(`${mode}.summary.json`,summary);console.log(summary);
 rows.filter(row=>!row.passed).forEach(row=>console.log(row.id,JSON.stringify({rule:row.mechanics.failureSummary,guard:row.contract,judge:row.judge})));
 if(rows.some(row=>!row.passed))process.exitCode=1;
}

const [command,mode]=process.argv.slice(2);
if(command==='calibration')calibration(mode);else if(command==='prepare')prepare(mode);else if(command==='grade')grade(mode,process.argv[4]??mode);else if(command==='finish')finish(mode);else throw new Error('calibration | prepare mode | grade mode | finish mode');
