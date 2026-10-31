/** Exercise actual admin actions and account reads with isolated service failures. */
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createRequire } from 'node:module';
import { mkdir, mkdtemp, rm } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
const web = fileURLToPath(new URL('../../web/', import.meta.url));
const require = createRequire(path.join(web, 'package.json'));
const { build } = require('esbuild');
// A fresh `npm ci` has no node_modules/.cache until some tool writes one.
await mkdir(path.join(web, 'node_modules/.cache'), { recursive: true });
const temp = await mkdtemp(path.join(web, 'node_modules/.cache/mf-panel-errors-'));
const fixture = { role: 'admin', result: { data: { id: 'record' }, error: null }, calls: [], paths: [], serviceError: null };
globalThis.__mfPanelErrors = fixture;
const client = {
  auth: { getUser: async () => ({ data: { user: { id: 'account', email: 'qa@example.com' } } }) },
  functions: { invoke: async (...args) => { fixture.calls.push(args); return fixture.result; } },
  rpc: (name, args) => {
    fixture.calls.push([name, args]);
    const result = name === 'get_service_status' ? { data: [], error: fixture.serviceError } : name === 'get_my_credit_status' ? { data: null, error: null } : fixture.result;
    return Object.assign(Promise.resolve(result), { maybeSingle: async () => result });
  },
  from: (table) => {
    const result = fixture.accountRead ? { data: table === 'subscription_plans' ? [] : null, error: null } : fixture.result;
    const chain = Object.assign(Promise.resolve(result), Object.fromEntries(['select', 'eq', 'order', 'limit', 'maybeSingle', 'insert', 'update'].map(name => [name, (...args) => { fixture.calls.push([table, name, ...args]); return chain; }])));
    return chain;
  },
};
fixture.client = client;
try {
  await build({ entryPoints: { actions: path.join(web, 'app/admin/actions.ts'), account: path.join(web, 'lib/account.ts') }, outdir: temp,
    bundle: true, platform: 'node', format: 'cjs', packages: 'external', alias: { '@': web }, logLevel: 'silent',
    plugins: [{ name: 'isolated-services', setup(b) {
      // next/headers is stubbed too: outside a request, cookies() throws, and account.ts reads a debug cookie outside production.
      b.onResolve({ filter: /^@\/lib\/(admin|supabase\/server)$|^next\/(cache|headers)$/ }, args => ({ path: args.path, namespace: 'fixture' }));
      b.onLoad({ filter: /.*/, namespace: 'fixture' }, () => ({ contents: `export const requireAdmin=async()=>({role:globalThis.__mfPanelErrors.role}); export const createClient=async()=>globalThis.__mfPanelErrors.client; export const revalidatePath=(p)=>globalThis.__mfPanelErrors.paths.push(p); export const cookies=async()=>({get:()=>undefined});`, loader: 'js' }));
    } }] });
  const actions = require(path.join(temp, 'actions.js'));
  const { getAccountSnapshot } = require(path.join(temp, 'account.js'));
  const idle = { status: 'idle', message: '' };
  const id = '123e4567-e89b-42d3-a456-426614174000';
  const form = values => { const data = new FormData(); for (const [k,v] of Object.entries(values)) data.set(k, String(v)); return data; };
  const reset = () => { fixture.role = 'admin'; fixture.accountRead = false; fixture.calls = []; fixture.paths = []; fixture.result = { data: { id }, error: null }; };

  test('invalid fields never reach mutations and identify the exact recovery field', async () => {
    for (const [name, input, field] of [
      ['inviteUser', { email: 'not-email' }, 'email'],
      ['setUserPlan', { user_id: id, plan_id: '' }, 'plan_id'],
      ['setUserRole', { user_id: id, role: 'owner' }, 'role'],
      ['updatePlan', { id: 'pro', credit_limit: -2 }, 'credit_limit'],
      ['updatePlan', { id: 'pro', burst_capacity: 3, burst_refill_per_min: 5 }, 'burst_refill_per_min'],
      ['updateCreditPack', { id: 'pack', credits: 0, price_usd_cents: 100 }, 'credits'],
      ['createPromoCode', { code: 'x', discount_percent: 20 }, 'code'],
      ['createPromoCode', { code: 'VALID', discount_percent: 101 }, 'discount_percent'],
    ]) {
      reset();
      const result = await actions[name](idle, form(input));
      assert.equal(result.status, 'error', name);
      assert.ok(result.fieldErrors[field], name);
      assert.equal(fixture.calls.length, 0, name);
    }
  });

  test('plan and pack dollar forms submit exact cents to billing', async () => {
    reset(); fixture.result = { data: { published: true }, error: null };
    const saved = await actions.updatePlan(idle, form({ id: 'pro', price_usd: '14.99', price_usd_annual: '149.99', credit_limit: 2500, burst_capacity: 45, burst_refill_per_min: 40, pricing_revision: 2 }));
    assert.equal(saved.status, 'success');
    assert.equal(fixture.calls[0][0], 'admin-billing');
    assert.equal(fixture.calls[0][1].body.plan.price_usd_cents, 1499);
    assert.equal(fixture.calls[0][1].body.plan.price_usd_annual_cents, 14999);
    reset();
    assert.equal((await actions.updateCreditPack(idle, form({ id: 'boost', price_usd: '4.99', credits: 660 }))).status, 'success');
    assert.equal(fixture.calls[0][1].p_price_usd_cents, 499);
    reset();
    const invalid = await actions.updatePlan(idle, form({ id: 'pro', price_usd: '14.999', price_usd_annual: '149.99' }));
    assert.ok(invalid.fieldErrors.price_usd);
    assert.equal(fixture.calls.length, 0);
  });

  test('support users get a useful permission hint without a mutation', async () => {
    reset(); fixture.role = 'support';
    for (const action of Object.values(actions)) {
      const result = await action(idle, form({}));
      assert.match(result.message, /read-only.*Ask an admin/);
    }
    assert.equal(fixture.calls.length, 0);
  });

  test('promo duplicates, failed toggles and missing records never report success', async () => {
    reset();
    const original = console.error; console.error = () => {};
    try {
      fixture.result = { data: null, error: { code: '23505', message: 'private database details' } };
      const duplicate = await actions.createPromoCode(idle, form({ code: 'EXISTS', discount_percent: 20 }));
      assert.match(duplicate.fieldErrors.code, /already exists/);
      fixture.result = { data: null, error: { code: '42501', message: 'private denied policy' } };
      const failed = await actions.togglePromoCode(idle, form({ id, next_active: false }));
      assert.equal(failed.status, 'error'); assert.equal(failed.code, '42501'); assert.ok(failed.reference);
      assert.doesNotMatch(failed.message, /private/); assert.equal(fixture.paths.length, 0);
      fixture.result = { data: null, error: null };
      const missing = await actions.togglePromoCode(idle, form({ id, next_active: false }));
      assert.equal(missing.status, 'error'); assert.equal(missing.code, 'RECORD_NOT_FOUND');
      fixture.result = { data: { id }, error: null };
      const success = await actions.togglePromoCode(idle, form({ id, next_active: false }));
      assert.equal(success.status, 'success'); assert.match(success.message, /disabled/);
      assert.deepEqual(fixture.paths, ['/admin/promo-codes']);
    } finally { console.error = original; }
  });

  test('service-status read failures preserve the dashboard and remain distinct from healthy', async () => {
    reset(); fixture.accountRead = true;
    const original = console.error; console.error = () => {};
    try {
      fixture.serviceError = { message: 'service status unavailable' };
      const unknown = await getAccountSnapshot();
      assert.equal(unknown.serviceStatus, null); assert.equal(unknown.user.id, 'account');
      fixture.serviceError = null;
      const healthy = await getAccountSnapshot();
      assert.deepEqual(healthy.serviceStatus, []);
    } finally { console.error = original; }
  });

  test('support links are gated by traceable support eligibility', async () => {
    const [recovery, actionResult, winSettings, winViewModel, winXaml, adminError] = await Promise.all([
      readFile(path.join(web, 'components/app/recovery-notice.tsx'), 'utf8'),
      readFile(path.join(web, 'components/console/action-result.tsx'), 'utf8'),
      readFile(path.join(web, '../windows/MeetingFlow.WinUI/Services/Infrastructure/ErrorPresentation.cs'), 'utf8'),
      readFile(path.join(web, '../windows/MeetingFlow.WinUI/ViewModels/SettingsViewModel.cs'), 'utf8'),
      readFile(path.join(web, '../windows/MeetingFlow.WinUI/Views/SettingsWindow.xaml'), 'utf8'),
      readFile(path.join(web, 'app/admin/error.tsx'), 'utf8'),
    ]);
    assert.match(recovery, /failure\.support === true/);
    assert.match(actionResult, /state\.support === true/);
    assert.match(winSettings, /ShouldContactBillingSupport/);
    assert.match(winViewModel, /CanContactBillingSupport/);
    assert.match(winXaml, /ViewModel\.CanContactBillingSupport/);
    assert.match(adminError, /error\.digest \? <a href="\/contact"/);
  });
} finally { await rm(temp, { recursive: true, force: true }); }
