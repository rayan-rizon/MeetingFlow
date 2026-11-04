import { parseJudgeResponse } from './judge.mjs';

export function parseBatchVerdicts(text, identifiers) {
  const clean=text.trim().replace(/^```(?:json)?\s*|\s*```$/g,'');
  const rows=JSON.parse(clean).verdicts;
  if (!Array.isArray(rows) || rows.length!==identifiers.length) throw new Error('Missing batch verdicts');
  const wanted=new Set(identifiers), seen=new Set();
  return rows.map(row=>{
    if (!wanted.has(row.id) || seen.has(row.id)) throw new Error('Unknown or duplicate judge identifier');
    seen.add(row.id);
    return {...parseJudgeResponse(JSON.stringify(row)),id:row.id};
  });
}

export function trialSummary(rows, expectedTrials, expectedScenarios=[]) {
  const groups=Map.groupBy(rows,row=>row.scenario);
  for(const id of expectedScenarios)if(!groups.has(id))groups.set(id,[]);
  const complete=group=>group.length===expectedTrials&&new Set(group.map(row=>row.trial)).size===expectedTrials;
  return {total:rows.length,trialPasses:rows.filter(row=>row.passed).length,
    scenarios:groups.size,allTrialsPassed:[...groups.values()].filter(group=>complete(group)&&group.every(row=>row.passed)).length,
    incomplete:[...groups.values()].filter(group=>!complete(group)).length};
}
