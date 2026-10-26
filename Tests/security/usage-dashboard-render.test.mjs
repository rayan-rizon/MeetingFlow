/** Render the real server page against a bounded RPC response, with no login or network. */
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createRequire } from 'node:module';
import { mkdtemp, mkdir, rm } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
const root = fileURLToPath(new URL('../../', import.meta.url));
const web = path.join(root, 'web');
const require = createRequire(path.join(web, 'package.json'));
const { build } = require('esbuild');
const { renderToStaticMarkup } = require('react-dom/server');
const fixtures = { snapshot: { user: { id: 'test-user' }, plan: { credit_limit: 1000, name: 'Pro' }, usage: { total_credits: 15, total_requests: 8 }, packCredits: 40 },
  dashboard: { groups: [], latest: [] }, calls: [] };
const fixtureKey = '__meetingFlowUsageRenderFixture';
globalThis[fixtureKey] = fixtures;
await mkdir(path.join(web, 'node_modules/.cache'), { recursive: true });
const temporary = await mkdtemp(path.join(web, 'node_modules/.cache/mf-usage-render-'));
try {
  await build({ entryPoints: [path.join(web, 'app/dashboard/usage/page.tsx')], outfile: path.join(temporary, 'page.cjs'),
    bundle: true, platform: 'node', format: 'cjs', packages: 'external', alias: { '@': web }, jsx: 'automatic',
    plugins: [{ name: 'usage-fixtures', setup(b) {
      b.onResolve({ filter: /^@\/lib\/(account|supabase\/server)$/ }, args => ({ path: args.path, namespace: 'fixture' }));
      b.onLoad({ filter: /.*/, namespace: 'fixture' }, args => ({ contents: args.path.endsWith('account')
        ? `export const getAccountSnapshot=async()=>globalThis.${fixtureKey}.snapshot;export const packExpiryHint=()=>'Valid 30 days';`
        : `export const createClient=async()=>({rpc:async(name,args)=>{globalThis.${fixtureKey}.calls.push({name,args});return {data:globalThis.${fixtureKey}.dashboard,error:null}}});`, loader: 'js' }));
    } }], logLevel: 'silent' });
  const Page = require(path.join(temporary, 'page.cjs')).default;
  test('complete totals and historical capability merging render with only twelve recent rows', async () => {
    const day = new Date().toISOString().slice(0, 10);
    fixtures.dashboard = { groups: [
      { day, request_type: 'gemini_stream', requests: 1500, credits: 100, duration_seconds: 60, tokens_out: 1000, last_at: new Date().toISOString() },
      { day, request_type: 'openrouter_stream', requests: 1005, credits: 200, duration_seconds: 120, tokens_out: 2000, last_at: new Date().toISOString() },
    ], latest: Array.from({ length: 12 }, (_, i) => ({ id: `log-${i}`, request_type: 'openrouter_stream', credit_cost: 1, duration_seconds: 1, tokens_in: 1, tokens_out: 1, created_at: new Date().toISOString() })) };
    const html = renderToStaticMarkup(await Page());
    assert.match(html, /300\.0/); assert.ok(html.includes('2.5K requests recorded'), 'all 2505 requests must contribute to the total');
    assert.match(html, /Live answers/); assert.match(html, /Latest requests/);
    assert.match(html, /Monthly credits/); assert.match(html, /Current plan/);
    assert.equal((html.match(/class="mf-row-nudge flex min-w-0|class="mf-row-nudge flex items-center justify-between/g) ?? []).length, 12);
    assert.equal(fixtures.calls.length, 1); assert.equal(fixtures.calls[0].name, 'get_my_usage_dashboard');
  });
  test('empty usage preserves onboarding, allowance and pack balance', async () => {
    fixtures.dashboard = { groups: [], latest: [] };
    const html = renderToStaticMarkup(await Page());
    assert.match(html, /No requests in this window/); assert.match(html, /Nothing recorded yet/);
    assert.match(html, /Pack balance/); assert.match(html, /Pro/);
  });
} finally {
  // node:test invokes registered tests after this module is evaluated; the
  // required page is already in memory, so removing the bundle is safe.
  await rm(temporary, { recursive: true, force: true });
}
