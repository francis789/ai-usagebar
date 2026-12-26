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

// Ambiguous weekly_reset matches (2+ candidates) or 0% usage remain unidentified until user confirms.
{
  const ambiguous = {
    version: 1,
    activeId: 'acct:a',
    accounts: {
      'acct:a': { id: 'acct:a', label: 'A', session_pct: 10, weekly_pct: 50, weekly_reset: '2026-12-27T11:35:01+00:00', resetLocal: false },
      'acct:b': { id: 'acct:b', label: 'B', session_pct: 20, weekly_pct: 60, weekly_reset: '2026-12-27T11:35:01+00:00', resetLocal: false },
    },
  };
  const merged = ctx.mergeActiveSnapshot(
    ambiguous,
    JSON.stringify({ account: 'acct:c', session_pct: 33, weekly_pct: 40, weekly_reset: '2026-12-27T11:35:01+00:00' }),
    '2026-12-22T12:16:09.874Z',
  );
  assert.equal(merged.identified, false);
  assert.equal(merged.changed, true);
  assert.equal(Object.keys(merged.state.accounts).length, 2);
  assert.equal(merged.state.activeId, '');

  const zeroPct = {
    version: 1,
    activeId: 'acct:a',
    accounts: {
      'acct:a': { id: 'acct:a', label: 'A', session_pct: 10, weekly_pct: 50, weekly_reset: '2026-12-27T11:35:01+00:00', resetLocal: false },
    },
  };
  const mergedZero = ctx.mergeActiveSnapshot(
    zeroPct,
    JSON.stringify({ account: 'acct:d', session_pct: 5, weekly_pct: 0, weekly_reset: '2026-12-27T11:35:01+00:00' }),
    '2026-12-22T12:16:09.874Z',
  );
  assert.equal(mergedZero.identified, false);
  assert.equal(Object.keys(mergedZero.state.accounts).length, 1);
  assert.equal(mergedZero.state.activeId, '');
}

// Adding new account, linking to existing account, re-linking with rollback, and unlinking.
{
  const base = {
    version: 1,
    activeId: '',
    accounts: {
      'acct:a': {
        id: 'acct:a',
        aliases: ['acct:a-old'],
        label: 'Conta A',
        plan: 'Antigravity',
        accountType: 'pro',
        session_pct: 15,
        session_reset: '2026-12-21T15:00:00+00:00',
        weekly_pct: 42,
        weekly_reset: '2026-12-27T11:35:01+00:00',
        tp_session_pct: 0,
        tp_session_reset: null,
        tp_weekly_pct: 0,
        tp_weekly_reset: null,
        resetLocal: false,
        updatedAt: '2026-12-21T14:00:00.000Z',
      },
      'acct:b': {
        id: 'acct:b',
        aliases: [],
        label: 'Conta B',
        plan: 'Antigravity',
        accountType: 'free',
        session_pct: 80,
        session_reset: '2026-12-22T16:00:00+00:00',
        weekly_pct: 90,
        weekly_reset: '2026-12-28T11:55:16+00:00',
        tp_session_pct: 0,
        tp_session_reset: null,
        tp_weekly_pct: 0,
        tp_weekly_reset: null,
        resetLocal: false,
        updatedAt: '2026-12-22T10:00:00.000Z',
      },
    },
  };

  const cacheText1 = JSON.stringify({
    account: 'acct:new',
    plan: 'Antigravity',
    session_pct: 24,
    session_reset: '2026-12-25T21:29:56+00:00',
    weekly_pct: 0,
    weekly_reset: '2026-12-29T10:00:00+00:00',
  });

  // 1. Unidentified initially
  const m1 = ctx.mergeActiveSnapshot(base, cacheText1, '2026-12-25T16:00:00.000Z');
  assert.equal(m1.identified, false);
  assert.equal(m1.state.activeId, '');

  // 2. Link current snapshot to Conta A
  const linkedA = ctx.linkCurrentSnapshotToAccount(m1.state, 'acct:a', cacheText1, '2026-12-25T16:01:00.000Z');
  assert.equal(linkedA.changed, true);
  assert.equal(linkedA.state.activeId, 'acct:a');
  assert.equal(linkedA.state.accounts['acct:a'].session_pct, 24);
  assert.equal(linkedA.state.accounts['acct:a'].weekly_pct, 0);
  assert.deepEqual(plain(linkedA.state.accounts['acct:a'].aliases), ['acct:a-old', 'acct:new']);

  // 3. Subsequent usage refresh updates Conta A while keeping pre-link backup intact
  const cacheText2 = JSON.stringify({
    account: 'acct:new',
    plan: 'Antigravity',
    session_pct: 31,
    session_reset: '2026-12-25T21:29:56+00:00',
    weekly_pct: 5,
    weekly_reset: '2026-12-29T10:00:00+00:00',
  });
  const refreshed = ctx.mergeActiveSnapshot(linkedA.state, cacheText2, '2026-12-25T16:05:00.000Z');
  assert.equal(refreshed.identified, true);
  assert.equal(refreshed.state.accounts['acct:a'].session_pct, 31);
  assert.equal(refreshed.state.activeLinkBackup.previousRecord.session_pct, 15);

  // 4. Re-link to Conta B at any time -> Conta A returns to its exact previous data
  const linkedB = ctx.linkCurrentSnapshotToAccount(refreshed.state, 'acct:b', cacheText2, '2026-12-25T16:06:00.000Z');
  assert.equal(linkedB.changed, true);
  assert.equal(linkedB.state.activeId, 'acct:b');
  assert.equal(linkedB.state.accounts['acct:a'].session_pct, 15);
  assert.equal(linkedB.state.accounts['acct:a'].weekly_pct, 42);
  assert.equal(linkedB.state.accounts['acct:a'].updatedAt, '2026-12-21T14:00:00.000Z');
  assert.deepEqual(plain(linkedB.state.accounts['acct:a'].aliases), ['acct:a-old']);
  assert.equal(linkedB.state.accounts['acct:b'].session_pct, 31);
  assert.equal(linkedB.state.accounts['acct:b'].weekly_pct, 5);
  assert.deepEqual(plain(linkedB.state.accounts['acct:b'].aliases), ['acct:new']);

  // 5. Unlink Conta B -> Conta B returns to its previous data and won't auto-re-match on weekly_reset
  const unlinked = ctx.unlinkCurrentSnapshot(linkedB.state, cacheText2);
  assert.equal(unlinked.changed, true);
  assert.equal(unlinked.state.activeId, '');
  assert.equal(unlinked.state.accounts['acct:b'].session_pct, 80);
  assert.equal(unlinked.state.accounts['acct:b'].weekly_pct, 90);
  assert.deepEqual(plain(unlinked.state.accounts['acct:b'].aliases), []);

  // Even if weekly_reset uniquely matched Conta B, rejectedAutoLinks prevents immediate re-link
  const cacheSameWeekly = JSON.stringify({
    account: 'acct:new',
    plan: 'Antigravity',
    session_pct: 31,
    session_reset: '2026-12-25T21:29:56+00:00',
    weekly_pct: 5,
    weekly_reset: '2026-12-28T11:55:16+00:00',
  });
  const afterUnlinkRefresh = ctx.mergeActiveSnapshot(unlinked.state, cacheSameWeekly, '2026-12-25T16:07:00.000Z');
  assert.equal(afterUnlinkRefresh.identified, false);
  assert.equal(afterUnlinkRefresh.state.activeId, '');

  // 6. Add new account on confirm, then re-link to Conta A -> newly-created tab is cleaned up
  const added = ctx.addNewAccountFromSnapshot(afterUnlinkRefresh.state, cacheSameWeekly, '2026-12-25T16:08:00.000Z', 'Nova Conta');
  assert.equal(added.changed, true);
  assert.equal(added.state.activeId, 'acct:new');
  assert.equal(Object.keys(added.state.accounts).length, 3);
  assert.equal(added.state.accounts['acct:new'].label, 'Nova Conta');

  const relinkFromNew = ctx.linkCurrentSnapshotToAccount(added.state, 'acct:a', cacheSameWeekly, '2026-12-25T16:09:00.000Z');
  assert.equal(relinkFromNew.changed, true);
  assert.equal(Object.keys(relinkFromNew.state.accounts).length, 2);
  assert.equal(relinkFromNew.state.activeId, 'acct:a');
  assert.equal(relinkFromNew.state.accounts['acct:a'].session_pct, 31);
  assert.deepEqual(plain(relinkFromNew.state.accounts['acct:a'].aliases), ['acct:a-old', 'acct:new']);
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

// normalizeCheckThreshold clamps and falls back cleanly to 101.
{
  assert.equal(ctx.normalizeCheckThreshold(undefined), 101);
  assert.equal(ctx.normalizeCheckThreshold(null), 101);
  assert.equal(ctx.normalizeCheckThreshold(''), 101);
  assert.equal(ctx.normalizeCheckThreshold('abc'), 101);
  assert.equal(ctx.normalizeCheckThreshold(-5), 0);
  assert.equal(ctx.normalizeCheckThreshold(250), 200);
  assert.equal(ctx.normalizeCheckThreshold(105.4), 105);
  assert.equal(ctx.normalizeCheckThreshold('100'), 100);
}

// formatCountdown formats days+hours, hours+minutes, minutes, and due resets.
{
  assert.equal(ctx.formatCountdown(0), 'agora');
  assert.equal(ctx.formatCountdown(-60000), 'agora');
  assert.equal(ctx.formatCountdown(30 * 60000), '30m');
  assert.equal(ctx.formatCountdown(1000), '1m');
  assert.equal(ctx.formatCountdown(6 * 3600000 + 15 * 60000), '6h 15m');
  assert.equal(ctx.formatCountdown(22 * 3600000 + 54 * 60000), '22h 54m');
  assert.equal(ctx.formatCountdown(4 * 86400000 + 35 * 60000), '4d 0h');
  assert.equal(ctx.formatCountdown(5 * 86400000 + 2 * 3600000), '5d 2h');
}

// accountCheckStatus handles checked vs countdown and custom thresholds.
{
  const now = Date.parse('2026-12-23T10:59:43Z');

  // Exactly 101% remaining (100 + 1) is NOT > 101 -> weekly countdown.
  const exact101 = {
    session_pct: 0,
    session_reset: '2026-12-21T20:24:58+00:00',
    weekly_pct: 99,
    weekly_reset: '2026-12-23T17:00:22+00:00',
    resetLocal: false,
  };
  const sExact = plain(ctx.accountCheckStatus(exact101, 101, now));
  assert.equal(sExact.checked, false);
  assert.equal(sExact.combined, 101);
  assert.equal(sExact.targetKind, 'weekly');
  assert.equal(sExact.countdownText, '6h 0m');

  // Lowering threshold to 100 makes 101% checked (since session reset passed).
  const sLower = plain(ctx.accountCheckStatus(exact101, 100, now));
  assert.equal(sLower.checked, true);
  assert.equal(sLower.countdownText, '');

  // > 101% (98 + 9 = 107) but session reset still in the future -> session countdown.
  const pendingSession = {
    session_pct: 2,
    session_reset: '2026-12-23T15:54:01+00:00',
    weekly_pct: 91,
    weekly_reset: '2026-12-28T11:55:16+00:00',
    resetLocal: false,
  };
  const sPending = plain(ctx.accountCheckStatus(pendingSession, 101, now));
  assert.equal(sPending.checked, false);
  assert.equal(sPending.combined, 107);
  assert.equal(sPending.sessionResetReached, false);
  assert.equal(sPending.targetKind, 'session');
  assert.equal(sPending.countdownText, '4h 54m');

  // Once session reset time is reached, it becomes checked.
  const afterSessionReset = Date.parse('2026-12-23T15:54:01Z');
  const sReached = plain(ctx.accountCheckStatus(pendingSession, 101, afterSessionReset));
  assert.equal(sReached.checked, true);
  assert.equal(sReached.sessionResetReached, true);

  // Raising threshold to 110 turns it back to weekly countdown.
  const sHigher = plain(ctx.accountCheckStatus(pendingSession, 110, now));
  assert.equal(sHigher.checked, false);
  assert.equal(sHigher.targetKind, 'weekly');
  assert.equal(sHigher.countdownText, '5d 0h');

  // Exhausted weekly quota (50 + 0 = 50) shows days and hours to weekly reset.
  const exhausted = {
    session_pct: 50,
    session_reset: '2026-12-22T17:18:45+00:00',
    weekly_pct: 100,
    weekly_reset: '2026-12-27T11:35:01+00:00',
    resetLocal: false,
  };
  const sExhausted = plain(ctx.accountCheckStatus(exhausted, 101, now));
  assert.equal(sExhausted.checked, false);
  assert.equal(sExhausted.combined, 50);
  assert.equal(sExhausted.targetKind, 'weekly');
  assert.equal(sExhausted.countdownText, '4d 0h');

  // Locally reset account is treated as checked.
  const localReset = {
    session_pct: 0,
    session_reset: null,
    weekly_pct: 0,
    weekly_reset: null,
    resetLocal: true,
  };
  assert.equal(ctx.accountCheckStatus(localReset, 101, now).checked, true);

  // Past weekly reset when still <= threshold shows "agora".
  const overdueWeekly = {
    session_pct: 0,
    session_reset: '2026-12-21T20:24:58+00:00',
    weekly_pct: 100,
    weekly_reset: '2026-12-22T10:00:00+00:00',
    resetLocal: false,
  };
  const sOverdue = plain(ctx.accountCheckStatus(overdueWeekly, 101, now));
  assert.equal(sOverdue.checked, false);
  assert.equal(sOverdue.countdownText, 'agora');

  // Missing both resets and <= threshold produces empty countdownText.
  const noResets = {
    session_pct: 100,
    session_reset: null,
    weekly_pct: 100,
    weekly_reset: null,
    resetLocal: false,
  };
  const sNoResets = plain(ctx.accountCheckStatus(noResets, 101, now));
  assert.equal(sNoResets.checked, false);
  assert.equal(sNoResets.countdownText, '');
}

// dailyResetCountdown and weeklyResetCountdown format independent reset badges cleanly.
{
  const now = Date.parse('2026-12-25T18:54:00Z');
  const futureRec = {
    session_reset: '2026-12-25T21:29:56+00:00',
    weekly_reset: '2026-12-27T11:35:01+00:00',
    resetLocal: false,
  };
  assert.deepEqual(plain(ctx.dailyResetCountdown(futureRec, now)), {
    visible: true,
    text: '2h 35m',
    resetAt: '2026-12-25T21:29:56+00:00',
  });
  assert.deepEqual(plain(ctx.weeklyResetCountdown(futureRec, now)), {
    visible: true,
    text: '1d 16h',
    resetAt: '2026-12-27T11:35:01+00:00',
  });

  // Less than 1 hour shows only minutes; exact hour shows 0m.
  assert.equal(ctx.dailyResetCountdown({ session_reset: '2026-12-25T19:39:00+00:00', resetLocal: false }, now).text, '45m');
  assert.equal(ctx.dailyResetCountdown({ session_reset: '2026-12-25T18:54:20+00:00', resetLocal: false }, now).text, '1m');
  assert.equal(ctx.dailyResetCountdown({ session_reset: '2026-12-25T20:54:00+00:00', resetLocal: false }, now).text, '2h 0m');

  // Past session_reset hides daily badge; past weekly_reset keeps "agora".
  const pastRec = {
    session_reset: '2026-12-25T18:00:00+00:00',
    weekly_reset: '2026-12-25T17:00:00+00:00',
    resetLocal: false,
  };
  assert.equal(ctx.dailyResetCountdown(pastRec, now).visible, false);
  assert.deepEqual(plain(ctx.weeklyResetCountdown(pastRec, now)), {
    visible: true,
    text: 'agora',
    resetAt: '2026-12-25T17:00:00+00:00',
  });

  // resetLocal or missing reset hides both badges.
  assert.equal(ctx.dailyResetCountdown({ session_reset: '2026-12-25T21:00:00Z', resetLocal: true }, now).visible, false);
  assert.equal(ctx.weeklyResetCountdown({ weekly_reset: '2026-12-27T11:00:00Z', resetLocal: true }, now).visible, false);
  assert.equal(ctx.dailyResetCountdown({ session_reset: null, resetLocal: false }, now).visible, false);
  assert.equal(ctx.weeklyResetCountdown({ weekly_reset: null, resetLocal: false }, now).visible, false);
}

// orderedAccounts applies the 3-tier rule after the active account:
// 1. weekly reset earlier than any future daily reset (or already due)
// 2. projected sum after daily reset (100% + weekly) > threshold, ordered by earliest daily reset then largest sum
// 3. remaining accounts ordered by earliest weekly reset
{
  const now = Date.parse('2026-12-23T16:42:00Z');
  const state = {
    version: 1,
    activeId: 'acct:active',
    accounts: {
      'acct:active': {
        id: 'acct:active',
        label: 'Active',
        session_pct: 4,
        session_reset: '2026-12-23T20:42:00Z',
        weekly_pct: 100,
        weekly_reset: '2026-12-25T23:10:00Z',
      },
      'acct:weekly-soon': {
        id: 'acct:weekly-soon',
        label: 'clubenews05',
        session_pct: 0,
        session_reset: '2026-12-21T20:24:58Z',
        weekly_pct: 99,
        weekly_reset: '2026-12-23T17:00:22Z', // +0.3h < +0.75h future daily
      },
      'acct:tier2-low-daily': {
        id: 'acct:tier2-low-daily',
        label: 'francisrocha85',
        session_pct: 97, // 3% now, 100% after daily reset
        session_reset: '2026-12-23T17:27:23Z', // +0.75h (earliest future daily)
        weekly_pct: 25, // 75% -> projected 175% > 101%
        weekly_reset: '2026-12-30T12:27:23Z',
      },
      'acct:tier2-a': {
        id: 'acct:tier2-a',
        label: 'tier2-a',
        session_pct: 20, // 80%
        session_reset: '2026-12-23T17:30:00Z', // +0.8h
        weekly_pct: 70, // 30% -> projected 130% > 101%
        weekly_reset: '2026-12-28T11:55:16Z',
      },
      'acct:tier2-b': {
        id: 'acct:tier2-b',
        label: 'tier2-b',
        session_pct: 10, // 90%
        session_reset: '2026-12-23T17:30:00Z', // same daily reset -> higher sum wins
        weekly_pct: 60, // 40% -> projected 140% > 101%
        weekly_reset: '2026-12-30T12:27:23Z',
      },
      'acct:tier3-later': {
        id: 'acct:tier3-later',
        label: 'tier3-later',
        session_pct: 50, // 50%
        session_reset: '2026-12-22T17:18:45Z',
        weekly_pct: 100, // 0% -> projected 100% (<= 101)
        weekly_reset: '2026-12-29T11:35:01Z',
      },
      'acct:tier3-sooner': {
        id: 'acct:tier3-sooner',
        label: 'tier3-sooner',
        session_pct: 50, // 50%
        session_reset: '2026-12-22T17:18:45Z',
        weekly_pct: 100, // 0% -> projected 100% (<= 101)
        weekly_reset: '2026-12-27T11:35:01Z',
      },
    },
  };

  const ordered = plain(ctx.orderedAccounts(state, 101, now).map(a => a.label));
  assert.deepEqual(ordered, [
    'Active',
    'clubenews05',
    'francisrocha85',
    'tier2-b',
    'tier2-a',
    'tier3-sooner',
    'tier3-later',
  ]);
}

// sectionsMatchRecord catches stale/mismatched entrySections from another account and matches synchronized ones.
{
  const recA = {
    session_pct: 100,
    session_reset: '2026-12-26T15:49:29+00:00',
    weekly_pct: 92,
    weekly_reset: '2026-12-28T11:55:16+00:00',
    tp_session_pct: 0,
    tp_session_reset: null,
    tp_weekly_pct: 0,
    tp_weekly_reset: null,
  };
  const recB = {
    session_pct: 13,
    session_reset: '2026-12-26T17:33:32+00:00',
    weekly_pct: 55,
    weekly_reset: '2026-12-30T12:27:23+00:00',
    tp_session_pct: 0,
    tp_session_reset: null,
    tp_weekly_pct: 0,
    tp_weekly_reset: null,
  };
  const sectionsA = [
    { type: 'text', label: 'Session', value: '' },
    { type: 'metric', label: 'Gemini', percent: 100, reset_at: '2026-12-26T15:49:29Z', window_secs: 18000 },
    { type: 'text', label: 'Weekly', value: '' },
    { type: 'metric', label: 'Gemini', percent: 92, reset_at: '2026-12-28T11:55:16Z', window_secs: 604800 },
  ];
  assert.equal(ctx.sectionsMatchRecord(sectionsA, recA), true);
  assert.equal(ctx.sectionsMatchRecord(sectionsA, recB), false);

  // Even same percentages with different reset_at timestamps must not match.
  const recADiffReset = { ...recA, session_reset: '2026-12-26T17:33:32+00:00' };
  assert.equal(ctx.sectionsMatchRecord(sectionsA, recADiffReset), false);
}

// Placeholder account IDs (acct:unknown), epoch-0 resets, partial/null windows, and remote Cloud Code fallback are guarded.
{
  const initial = {
    version: 1,
    activeId: 'acct:real',
    accounts: {
      'acct:real': {
        id: 'acct:real',
        aliases: ['acct:unknown', 'acct:alias1'],
        label: 'Real',
        source: 'agy',
        session_pct: 40,
        session_reset: '2026-12-26T17:33:32+00:00',
        weekly_pct: 55,
        weekly_reset: '2026-12-30T12:27:23+00:00',
        resetLocal: false,
      },
    },
  };

  // acct:unknown is stripped from aliases and never matches an existing account.
  const unknownMerge = ctx.mergeActiveSnapshot(
    initial,
    JSON.stringify({
      account: 'acct:unknown',
      source: 'local',
      session_pct: 90,
      session_reset: '2026-12-26T20:00:00+00:00',
      weekly_pct: 80,
      weekly_reset: '2026-12-31T10:00:00+00:00',
    }),
    '2026-12-26T12:40:00.000Z',
  );
  assert.equal(unknownMerge.identified, false);
  assert.deepEqual(plain(unknownMerge.state.accounts['acct:real'].aliases), ['acct:alias1']);
  assert.equal(unknownMerge.state.accounts['acct:real'].session_reset, '2026-12-26T17:33:32+00:00');

  // Epoch-0 reset timestamps are treated as unreported (null), not due ("agora").
  assert.equal(ctx.parseResetMs('1970-01-01T00:00:00Z'), Number.POSITIVE_INFINITY);
  assert.equal(ctx.weeklyResetCountdown({ weekly_reset: '1970-01-01T00:00:00Z', resetLocal: false }, Date.parse('2026-12-26T12:00:00Z')).visible, false);

  // Partial snapshot with session_pct: null preserves previous session window instead of wiping it to 0/null.
  const partialMerge = ctx.mergeActiveSnapshot(
    initial,
    JSON.stringify({
      account: 'acct:real',
      source: 'agy',
      session_pct: null,
      session_reset: null,
      weekly_pct: 60,
      weekly_reset: '2026-12-30T12:27:23+00:00',
    }),
    '2026-12-26T12:45:00.000Z',
  );
  assert.equal(partialMerge.identified, true);
  assert.equal(partialMerge.state.accounts['acct:real'].session_pct, 40);
  assert.equal(partialMerge.state.accounts['acct:real'].session_reset, '2026-12-26T17:33:32+00:00');
  assert.equal(partialMerge.state.accounts['acct:real'].weekly_pct, 60);

  // A transient Cloud Code "remote" fallback reading must not clobber an agy record's reset times.
  const remoteFallback = ctx.mergeActiveSnapshot(
    initial,
    JSON.stringify({
      account: 'acct:real',
      source: 'remote',
      session_pct: 0,
      session_reset: '2026-12-26T22:00:00+00:00',
      weekly_pct: 0,
      weekly_reset: '2027-01-02T00:00:00+00:00',
    }),
    '2026-12-26T12:50:00.000Z',
  );
  assert.equal(remoteFallback.identified, true);
  assert.equal(remoteFallback.state.accounts['acct:real'].session_reset, '2026-12-26T17:33:32+00:00');
  assert.equal(remoteFallback.state.accounts['acct:real'].weekly_reset, '2026-12-30T12:27:23+00:00');
}

console.log('AccountsHistory tests passed');
