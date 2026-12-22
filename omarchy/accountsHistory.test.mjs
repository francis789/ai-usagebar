import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

const source = fs
  .readFileSync(new URL('./AccountsHistory.js', import.meta.url), 'utf8')
  .replace(/^\s*\.pragma\s+library\s*\n/, '');

const ctx = vm.createContext({});
vm.runInContext(source, ctx);

const plain = value => JSON.parse(JSON.stringify(value));

// Rename never alters the canonical ID, key, or aliases.
{
  const initial = {
    version: 1,
    activeId: 'acct:6f420299ee105251',
    accounts: {
      'acct:6f420299ee105251': {
        id: 'acct:6f420299ee105251',
        aliases: ['acct:3600ab8e22698db8'],
        label: 'antigo',
        plan: 'Antigravity',
        accountType: 'pro',
        session_pct: 10,
        session_reset: '2026-12-22T17:16:08+00:00',
        weekly_pct: 88,
        weekly_reset: '2026-12-27T11:35:01+00:00',
        tp_session_pct: 0,
        tp_session_reset: null,
        tp_weekly_pct: 0,
        tp_weekly_reset: null,
        resetLocal: false,
        updatedAt: '2026-12-21T15:21:39.022Z',
      },
    },
  };

  const renamed = ctx.renameAccount(initial, 'acct:6f420299ee105251', 'francisrocha999');
  assert.equal(renamed.changed, true);
  assert.deepEqual(Object.keys(renamed.state.accounts), ['acct:6f420299ee105251']);
  assert.equal(renamed.state.accounts['acct:6f420299ee105251'].id, 'acct:6f420299ee105251');
  assert.equal(renamed.state.accounts['acct:6f420299ee105251'].label, 'francisrocha999');
  assert.deepEqual(plain(renamed.state.accounts['acct:6f420299ee105251'].aliases), ['acct:3600ab8e22698db8']);
  assert.equal(renamed.state.activeId, 'acct:6f420299ee105251');

  // Subsequent merge with the original ID updates the same tab.
  const merged = ctx.mergeActiveSnapshot(
    renamed.state,
    JSON.stringify({
      account: 'acct:6f420299ee105251',
      plan: 'Antigravity',
      session_pct: 15,
      session_reset: '2026-12-22T18:00:00+00:00',
      weekly_pct: 89,
      weekly_reset: '2026-12-27T11:35:01+00:00',
    }),
    '2026-12-22T13:00:00.000Z',
  );
  assert.equal(Object.keys(merged.state.accounts).length, 1);
  assert.equal(merged.state.accounts['acct:6f420299ee105251'].label, 'francisrocha999');
  assert.equal(merged.state.activeId, 'acct:6f420299ee105251');
}

// New token fingerprint matching a unique active weekly_reset links via alias instead of creating a duplicate tab.
{
  const initial = {
    version: 1,
    activeId: 'acct:b5390b7eac6045cc',
    accounts: {
      'acct:6f420299ee105251': {
        id: 'acct:6f420299ee105251',
        label: 'francisrocha999',
        plan: 'Antigravity',
        accountType: 'pro',
        session_pct: 98,
        session_reset: '2026-12-21T15:45:27+00:00',
        weekly_pct: 88,
        weekly_reset: '2026-12-27T11:35:01+00:00',
        tp_session_pct: 0,
        tp_session_reset: null,
        tp_weekly_pct: 0,
        tp_weekly_reset: null,
        resetLocal: false,
        updatedAt: '2026-12-21T15:21:39.022Z',
      },
      'acct:b5390b7eac6045cc': {
        id: 'acct:b5390b7eac6045cc',
        label: 'aprovapdf999',
        plan: 'Antigravity',
        accountType: 'pro',
        session_pct: 92,
        session_reset: '2026-12-22T14:54:32+00:00',
        weekly_pct: 55,
        weekly_reset: '2026-12-28T11:55:16+00:00',
        tp_session_pct: 0,
        tp_session_reset: null,
        tp_weekly_pct: 0,
        tp_weekly_reset: null,
        resetLocal: false,
        updatedAt: '2026-12-22T12:11:02.974Z',
      },
    },
  };

  const merged = ctx.mergeActiveSnapshot(
    initial,
    JSON.stringify({
      account: 'acct:3600ab8e22698db8',
      plan: 'Antigravity',
      session_pct: 0,
      session_reset: '2026-12-22T17:16:08+00:00',
      weekly_pct: 87,
      weekly_reset: '2026-12-27T11:35:01Z',
    }),
    '2026-12-22T12:16:09.874Z',
  );

  assert.equal(merged.changed, true);
  assert.equal(Object.keys(merged.state.accounts).length, 2);
  assert.equal(merged.state.activeId, 'acct:6f420299ee105251');
  const rec = merged.state.accounts['acct:6f420299ee105251'];
  assert.equal(rec.id, 'acct:6f420299ee105251');
  assert.equal(rec.label, 'francisrocha999');
  assert.equal(rec.accountType, 'pro');
  assert.equal(rec.weekly_pct, 87);
  assert.deepEqual(plain(rec.aliases), ['acct:3600ab8e22698db8']);

  // Once linked, the alias continues matching even after weekly quota resets to 0%.
  const afterReset = ctx.mergeActiveSnapshot(
    merged.state,
    JSON.stringify({
      account: 'acct:3600ab8e22698db8',
      plan: 'Antigravity',
      session_pct: 0,
      session_reset: null,
      weekly_pct: 0,
      weekly_reset: '2027-01-03T11:35:01+00:00',
    }),
    '2026-12-27T12:00:00.000Z',
  );
  assert.equal(Object.keys(afterReset.state.accounts).length, 2);
  assert.equal(afterReset.state.activeId, 'acct:6f420299ee105251');
  assert.equal(afterReset.state.accounts['acct:6f420299ee105251'].weekly_pct, 0);
}

// Ambiguous weekly_reset matches (2+ candidates) or 0% usage must NOT merge.
{
  const ambiguous = {
    version: 1,
    activeId: 'acct:a',
    accounts: {
      'acct:a': { id: 'acct:a', label: 'A', weekly_pct: 50, weekly_reset: '2026-12-27T11:35:01+00:00', resetLocal: false },
      'acct:b': { id: 'acct:b', label: 'B', weekly_pct: 60, weekly_reset: '2026-12-27T11:35:01+00:00', resetLocal: false },
    },
  };
  const merged = ctx.mergeActiveSnapshot(
    ambiguous,
    JSON.stringify({ account: 'acct:c', weekly_pct: 40, weekly_reset: '2026-12-27T11:35:01+00:00' }),
    '2026-12-22T12:16:09.874Z',
  );
  assert.equal(Object.keys(merged.state.accounts).length, 3);
  assert.equal(merged.state.activeId, 'acct:c');

  const zeroPct = {
    version: 1,
    activeId: 'acct:a',
    accounts: {
      'acct:a': { id: 'acct:a', label: 'A', weekly_pct: 50, weekly_reset: '2026-12-27T11:35:01+00:00', resetLocal: false },
    },
  };
  const mergedZero = ctx.mergeActiveSnapshot(
    zeroPct,
    JSON.stringify({ account: 'acct:d', weekly_pct: 0, weekly_reset: '2026-12-27T11:35:01+00:00' }),
    '2026-12-22T12:16:09.874Z',
  );
  assert.equal(Object.keys(mergedZero.state.accounts).length, 2);
}

// deleteAccount removes inactive or active tabs cleanly.
{
  const initial = {
    version: 1,
    activeId: 'acct:1',
    accounts: {
      'acct:1': { id: 'acct:1', label: 'Conta 1', weekly_pct: 10 },
      'acct:2': { id: 'acct:2', label: 'Conta 2', weekly_pct: 20 },
    },
  };

  const delInactive = ctx.deleteAccount(initial, 'acct:2');
  assert.equal(delInactive.changed, true);
  assert.deepEqual(Object.keys(delInactive.state.accounts), ['acct:1']);
  assert.equal(delInactive.state.activeId, 'acct:1');

  const delActive = ctx.deleteAccount(initial, 'acct:1');
  assert.equal(delActive.changed, true);
  assert.deepEqual(Object.keys(delActive.state.accounts), ['acct:2']);
  assert.equal(delActive.state.activeId, '');

  const delMissing = ctx.deleteAccount(initial, 'acct:nope');
  assert.equal(delMissing.changed, false);
}

console.log('AccountsHistory tests passed');
