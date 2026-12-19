// Firestore Security Rules test suite (runs against the local Firebase Firestore Emulator).
// Zero external npm dependencies required (uses Node.js built-in fetch).
//
// Run from the project root:
//   firebase emulators:exec --only firestore --project shared-debts-rules-test "node test/security_rules/firestore_rules_test.mjs"

const PROJECT_ID = process.env.GCLOUD_PROJECT || 'shared-debts-rules-test';
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
const HOST = `http://${EMULATOR_HOST}`;
const DB = `projects/${PROJECT_ID}/databases/(default)/documents`;

// Unsigned JWT accepted by Firebase Firestore Emulator for auth context
function makeAuthHeader(uid) {
  if (!uid) return {};
  const header = Buffer.from(JSON.stringify({ alg: 'none', typ: 'JWT' })).toString('base64url');
  const payload = Buffer.from(
    JSON.stringify({
      iss: `https://securetoken.google.com/${PROJECT_ID}`,
      aud: PROJECT_ID,
      sub: uid,
      user_id: uid,
      iat: Math.floor(Date.now() / 1000),
      exp: Math.floor(Date.now() / 1000) + 3600,
    })
  ).toString('base64url');
  return { Authorization: `Bearer ${header}.${payload}.` };
}

const ADMIN_HEADER = { Authorization: 'Bearer owner' };

async function clearDb() {
  const res = await fetch(
    `${HOST}/emulator/v1/projects/${PROJECT_ID}/databases/(default)/documents`,
    { method: 'DELETE' }
  );
  if (!res.ok) throw new Error(`Clear failed: ${res.status} ${await res.text()}`);
}

async function commit(uid, writes, { admin = false } = {}) {
  const res = await fetch(`${HOST}/v1/${DB}:commit`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      ...(admin ? ADMIN_HEADER : makeAuthHeader(uid)),
    },
    body: JSON.stringify({ writes }),
  });
  const text = await res.text();
  return { ok: res.ok, status: res.status, text };
}

async function getDoc(uid, path) {
  const res = await fetch(`${HOST}/v1/${DB}/${path}`, {
    headers: makeAuthHeader(uid),
  });
  return { ok: res.ok, status: res.status, text: await res.text() };
}

async function listDocs(uid, path) {
  const res = await fetch(`${HOST}/v1/${DB}/${path}`, {
    headers: makeAuthHeader(uid),
  });
  return { ok: res.ok, status: res.status, text: await res.text() };
}

async function queryInvitationsByGroup(uid, groupId) {
  const res = await fetch(`${HOST}/v1/${DB}:runQuery`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      ...makeAuthHeader(uid),
    },
    body: JSON.stringify({
      structuredQuery: {
        from: [{ collectionId: 'invitations' }],
        where: {
          fieldFilter: {
            field: { fieldPath: 'groupId' },
            op: 'EQUAL',
            value: str(groupId),
          },
        },
      },
    }),
  });
  return { ok: res.ok, status: res.status, text: await res.text() };
}

async function deleteDoc(uid, path) {
  const res = await fetch(`${HOST}/v1/${DB}/${path}`, {
    method: 'DELETE',
    headers: makeAuthHeader(uid),
  });
  return { ok: res.ok, status: res.status, text: await res.text() };
}

function str(v) { return { stringValue: v }; }
function num(v) { return { doubleValue: v }; }
function intVal(v) { return { integerValue: String(v) }; }
function boolVal(v) { return { booleanValue: v }; }
function arr(vs) { return { arrayValue: { values: vs } }; }
function map(obj) { return { mapValue: { fields: obj } }; }
function ts(date) { return { timestampValue: date.toISOString() }; }

function setWrite(path, fields, serverTimeFields = []) {
  const write = {
    update: {
      name: `${DB}/${path}`,
      fields,
    },
  };
  if (serverTimeFields.length > 0) {
    write.updateTransforms = serverTimeFields.map((fieldPath) => ({
      fieldPath,
      setToServerValue: 'REQUEST_TIME',
    }));
  }
  return write;
}

function updateWrite(path, fields, maskPaths, serverTimeFields = []) {
  const write = {
    update: {
      name: `${DB}/${path}`,
      fields,
    },
    updateMask: { fieldPaths: maskPaths },
  };
  if (serverTimeFields.length > 0) {
    write.updateTransforms = serverTimeFields.map((fieldPath) => ({
      fieldPath,
      setToServerValue: 'REQUEST_TIME',
    }));
  }
  return write;
}

function deleteWrite(path) {
  return { delete: `${DB}/${path}` };
}

function assertOk(res, label) {
  if (!res.ok) throw new Error(`Expected ALLOW for "${label}", got ${res.status}: ${res.text}`);
}
function assertDenied(res, label) {
  if (res.ok) throw new Error(`Expected DENY for "${label}", but succeeded!`);
}

let passed = 0;
let failed = 0;

async function runTest(name, fn) {
  try {
    await clearDb();
    await fn();
    console.log(`PASS: ${name}`);
    passed++;
  } catch (err) {
    console.error(`FAIL: ${name}\n  ${err.message}`);
    failed++;
  }
}

await runTest('1. Invitations + Reusable 24h join batch (group update + member_joined_{token}_{uid} + expiry checks)', async () => {
  const now = new Date();
  const in24h = ts(new Date(now.getTime() + 24 * 60 * 60 * 1000));
  const in48h = ts(new Date(now.getTime() + 48 * 60 * 60 * 1000));

  // Alice creates Trip group with her own memberNames and supported currency
  assertOk(
    await commit('alice', [
      setWrite(
        'groups/g1',
        {
          name: str('Ella Trip'),
          kind: str('trip'),
          creatorId: str('alice'),
          memberIds: arr([str('alice')]),
          memberNames: map({ alice: str('Alice') }),
          currency: str('LKR'),
        },
        ['createdAt']
      ),
    ]),
    'alice creates group with LKR currency'
  );

  // Outsider cannot create an invitation for Alice's group
  assertDenied(
    await commit('outsider', [
      setWrite(
        'invitations/BADTOK123456',
        { groupId: str('g1'), creatorId: str('outsider'), expiresAt: in24h },
        ['createdAt']
      ),
    ]),
    'outsider cannot create invitation'
  );

  // Missing expiresAt or forged far-future expiresAt -> DENY
  assertDenied(
    await commit('alice', [
      setWrite(
        'invitations/NO_EXP_TOK01',
        { groupId: str('g1'), creatorId: str('alice') },
        ['createdAt']
      ),
    ]),
    'invitation missing expiresAt denied'
  );
  assertDenied(
    await commit('alice', [
      setWrite(
        'invitations/LONG_EXP_001',
        { groupId: str('g1'), creatorId: str('alice'), expiresAt: in48h },
        ['createdAt']
      ),
    ]),
    'invitation with forged 48h expiresAt denied'
  );

  // Alice creates two valid 24h invitations: TOK_USED_001 and TOK_OTHER_02
  assertOk(
    await commit('alice', [
      setWrite(
        'invitations/TOK_USED_001',
        { groupId: str('g1'), creatorId: str('alice'), expiresAt: in24h },
        ['createdAt']
      ),
      setWrite(
        'invitations/TOK_OTHER_02',
        { groupId: str('g1'), creatorId: str('alice'), expiresAt: in24h },
        ['createdAt']
      ),
    ]),
    'alice creates valid 24h invitations'
  );

  // Signed-in user can get single invite, cannot list or update invitations
  assertOk(await getDoc('bob', 'invitations/TOK_USED_001'), 'bob gets invitation by token');
  assertDenied(await listDocs('bob', 'invitations'), 'bob cannot list invitations');
  assertDenied(
    await commit('alice', [
      updateWrite('invitations/TOK_USED_001', { groupId: str('g2') }, ['groupId']),
    ]),
    'invitations are immutable'
  );

  // Outsider cannot delete an invitation
  assertDenied(await deleteDoc('outsider', 'invitations/TOK_USED_001'), 'outsider cannot delete invitation');

  // Bob CANNOT delete TOK_USED_001 or TOK_OTHER_02 while joining
  assertDenied(
    await commit('bob', [
      updateWrite(
        'groups/g1',
        {
          memberIds: arr([str('alice'), str('bob')]),
          inviteToken: str('TOK_USED_001'),
          memberNames: map({ alice: str('Alice'), bob: str('Bob') }),
        },
        ['memberIds', 'inviteToken', 'memberNames']
      ),
      setWrite(
        'groups/g1/activities/member_joined_TOK_USED_001_bob',
        {
          groupId: str('g1'),
          type: str('member_joined'),
          actorId: str('bob'),
          recordId: str('TOK_USED_001'),
        },
        ['createdAt']
      ),
      deleteWrite('invitations/TOK_USED_001'),
    ]),
    'joining user cannot delete reusable invitation token'
  );

  // Bob CANNOT attach actorName to claim another member's display name on member_joined
  assertDenied(
    await commit('bob', [
      updateWrite(
        'groups/g1',
        {
          memberIds: arr([str('alice'), str('bob')]),
          inviteToken: str('TOK_USED_001'),
          memberNames: map({ alice: str('Alice'), bob: str('Bob') }),
        },
        ['memberIds', 'inviteToken', 'memberNames']
      ),
      setWrite(
        'groups/g1/activities/member_joined_TOK_USED_001_bob',
        {
          groupId: str('g1'),
          type: str('member_joined'),
          actorId: str('bob'),
          actorName: str('Alice'),
          recordId: str('TOK_USED_001'),
        },
        ['createdAt']
      ),
    ]),
    'member_joined rejects actorName'
  );

  // Valid atomic 2-write join batch for Bob (token is NOT deleted) -> ALLOW
  assertOk(
    await commit('bob', [
      updateWrite(
        'groups/g1',
        {
          memberIds: arr([str('alice'), str('bob')]),
          inviteToken: str('TOK_USED_001'),
          memberNames: map({ alice: str('Alice'), bob: str('Bob') }),
        },
        ['memberIds', 'inviteToken', 'memberNames']
      ),
      setWrite(
        'groups/g1/activities/member_joined_TOK_USED_001_bob',
        {
          groupId: str('g1'),
          type: str('member_joined'),
          actorId: str('bob'),
          recordId: str('TOK_USED_001'),
        },
        ['createdAt']
      ),
    ]),
    'bob reusable join batch succeeds'
  );

  // Charlie CAN reuse the same valid 24h token TOK_USED_001 -> ALLOW
  assertOk(
    await commit('charlie', [
      updateWrite(
        'groups/g1',
        {
          memberIds: arr([str('alice'), str('bob'), str('charlie')]),
          inviteToken: str('TOK_USED_001'),
          memberNames: map({ alice: str('Alice'), bob: str('Bob'), charlie: str('Charlie') }),
        },
        ['memberIds', 'inviteToken', 'memberNames']
      ),
      setWrite(
        'groups/g1/activities/member_joined_TOK_USED_001_charlie',
        {
          groupId: str('g1'),
          type: str('member_joined'),
          actorId: str('charlie'),
          recordId: str('TOK_USED_001'),
        },
        ['createdAt']
      ),
    ]),
    'charlie reuses same valid 24h token'
  );

  // Seed expired invitation (25h old) and legacy invitation missing expiresAt
  const created25hAgo = ts(new Date(now.getTime() - 25 * 60 * 60 * 1000));
  const expired1hAgo = ts(new Date(now.getTime() - 1 * 60 * 60 * 1000));
  await commit(null, [
    setWrite('invitations/TOK_EXPIRED_1', {
      groupId: str('g1'),
      creatorId: str('alice'),
      createdAt: created25hAgo,
      expiresAt: expired1hAgo,
    }),
    setWrite('invitations/TOK_LEGACY_01', {
      groupId: str('g1'),
      creatorId: str('alice'),
      createdAt: ts(now),
    }),
  ], { admin: true });

  assertDenied(
    await commit('dave', [
      updateWrite(
        'groups/g1',
        {
          memberIds: arr([str('alice'), str('bob'), str('charlie'), str('dave')]),
          inviteToken: str('TOK_EXPIRED_1'),
        },
        ['memberIds', 'inviteToken']
      ),
      setWrite(
        'groups/g1/activities/member_joined_TOK_EXPIRED_1_dave',
        {
          groupId: str('g1'),
          type: str('member_joined'),
          actorId: str('dave'),
          recordId: str('TOK_EXPIRED_1'),
        },
        ['createdAt']
      ),
    ]),
    'expired invitation denied on join'
  );

  assertDenied(
    await commit('dave', [
      updateWrite(
        'groups/g1',
        {
          memberIds: arr([str('alice'), str('bob'), str('charlie'), str('dave')]),
          inviteToken: str('TOK_LEGACY_01'),
        },
        ['memberIds', 'inviteToken']
      ),
      setWrite(
        'groups/g1/activities/member_joined_TOK_LEGACY_01_dave',
        {
          groupId: str('g1'),
          type: str('member_joined'),
          actorId: str('dave'),
          recordId: str('TOK_LEGACY_01'),
        },
        ['createdAt']
      ),
    ]),
    'invitation missing expiresAt denied on join'
  );

  // Member Bob can revoke remaining unused invitation TOK_OTHER_02
  assertOk(await deleteDoc('bob', 'invitations/TOK_OTHER_02'), 'member revokes unused invite');

  // Activity read/update/delete access
  assertOk(await listDocs('alice', 'groups/g1/activities'), 'alice reads activities');
  assertOk(await listDocs('bob', 'groups/g1/activities'), 'bob reads activities');
  assertDenied(await listDocs('outsider', 'groups/g1/activities'), 'outsider cannot list activities');
  assertDenied(await getDoc('outsider', 'groups/g1/activities/member_joined_TOK_USED_001_bob'), 'outsider cannot get activity');
  assertDenied(await listDocs(null, 'groups/g1/activities'), 'unauthenticated cannot list activities');
  assertDenied(
    await commit('alice', [
      updateWrite('groups/g1/activities/member_joined_TOK_USED_001_bob', { recordId: str('HACK') }, ['recordId']),
    ]),
    'activities cannot be updated'
  );
  assertDenied(await deleteDoc('bob', 'groups/g1/activities/member_joined_TOK_USED_001_bob'), 'activities cannot be deleted by non-creator bob');
  assertDenied(await deleteDoc('outsider', 'groups/g1/activities/member_joined_TOK_USED_001_bob'), 'activities cannot be deleted by outsider');
});

await runTest('2. Debts + debt_added activity rules (including actorName rejection)', async () => {
  await commit(null, [
    setWrite('groups/g1', {
      name: str('House'),
      kind: str('shared'),
      creatorId: str('alice'),
      memberIds: arr([str('alice'), str('bob')]),
      memberNames: map({ alice: str('Alice'), bob: str('Bob') }),
    }),
  ], { admin: true });

  // Non-member cannot read debts
  assertDenied(await listDocs('outsider', 'groups/g1/debts'), 'outsider cannot read debts');
  assertOk(await listDocs('alice', 'groups/g1/debts'), 'member can read debts');

  // Standalone forged debt_added without debt -> DENY
  assertDenied(
    await commit('bob', [
      setWrite('groups/g1/activities/debt_added_fake1', {
        groupId: str('g1'),
        type: str('debt_added'),
        actorId: str('bob'),
        recordId: str('fake1'),
        targetUserId: str('alice'),
        debtorId: str('bob'),
        creditorId: str('alice'),
        amount: num(50),
      }, ['createdAt']),
    ]),
    'standalone forged debt_added denied'
  );

  // Bob CANNOT attach actorName: 'Alice' on debt_added activity -> DENY
  assertDenied(
    await commit('bob', [
      setWrite('groups/g1/debts/d_spoof', {
        groupId: str('g1'),
        debtorId: str('bob'),
        creditorId: str('alice'),
        amount: num(50),
        creatorId: str('bob'),
        status: str('open'),
      }, ['createdAt']),
      setWrite('groups/g1/activities/debt_added_d_spoof', {
        groupId: str('g1'),
        type: str('debt_added'),
        actorId: str('bob'),
        actorName: str('Alice'),
        recordId: str('d_spoof'),
        targetUserId: str('alice'),
        debtorId: str('bob'),
        creditorId: str('alice'),
        amount: num(50),
      }, ['createdAt']),
    ]),
    'debt_added with actorName denied'
  );

  // Valid atomic debt + debt_added batch -> ALLOW
  assertOk(
    await commit('bob', [
      setWrite('groups/g1/debts/d1', {
        groupId: str('g1'),
        debtorId: str('bob'),
        creditorId: str('alice'),
        amount: num(50),
        note: str('Dinner'),
        creatorId: str('bob'),
        status: str('open'),
      }, ['createdAt']),
      setWrite('groups/g1/activities/debt_added_d1', {
        groupId: str('g1'),
        type: str('debt_added'),
        actorId: str('bob'),
        recordId: str('d1'),
        targetUserId: str('alice'),
        debtorId: str('bob'),
        creditorId: str('alice'),
        amount: num(50),
        note: str('Dinner'),
      }, ['createdAt']),
    ]),
    'valid debt_added batch allowed'
  );

  // Debts cannot be updated directly, and outsiders cannot delete debts.
  // (Debt creator / group creator deletion of open unconfirmed debts is covered in Test 9.)
  assertDenied(
    await commit('bob', [updateWrite('groups/g1/debts/d1', { amount: num(1) }, ['amount'])]),
    'debt update denied'
  );
  assertDenied(await deleteDoc('outsider', 'groups/g1/debts/d1'), 'outsider debt delete denied');

  // Non-creator member bob CANNOT delete a debt created by alice
  assertOk(
    await commit('alice', [
      setWrite('groups/g1/debts/d_alice_only', {
        groupId: str('g1'),
        debtorId: str('bob'),
        creditorId: str('alice'),
        amount: num(25),
        creatorId: str('alice'),
        status: str('open'),
      }, ['createdAt']),
    ]),
    'alice creates debt d_alice_only'
  );
  assertDenied(
    await deleteDoc('bob', 'groups/g1/debts/d_alice_only'),
    'non-creator member bob cannot delete alice debt'
  );

  // Trip group Add debt reproduction: Ahas paid LKR 10,000, signed-in member Bob pays back (deterministic submissionId)
  await commit(null, [
    setWrite('groups/trip_g1', {
      name: str('Galle 2026'),
      kind: str('trip'),
      creatorId: str('ahas'),
      memberIds: arr([str('ahas'), str('bob'), str('carol')]),
      memberNames: map({ ahas: str('Ahas'), bob: str('Bob'), carol: str('Carol') }),
      currency: str('LKR'),
    }),
  ], { admin: true });

  assertOk(
    await commit('bob', [
      setWrite('groups/trip_g1/debts/d_trip_sub_0', {
        groupId: str('trip_g1'),
        debtorId: str('bob'),
        creditorId: str('ahas'),
        amount: num(10000),
        creatorId: str('bob'),
        status: str('open'),
      }, ['createdAt']),
      setWrite('groups/trip_g1/activities/debt_added_d_trip_sub_0', {
        groupId: str('trip_g1'),
        type: str('debt_added'),
        actorId: str('bob'),
        recordId: str('d_trip_sub_0'),
        targetUserId: str('ahas'),
        debtorId: str('bob'),
        creditorId: str('ahas'),
        amount: num(10000),
      }, ['createdAt']),
    ]),
    'trip group debt_added batch (Ahas paid 10000, Bob pays back) allowed'
  );

  // Multi-debtor split batch in Trip group (Ahas paid 900, Bob & Carol pay back 450 each)
  assertOk(
    await commit('ahas', [
      setWrite('groups/trip_g1/debts/d_split_0', {
        groupId: str('trip_g1'),
        debtorId: str('bob'),
        creditorId: str('ahas'),
        amount: num(450),
        note: str('Dinner'),
        creatorId: str('ahas'),
        status: str('open'),
      }, ['createdAt']),
      setWrite('groups/trip_g1/activities/debt_added_d_split_0', {
        groupId: str('trip_g1'),
        type: str('debt_added'),
        actorId: str('ahas'),
        recordId: str('d_split_0'),
        targetUserId: str('bob'),
        debtorId: str('bob'),
        creditorId: str('ahas'),
        amount: num(450),
        note: str('Dinner'),
      }, ['createdAt']),
      setWrite('groups/trip_g1/debts/d_split_1', {
        groupId: str('trip_g1'),
        debtorId: str('carol'),
        creditorId: str('ahas'),
        amount: num(450),
        note: str('Dinner'),
        creatorId: str('ahas'),
        status: str('open'),
      }, ['createdAt']),
      setWrite('groups/trip_g1/activities/debt_added_d_split_1', {
        groupId: str('trip_g1'),
        type: str('debt_added'),
        actorId: str('ahas'),
        recordId: str('d_split_1'),
        targetUserId: str('carol'),
        debtorId: str('carol'),
        creditorId: str('ahas'),
        amount: num(450),
        note: str('Dinner'),
      }, ['createdAt']),
    ]),
    'trip group multi-debtor split batch allowed'
  );

  // Mismatched amount in batch -> DENY
  assertDenied(
    await commit('alice', [
      setWrite('groups/g1/debts/d2', {
        groupId: str('g1'),
        debtorId: str('bob'),
        creditorId: str('alice'),
        amount: num(50),
        creatorId: str('alice'),
        status: str('open'),
      }, ['createdAt']),
      setWrite('groups/g1/activities/debt_added_d2', {
        groupId: str('g1'),
        type: str('debt_added'),
        actorId: str('alice'),
        recordId: str('d2'),
        targetUserId: str('bob'),
        debtorId: str('bob'),
        creditorId: str('alice'),
        amount: num(999),
      }, ['createdAt']),
    ]),
    'mismatched debt amount denied'
  );

  // Unsupported edit/delete activity types -> DENY
  assertDenied(
    await commit('alice', [
      setWrite('groups/g1/activities/debt_deleted_d1', {
        groupId: str('g1'),
        type: str('debt_deleted'),
        actorId: str('alice'),
        recordId: str('d1'),
      }, ['createdAt']),
    ]),
    'unsupported debt_deleted activity denied'
  );

  // Non-member cannot create debt or activity -> DENY
  assertDenied(
    await commit('outsider', [
      setWrite('groups/g1/debts/d3', {
        groupId: str('g1'),
        debtorId: str('bob'),
        creditorId: str('alice'),
        amount: num(10),
        creatorId: str('outsider'),
        status: str('open'),
      }, ['createdAt']),
      setWrite('groups/g1/activities/debt_added_d3', {
        groupId: str('g1'),
        type: str('debt_added'),
        actorId: str('outsider'),
        recordId: str('d3'),
        targetUserId: str('bob'),
        debtorId: str('bob'),
        creditorId: str('alice'),
        amount: num(10),
      }, ['createdAt']),
    ]),
    'outsider debt_added denied'
  );
});

await runTest('3. Trip expenses + expense_added rules', async () => {
  await commit(null, [
    setWrite('groups/t1', {
      name: str('Trip'),
      kind: str('trip'),
      creatorId: str('alice'),
      memberIds: arr([str('alice'), str('bob')]),
    }),
    setWrite('groups/s1', {
      name: str('Shared'),
      kind: str('shared'),
      creatorId: str('alice'),
      memberIds: arr([str('alice'), str('bob')]),
    }),
  ], { admin: true });

  // Non-member cannot read expenses
  assertDenied(await listDocs('outsider', 'groups/t1/expenses'), 'outsider cannot read expenses');
  assertOk(await listDocs('alice', 'groups/t1/expenses'), 'member can read expenses');

  // Valid trip expense + expense_added batch -> ALLOW
  assertOk(
    await commit('alice', [
      setWrite('groups/t1/expenses/e1', {
        groupId: str('t1'),
        title: str('Hotel'),
        amount: num(200),
        paidById: str('alice'),
        participantIds: arr([str('alice'), str('bob')]),
        shares: map({ alice: num(100), bob: num(100) }),
        creatorId: str('alice'),
      }, ['createdAt']),
      setWrite('groups/t1/activities/expense_added_e1', {
        groupId: str('t1'),
        type: str('expense_added'),
        actorId: str('alice'),
        recordId: str('e1'),
        paidById: str('alice'),
        amount: num(200),
        title: str('Hotel'),
        participantCount: intVal(2),
      }, ['createdAt']),
    ]),
    'valid trip expense_added batch allowed'
  );

  // Expense update denied for everyone (including offset-style fields); delete denied for non-creators and outsiders
  assertDenied(
    await commit('alice', [updateWrite('groups/t1/expenses/e1', { title: str('Edited') }, ['title'])]),
    'expense update denied'
  );
  assertDenied(
    await commit('alice', [
      updateWrite(
        'groups/t1/expenses/e1',
        { status: str('settled_by_offset'), settledBy: str('debt_offset'), offsetAmount: num(100) },
        ['status', 'settledBy', 'offsetAmount']
      ),
    ]),
    'expense offset-style update denied'
  );
  assertDenied(await deleteDoc('bob', 'groups/t1/expenses/e1'), 'non-creator expense delete denied');
  assertDenied(await deleteDoc('outsider', 'groups/t1/expenses/e1'), 'outsider expense delete denied');

  // Trip expense on shared group -> DENY
  assertDenied(
    await commit('alice', [
      setWrite('groups/s1/expenses/e2', {
        groupId: str('s1'),
        title: str('Hotel'),
        amount: num(200),
        paidById: str('alice'),
        participantIds: arr([str('alice'), str('bob')]),
        shares: map({ alice: num(100), bob: num(100) }),
        creatorId: str('alice'),
      }, ['createdAt']),
      setWrite('groups/s1/activities/expense_added_e2', {
        groupId: str('s1'),
        type: str('expense_added'),
        actorId: str('alice'),
        recordId: str('e2'),
        paidById: str('alice'),
        amount: num(200),
        title: str('Hotel'),
        participantCount: intVal(2),
      }, ['createdAt']),
    ]),
    'expense on shared group denied'
  );

  // Spoofed actorName on expense_added -> DENY
  assertDenied(
    await commit('bob', [
      setWrite('groups/t1/expenses/e3', {
        groupId: str('t1'),
        title: str('Fuel'),
        amount: num(100),
        paidById: str('bob'),
        participantIds: arr([str('alice'), str('bob')]),
        shares: map({ alice: num(50), bob: num(50) }),
        creatorId: str('bob'),
      }, ['createdAt']),
      setWrite('groups/t1/activities/expense_added_e3', {
        groupId: str('t1'),
        type: str('expense_added'),
        actorId: str('bob'),
        actorName: str('Alice'),
        recordId: str('e3'),
        paidById: str('bob'),
        amount: num(100),
        title: str('Fuel'),
        participantCount: intVal(2),
      }, ['createdAt']),
    ]),
    'expense_added with actorName denied'
  );
});

await runTest('4. Payments + payment_requested / payment_confirmed / payment_cancelled rules', async () => {
  await commit(null, [
    setWrite('groups/g1', {
      name: str('House'),
      kind: str('shared'),
      creatorId: str('alice'),
      memberIds: arr([str('alice'), str('bob')]),
    }),
  ], { admin: true });

  // Non-member cannot read payments
  assertDenied(await listDocs('outsider', 'groups/g1/payments'), 'outsider cannot read payments');
  assertOk(await listDocs('bob', 'groups/g1/payments'), 'member can read payments');

  // Bob requests payment p1 to Alice
  assertOk(
    await commit('bob', [
      setWrite('groups/g1/payments/p1', {
        groupId: str('g1'),
        payerId: str('bob'),
        recipientId: str('alice'),
        amount: num(100),
        status: str('pending'),
        createdBy: str('bob'),
      }, ['createdAt']),
      setWrite('groups/g1/activities/payment_requested_p1', {
        groupId: str('g1'),
        type: str('payment_requested'),
        actorId: str('bob'),
        recordId: str('p1'),
        targetUserId: str('alice'),
        payerId: str('bob'),
        recipientId: str('alice'),
        amount: num(100),
      }, ['createdAt']),
    ]),
    'bob payment_requested allowed'
  );

  // Bob (payer) CANNOT confirm own payment
  assertDenied(
    await commit('bob', [
      updateWrite('groups/g1/payments/p1', { status: str('confirmed'), confirmedBy: str('bob') }, ['status', 'confirmedBy'], ['confirmedAt']),
      setWrite('groups/g1/activities/payment_confirmed_p1', {
        groupId: str('g1'),
        type: str('payment_confirmed'),
        actorId: str('bob'),
        recordId: str('p1'),
        targetUserId: str('bob'),
        payerId: str('bob'),
        recipientId: str('alice'),
        amount: num(100),
      }, ['createdAt']),
    ]),
    'payer cannot confirm'
  );

  // Alice (recipient) confirms p1 atomically
  assertOk(
    await commit('alice', [
      updateWrite('groups/g1/payments/p1', { status: str('confirmed'), confirmedBy: str('alice') }, ['status', 'confirmedBy'], ['confirmedAt']),
      setWrite('groups/g1/activities/payment_confirmed_p1', {
        groupId: str('g1'),
        type: str('payment_confirmed'),
        actorId: str('alice'),
        recordId: str('p1'),
        targetUserId: str('bob'),
        payerId: str('bob'),
        recipientId: str('alice'),
        amount: num(100),
      }, ['createdAt']),
    ]),
    'recipient confirms payment atomically'
  );

  // Payment cannot be deleted by non-creators/outsiders or re-updated after confirmation
  assertDenied(await deleteDoc('bob', 'groups/g1/payments/p1'), 'non-creator payment delete denied');
  assertDenied(await deleteDoc('outsider', 'groups/g1/payments/p1'), 'outsider payment delete denied');
  assertDenied(
    await commit('bob', [
      updateWrite('groups/g1/payments/p1', { status: str('cancelled'), cancelledBy: str('bob') }, ['status', 'cancelledBy'], ['cancelledAt']),
    ]),
    'cannot cancel already confirmed payment'
  );

  // Bob requests p2, recipient Alice cannot cancel, payer Bob cancels atomically
  assertOk(
    await commit('bob', [
      setWrite('groups/g1/payments/p2', {
        groupId: str('g1'),
        payerId: str('bob'),
        recipientId: str('alice'),
        amount: num(40),
        status: str('pending'),
        createdBy: str('bob'),
      }, ['createdAt']),
      setWrite('groups/g1/activities/payment_requested_p2', {
        groupId: str('g1'),
        type: str('payment_requested'),
        actorId: str('bob'),
        recordId: str('p2'),
        targetUserId: str('alice'),
        payerId: str('bob'),
        recipientId: str('alice'),
        amount: num(40),
      }, ['createdAt']),
    ]),
    'bob requests p2'
  );

  assertDenied(
    await commit('alice', [
      updateWrite('groups/g1/payments/p2', { status: str('cancelled'), cancelledBy: str('alice') }, ['status', 'cancelledBy'], ['cancelledAt']),
      setWrite('groups/g1/activities/payment_cancelled_p2', {
        groupId: str('g1'),
        type: str('payment_cancelled'),
        actorId: str('alice'),
        recordId: str('p2'),
        targetUserId: str('alice'),
        payerId: str('bob'),
        recipientId: str('alice'),
        amount: num(40),
      }, ['createdAt']),
    ]),
    'recipient cannot cancel'
  );

  assertOk(
    await commit('bob', [
      updateWrite('groups/g1/payments/p2', { status: str('cancelled'), cancelledBy: str('bob') }, ['status', 'cancelledBy'], ['cancelledAt']),
      setWrite('groups/g1/activities/payment_cancelled_p2', {
        groupId: str('g1'),
        type: str('payment_cancelled'),
        actorId: str('bob'),
        recordId: str('p2'),
        targetUserId: str('alice'),
        payerId: str('bob'),
        recipientId: str('alice'),
        amount: num(40),
      }, ['createdAt']),
    ]),
    'payer cancels p2 atomically'
  );
});

await runTest('5. Member profile name self-update & reminder settings rules', async () => {
  await commit(null, [
    setWrite('groups/g1', {
      name: str('House'),
      kind: str('shared'),
      creatorId: str('alice'),
      memberIds: arr([str('alice'), str('bob')]),
      memberNames: map({ alice: str('Alice') }),
    }),
  ], { admin: true });

  // Bob updates ONLY his own display name -> ALLOW
  assertOk(
    await commit('bob', [
      updateWrite(
        'groups/g1',
        { memberNames: map({ alice: str('Alice'), bob: str('Bob') }) },
        ['memberNames']
      ),
    ]),
    'bob updates own display name'
  );

  // Bob tries to change Alice's display name -> DENY
  assertDenied(
    await commit('bob', [
      updateWrite(
        'groups/g1',
        { memberNames: map({ alice: str('Hacked'), bob: str('Bob') }) },
        ['memberNames']
      ),
    ]),
    'bob cannot edit alice display name'
  );

  // Outsider cannot update memberNames -> DENY
  assertDenied(
    await commit('outsider', [
      updateWrite(
        'groups/g1',
        { memberNames: map({ alice: str('Alice'), bob: str('Bob'), outsider: str('Intruder') }) },
        ['memberNames']
      ),
    ]),
    'outsider cannot add own name to group'
  );

  // Reminder settings: own read/write allowed, other user denied, invalid interval denied, delete denied
  assertOk(
    await commit('alice', [
      setWrite('users/alice', {
        reminderEnabled: boolVal(true),
        reminderIntervalDays: intVal(14),
      }),
    ]),
    'alice saves reminder settings'
  );
  assertOk(await getDoc('alice', 'users/alice'), 'alice reads own reminder settings');
  assertDenied(await getDoc('bob', 'users/alice'), 'bob cannot read alice reminder settings');
  assertDenied(
    await commit('bob', [
      setWrite('users/alice', {
        reminderEnabled: boolVal(false),
        reminderIntervalDays: intVal(7),
      }),
    ]),
    'bob cannot write alice reminder settings'
  );
  assertDenied(
    await commit('alice', [
      setWrite('users/alice', {
        reminderEnabled: boolVal(true),
        reminderIntervalDays: intVal(0),
      }),
    ]),
    'invalid 0-day interval denied'
  );
  assertDenied(await deleteDoc('alice', 'users/alice'), 'deleting reminder doc denied');
});

await runTest('6. Personal default currency & creator-only group currency rules', async () => {
  // --- Personal default currency in users/{userId} ---
  // Alice saves only defaultCurrency (no reminder fields yet) -> ALLOW
  assertOk(
    await commit('alice', [
      setWrite('users/alice', { defaultCurrency: str('USD') }, ['updatedAt']),
    ]),
    'alice sets personal defaultCurrency alone'
  );
  assertOk(await getDoc('alice', 'users/alice'), 'alice reads own defaultCurrency');
  assertDenied(await getDoc('bob', 'users/alice'), 'bob cannot read alice preferences');

  // Alice merges reminder preferences alongside existing defaultCurrency -> ALLOW
  assertOk(
    await commit('alice', [
      updateWrite(
        'users/alice',
        {
          reminderEnabled: boolVal(true),
          reminderIntervalDays: intVal(14),
        },
        ['reminderEnabled', 'reminderIntervalDays'],
        ['updatedAt']
      ),
    ]),
    'alice merges reminder preferences with existing defaultCurrency'
  );

  // Alice updates defaultCurrency while keeping reminder preferences -> ALLOW
  assertOk(
    await commit('alice', [
      updateWrite(
        'users/alice',
        { defaultCurrency: str('EUR') },
        ['defaultCurrency'],
        ['updatedAt']
      ),
    ]),
    'alice updates defaultCurrency alongside reminder preferences'
  );

  // Invalid defaultCurrency, unknown fields, other user writes, or delete -> DENY
  assertDenied(
    await commit('alice', [
      updateWrite('users/alice', { defaultCurrency: str('FAKE') }, ['defaultCurrency']),
    ]),
    'unsupported personal defaultCurrency denied'
  );
  assertDenied(
    await commit('alice', [
      setWrite('users/alice', { defaultCurrency: str('USD'), isAdmin: boolVal(true) }),
    ]),
    'unexpected extra field on user doc denied'
  );
  assertDenied(
    await commit('bob', [
      updateWrite('users/alice', { defaultCurrency: str('GBP') }, ['defaultCurrency']),
    ]),
    'bob cannot update alice defaultCurrency'
  );
  assertDenied(await deleteDoc('alice', 'users/alice'), 'cannot delete own user doc');

  // --- Group creation currency validation ---
  assertDenied(
    await commit('alice', [
      setWrite(
        'groups/g_bad',
        {
          name: str('Bad Currency Group'),
          kind: str('shared'),
          creatorId: str('alice'),
          memberIds: arr([str('alice')]),
          currency: str('FAKE'),
        },
        ['createdAt']
      ),
    ]),
    'creating group with unsupported currency denied'
  );

  assertOk(
    await commit('alice', [
      setWrite(
        'groups/g_new',
        {
          name: str('USD Trip'),
          kind: str('trip'),
          creatorId: str('alice'),
          memberIds: arr([str('alice')]),
          currency: str('USD'),
        },
        ['createdAt']
      ),
    ]),
    'creating group with supported USD currency allowed'
  );

  // Seed legacy group (no currency field) and an existing group (USD) with both alice (creator) & bob (member)
  await commit(null, [
    setWrite('groups/g_legacy', {
      name: str('Old Group'),
      kind: str('shared'),
      creatorId: str('alice'),
      memberIds: arr([str('alice'), str('bob')]),
    }),
    setWrite('groups/g_shared', {
      name: str('New Group'),
      kind: str('shared'),
      creatorId: str('alice'),
      memberIds: arr([str('alice'), str('bob')]),
      currency: str('USD'),
    }),
    setWrite('invitations/INV_CURR_001', {
      groupId: str('g_shared'),
      creatorId: str('alice'),
    }),
  ], { admin: true });

  // Ordinary member Bob CANNOT set or change currency on legacy or existing group -> DENY
  assertDenied(
    await commit('bob', [
      updateWrite('groups/g_legacy', { currency: str('USD') }, ['currency']),
    ]),
    'ordinary member cannot set currency on legacy group'
  );
  assertDenied(
    await commit('bob', [
      updateWrite('groups/g_shared', { currency: str('EUR') }, ['currency']),
    ]),
    'ordinary member cannot change currency on existing group'
  );

  // Outsider CANNOT change group currency -> DENY
  assertDenied(
    await commit('outsider', [
      updateWrite('groups/g_shared', { currency: str('EUR') }, ['currency']),
    ]),
    'outsider cannot change group currency'
  );

  // Joiner Charlie CANNOT sneak a currency change into the join update -> DENY
  assertDenied(
    await commit('charlie', [
      updateWrite(
        'groups/g_shared',
        {
          memberIds: arr([str('alice'), str('bob'), str('charlie')]),
          inviteToken: str('INV_CURR_001'),
          currency: str('JPY'),
        },
        ['memberIds', 'inviteToken', 'currency']
      ),
    ]),
    'joiner cannot modify currency while joining'
  );

  // Creator Alice CANNOT set unsupported currency or change name alongside currency -> DENY
  assertDenied(
    await commit('alice', [
      updateWrite('groups/g_shared', { currency: str('FAKE') }, ['currency']),
    ]),
    'creator cannot set unsupported group currency'
  );
  assertDenied(
    await commit('alice', [
      updateWrite(
        'groups/g_shared',
        { currency: str('EUR'), name: str('Renamed') },
        ['currency', 'name']
      ),
    ]),
    'creator cannot change group name together with currency'
  );

  // Creator Alice CAN change currency on both legacy group and existing group -> ALLOW
  assertOk(
    await commit('alice', [
      updateWrite('groups/g_legacy', { currency: str('GBP') }, ['currency']),
    ]),
    'creator sets currency on legacy group'
  );
  assertOk(
    await commit('alice', [
      updateWrite('groups/g_shared', { currency: str('EUR') }, ['currency']),
    ]),
    'creator changes currency on existing group'
  );

  // Both members can read the updated shared group document
  assertOk(await getDoc('alice', 'groups/g_shared'), 'creator reads updated group');
  assertOk(await getDoc('bob', 'groups/g_shared'), 'member reads updated shared group currency');
  assertDenied(await getDoc('outsider', 'groups/g_shared'), 'outsider still cannot read group');

  // Unused app_settings / app_admins collections remain closed (default deny)
  assertDenied(await getDoc('alice', 'app_settings/currency'), 'removed app_settings denied');
  assertDenied(await getDoc('alice', 'app_admins/alice'), 'removed app_admins denied');
});

await runTest('7. Creator-only permanent group deletion (subcollections, invitations, and group doc)', async () => {
  // Seed group g1 (creator: alice, members: alice, bob) and group g2 (creator: bob, members: bob, alice)
  // plus debts, payments, expenses, activities, invitations (created by both alice and bob), and personal user docs.
  await commit(null, [
    setWrite('groups/g1', {
      name: str('Ella Trip'),
      kind: str('trip'),
      creatorId: str('alice'),
      memberIds: arr([str('alice'), str('bob')]),
      memberNames: map({ alice: str('Alice'), bob: str('Bob') }),
      currency: str('LKR'),
    }),
    setWrite('groups/g1/debts/d1', {
      groupId: str('g1'),
      debtorId: str('bob'),
      creditorId: str('alice'),
      amount: num(100),
      creatorId: str('alice'),
      status: str('open'),
    }),
    setWrite('groups/g1/payments/p1', {
      groupId: str('g1'),
      payerId: str('bob'),
      recipientId: str('alice'),
      amount: num(50),
      status: str('confirmed'),
      createdBy: str('bob'),
    }),
    setWrite('groups/g1/expenses/e1', {
      groupId: str('g1'),
      title: str('Hotel'),
      amount: num(200),
      paidById: str('alice'),
      participantIds: arr([str('alice'), str('bob')]),
      shares: map({ alice: num(100), bob: num(100) }),
      creatorId: str('alice'),
    }),
    setWrite('groups/g1/activities/debt_added_d1', {
      groupId: str('g1'),
      type: str('debt_added'),
      actorId: str('alice'),
      recordId: str('d1'),
      targetUserId: str('bob'),
      debtorId: str('bob'),
      creditorId: str('alice'),
      amount: num(100),
    }),
    setWrite('invitations/INV_G1_ALICE', {
      groupId: str('g1'),
      creatorId: str('alice'),
    }),
    setWrite('invitations/INV_G1_BOB', {
      groupId: str('g1'),
      creatorId: str('bob'),
    }),
    setWrite('groups/g2', {
      name: str('Bob Group'),
      kind: str('shared'),
      creatorId: str('bob'),
      memberIds: arr([str('bob'), str('alice')]),
      currency: str('LKR'),
    }),
    setWrite('groups/g2/debts/d2', {
      groupId: str('g2'),
      debtorId: str('alice'),
      creditorId: str('bob'),
      amount: num(80),
      creatorId: str('bob'),
      status: str('open'),
    }),
    setWrite('invitations/INV_G2_BOB', {
      groupId: str('g2'),
      creatorId: str('bob'),
    }),
    setWrite('users/alice', {
      defaultCurrency: str('LKR'),
      reminderEnabled: boolVal(true),
      reminderIntervalDays: intVal(14),
    }),
  ], { admin: true });

  // Unfiltered listing of invitations is still denied even for creators
  assertDenied(await listDocs('alice', 'invitations'), 'unfiltered invitations list denied for alice');
  assertDenied(await listDocs('bob', 'invitations'), 'unfiltered invitations list denied for bob');

  // Non-creator member (bob) and outsider CANNOT query g1 invitations or delete g1 records
  assertDenied(await queryInvitationsByGroup('bob', 'g1'), 'non-creator bob cannot list g1 invitations');
  assertDenied(await queryInvitationsByGroup('outsider', 'g1'), 'outsider cannot list g1 invitations');
  assertDenied(await deleteDoc('bob', 'groups/g1/debts/d1'), 'non-creator bob cannot delete g1 debt');
  assertDenied(await deleteDoc('bob', 'groups/g1/payments/p1'), 'non-creator bob cannot delete g1 payment');
  assertDenied(await deleteDoc('bob', 'groups/g1/expenses/e1'), 'non-creator bob cannot delete g1 expense');
  assertDenied(await deleteDoc('bob', 'groups/g1/activities/debt_added_d1'), 'non-creator bob cannot delete g1 activity');
  assertDenied(await deleteDoc('bob', 'groups/g1'), 'non-creator bob cannot delete g1');
  assertDenied(await deleteDoc('outsider', 'groups/g1'), 'outsider cannot delete g1');

  // Creator alice CANNOT delete Bob's group g2 or g2's records or g2's invitations query
  assertDenied(await queryInvitationsByGroup('alice', 'g2'), 'alice cannot list invitations for g2 she did not create');
  assertDenied(await deleteDoc('alice', 'groups/g2/debts/d2'), 'alice cannot delete g2 debt');
  assertDenied(await deleteDoc('alice', 'groups/g2'), 'alice cannot delete g2');

  // Non-creator member (bob) CANNOT set deleting: true on g1
  assertDenied(
    await commit('bob', [
      updateWrite('groups/g1', { deleting: boolVal(true) }, ['deleting']),
    ]),
    'non-creator bob cannot set deleting flag on g1'
  );

  // Creator alice marks g1 as deleting before deleting confirmed payments/settled debts/subcollections
  assertOk(
    await commit('alice', [
      updateWrite('groups/g1', { deleting: boolVal(true) }, ['deleting']),
    ]),
    'creator alice marks g1 deleting: true'
  );

  // Seed 25 extra debts to verify multi-document batch deletes pass Firestore rules read caching
  const extraDebtSeeds = [];
  const extraDebtDeletes = [];
  for (let i = 0; i < 25; i++) {
    extraDebtSeeds.push(
      setWrite(`groups/g1/debts/d_batch_${i}`, {
        groupId: str('g1'),
        debtorId: str('bob'),
        creditorId: str('alice'),
        amount: num(10 + i),
        creatorId: str('alice'),
        status: str('open'),
      })
    );
    extraDebtDeletes.push(deleteWrite(`groups/g1/debts/d_batch_${i}`));
  }
  await commit(null, extraDebtSeeds, { admin: true });

  // Creator alice CAN query g1 invitations (even ones created by bob) and batch-delete all g1 data, then delete g1 last
  assertOk(await queryInvitationsByGroup('alice', 'g1'), 'creator alice queries g1 invitations');
  assertOk(
    await commit('alice', [
      ...extraDebtDeletes,
      deleteWrite('groups/g1/debts/d1'),
      deleteWrite('groups/g1/payments/p1'),
      deleteWrite('groups/g1/expenses/e1'),
      deleteWrite('groups/g1/activities/debt_added_d1'),
      deleteWrite('invitations/INV_G1_ALICE'),
      deleteWrite('invitations/INV_G1_BOB'),
    ]),
    'creator alice deletes all g1 related records (31 docs) in a single batch'
  );
  assertOk(await deleteDoc('alice', 'groups/g1'), 'creator alice deletes g1 document last');

  // Personal user doc remains untouched and cannot be deleted
  assertOk(await getDoc('alice', 'users/alice'), 'alice personal settings still exist');
  assertDenied(await deleteDoc('alice', 'users/alice'), 'alice personal settings still cannot be deleted');
  // Other group g2 remains completely untouched
  assertOk(await getDoc('bob', 'groups/g2'), 'g2 remains untouched');
  assertOk(await getDoc('bob', 'groups/g2/debts/d2'), 'g2 debt remains untouched');
});

await runTest('8. Circular debtOffsets + atomic debt offset updates + debt_offset activities', async () => {
  await commit(null, [
    setWrite('groups/g1', {
      name: str('Trip'),
      kind: str('trip'),
      creatorId: str('alice'),
      memberIds: arr([str('alice'), str('bob'), str('carol')]),
      currency: str('LKR'),
    }),
    setWrite('groups/g2', {
      name: str('House'),
      kind: str('shared'),
      creatorId: str('bob'),
      memberIds: arr([str('alice'), str('bob'), str('carol')]),
      currency: str('LKR'),
    }),
    setWrite('groups/g_private', {
      name: str('Secret'),
      kind: str('shared'),
      creatorId: str('alice'),
      memberIds: arr([str('alice'), str('bob')]),
      currency: str('LKR'),
    }),
    setWrite('groups/g1/debts/d_ab', {
      groupId: str('g1'),
      debtorId: str('alice'),
      creditorId: str('bob'),
      amount: num(100),
      creatorId: str('alice'),
      status: str('open'),
    }),
    setWrite('groups/g2/debts/d_bc', {
      groupId: str('g2'),
      debtorId: str('bob'),
      creditorId: str('carol'),
      amount: num(80),
      creatorId: str('bob'),
      status: str('open'),
    }),
    setWrite('groups/g1/debts/d_ca', {
      groupId: str('g1'),
      debtorId: str('carol'),
      creditorId: str('alice'),
      amount: num(70),
      creatorId: str('carol'),
      status: str('open'),
    }),
  ], { admin: true });

  const baseAllocations = arr([
    map({
      groupId: str('g1'),
      groupName: str('Trip'),
      debtId: str('d_ab'),
      debtorId: str('alice'),
      creditorId: str('bob'),
      originalDebtAmount: num(100),
      expectedRemainingAmount: num(100),
      expectedPriorOffsetAmount: num(0),
      offsetAmount: num(70),
      settlesDebtFully: boolVal(false),
    }),
    map({
      groupId: str('g2'),
      groupName: str('House'),
      debtId: str('d_bc'),
      debtorId: str('bob'),
      creditorId: str('carol'),
      originalDebtAmount: num(80),
      expectedRemainingAmount: num(80),
      expectedPriorOffsetAmount: num(0),
      offsetAmount: num(70),
      settlesDebtFully: boolVal(false),
    }),
    map({
      groupId: str('g1'),
      groupName: str('Trip'),
      debtId: str('d_ca'),
      debtorId: str('carol'),
      creditorId: str('alice'),
      originalDebtAmount: num(70),
      expectedRemainingAmount: num(70),
      expectedPriorOffsetAmount: num(0),
      offsetAmount: num(70),
      settlesDebtFully: boolVal(true),
    }),
  ]);

  // Requester alice CANNOT pre-approve bob on create -> DENY
  assertDenied(
    await commit('alice', [
      setWrite('debtOffsets/bad_preapprove', {
        currency: str('LKR'),
        offsetAmount: num(70),
        requesterId: str('alice'),
        participantIds: arr([str('alice'), str('bob'), str('carol')]),
        participantNames: map({ alice: str('Alice'), bob: str('Bob'), carol: str('Carol') }),
        groupIds: arr([str('g1'), str('g2')]),
        groupNames: map({ g1: str('Trip'), g2: str('House') }),
        allocations: baseAllocations,
        affectedDebtKeys: arr([str('g1/d_ab'), str('g2/d_bc'), str('g1/d_ca')]),
        approvals: map({ alice: str('accepted'), bob: str('accepted'), carol: str('pending') }),
        status: str('pending'),
      }, ['createdAt', 'updatedAt']),
    ]),
    'requester cannot pre-approve bob'
  );

  // Requester alice CANNOT include g_private where carol is not a member -> DENY
  assertDenied(
    await commit('alice', [
      setWrite('debtOffsets/bad_group', {
        currency: str('LKR'),
        offsetAmount: num(70),
        requesterId: str('alice'),
        participantIds: arr([str('alice'), str('bob'), str('carol')]),
        participantNames: map({ alice: str('Alice'), bob: str('Bob'), carol: str('Carol') }),
        groupIds: arr([str('g_private')]),
        groupNames: map({ g_private: str('Secret') }),
        allocations: baseAllocations,
        affectedDebtKeys: arr([str('g1/d_ab'), str('g2/d_bc'), str('g1/d_ca')]),
        approvals: map({ alice: str('accepted'), bob: str('pending'), carol: str('pending') }),
        status: str('pending'),
      }, ['createdAt', 'updatedAt']),
    ]),
    'cannot include group missing participant carol'
  );

  // Valid create by alice -> ALLOW
  assertOk(
    await commit('alice', [
      setWrite('debtOffsets/off1', {
        currency: str('LKR'),
        offsetAmount: num(70),
        requesterId: str('alice'),
        participantIds: arr([str('alice'), str('bob'), str('carol')]),
        participantNames: map({ alice: str('Alice'), bob: str('Bob'), carol: str('Carol') }),
        groupIds: arr([str('g1'), str('g2')]),
        groupNames: map({ g1: str('Trip'), g2: str('House') }),
        allocations: baseAllocations,
        affectedDebtKeys: arr([str('g1/d_ab'), str('g2/d_bc'), str('g1/d_ca')]),
        approvals: map({ alice: str('accepted'), bob: str('pending'), carol: str('pending') }),
        status: str('pending'),
      }, ['createdAt', 'updatedAt']),
    ]),
    'alice creates valid 3-person offset request'
  );

  // Outsider cannot read offset request
  assertDenied(await getDoc('outsider', 'debtOffsets/off1'), 'outsider cannot read offset request');
  assertOk(await getDoc('bob', 'debtOffsets/off1'), 'participant bob reads offset request');

  // Bob CANNOT approve on behalf of carol or apply while carol is still pending -> DENY
  assertDenied(
    await commit('bob', [
      updateWrite(
        'debtOffsets/off1',
        {
          approvals: map({ alice: str('accepted'), bob: str('accepted'), carol: str('accepted') }),
          status: str('applied'),
          respondedBy: str('bob'),
        },
        ['approvals', 'status', 'respondedBy'],
        ['appliedAt', 'updatedAt']
      ),
    ]),
    'bob cannot approve for carol'
  );

  // Debt CANNOT be updated directly outside an applied offset batch -> DENY
  assertDenied(
    await commit('alice', [
      updateWrite('groups/g1/debts/d_ab', {
        offsetAmount: num(70),
        status: str('open'),
        lastOffsetRequestId: str('off1'),
      }, ['offsetAmount', 'status', 'lastOffsetRequestId']),
    ]),
    'debt cannot be offset without atomic applied batch'
  );

  // Bob accepts (status remains pending, debts untouched) -> ALLOW
  assertOk(
    await commit('bob', [
      updateWrite(
        'debtOffsets/off1',
        {
          approvals: map({ alice: str('accepted'), bob: str('accepted'), carol: str('pending') }),
        },
        ['approvals'],
        ['updatedAt']
      ),
    ]),
    'bob accepts offset request'
  );

  // Carol accepts & atomically updates debts across g1 & g2 + writes debt_offset activities -> ALLOW
  assertOk(
    await commit('carol', [
      updateWrite(
        'debtOffsets/off1',
        {
          approvals: map({ alice: str('accepted'), bob: str('accepted'), carol: str('accepted') }),
          status: str('applied'),
          respondedBy: str('carol'),
        },
        ['approvals', 'status', 'respondedBy'],
        ['appliedAt', 'updatedAt']
      ),
      updateWrite(
        'groups/g1/debts/d_ab',
        {
          offsetAmount: num(70),
          status: str('open'),
          lastOffsetRequestId: str('off1'),
        },
        ['offsetAmount', 'status', 'lastOffsetRequestId'],
        ['offsetAt']
      ),
      updateWrite(
        'groups/g2/debts/d_bc',
        {
          offsetAmount: num(70),
          status: str('open'),
          lastOffsetRequestId: str('off1'),
        },
        ['offsetAmount', 'status', 'lastOffsetRequestId'],
        ['offsetAt']
      ),
      updateWrite(
        'groups/g1/debts/d_ca',
        {
          offsetAmount: num(70),
          status: str('settled_by_offset'),
          settledBy: str('debt_offset'),
          lastOffsetRequestId: str('off1'),
        },
        ['offsetAmount', 'status', 'settledBy', 'lastOffsetRequestId'],
        ['offsetAt']
      ),
      setWrite('groups/g1/activities/debt_offset_off1', {
        groupId: str('g1'),
        type: str('debt_offset'),
        actorId: str('carol'),
        recordId: str('off1'),
        amount: num(70),
        currency: str('LKR'),
        participantIds: arr([str('alice'), str('bob'), str('carol')]),
        affectedGroupIds: arr([str('g1'), str('g2')]),
        affectedGroupNames: arr([str('Trip'), str('House')]),
      }, ['createdAt']),
      setWrite('groups/g2/activities/debt_offset_off1', {
        groupId: str('g2'),
        type: str('debt_offset'),
        actorId: str('carol'),
        recordId: str('off1'),
        amount: num(70),
        currency: str('LKR'),
        participantIds: arr([str('alice'), str('bob'), str('carol')]),
        affectedGroupIds: arr([str('g1'), str('g2')]),
        affectedGroupNames: arr([str('Trip'), str('House')]),
      }, ['createdAt']),
    ]),
    'carol final accept atomically applies offset across g1 & g2'
  );

  // Once applied, offset request cannot be modified, re-applied, or deleted
  assertDenied(
    await commit('carol', [
      updateWrite(
        'debtOffsets/off1',
        {
          approvals: map({ alice: str('accepted'), bob: str('accepted'), carol: str('accepted') }),
          status: str('applied'),
          respondedBy: str('carol'),
        },
        ['approvals', 'status', 'respondedBy'],
        ['appliedAt', 'updatedAt']
      ),
    ]),
    'applied offset cannot be applied a second time'
  );
  assertDenied(
    await commit('alice', [
      updateWrite('debtOffsets/off1', { status: str('cancelled'), respondedBy: str('alice') }, ['status', 'respondedBy']),
    ]),
    'applied offset cannot be cancelled'
  );
  assertDenied(await deleteDoc('alice', 'debtOffsets/off1'), 'offset requests cannot be deleted');

  // Rejection flow using status/approval 'rejected' leaves debts unchanged
  await commit(null, [
    setWrite('debtOffsets/off_reject', {
      currency: str('LKR'),
      offsetAmount: num(70),
      requesterId: str('alice'),
      participantIds: arr([str('alice'), str('bob'), str('carol')]),
      participantNames: map({ alice: str('Alice'), bob: str('Bob'), carol: str('Carol') }),
      groupIds: arr([str('g1'), str('g2')]),
      groupNames: map({ g1: str('Trip'), g2: str('House') }),
      allocations: baseAllocations,
      affectedDebtKeys: arr([str('g1/d_ab'), str('g2/d_bc'), str('g1/d_ca')]),
      approvals: map({ alice: str('accepted'), bob: str('pending'), carol: str('pending') }),
      status: str('pending'),
    }),
  ], { admin: true });
  assertOk(
    await commit('bob', [
      updateWrite(
        'debtOffsets/off_reject',
        {
          approvals: map({ alice: str('accepted'), bob: str('rejected'), carol: str('pending') }),
          status: str('rejected'),
          respondedBy: str('bob'),
        },
        ['approvals', 'status', 'respondedBy'],
        ['updatedAt']
      ),
    ]),
    'participant bob rejects offset request'
  );
});

await runTest('9. Single-debt deletion, pending payment cancellation, and confirmed-payment protection', async () => {
  await commit(null, [
    setWrite('groups/g1', {
      name: str('House'),
      kind: str('shared'),
      creatorId: str('alice'),
      memberIds: arr([str('alice'), str('bob'), str('carol')]),
      currency: str('LKR'),
    }),
    setWrite('groups/g1/debts/d_bob_open', {
      groupId: str('g1'),
      debtorId: str('carol'),
      creditorId: str('bob'),
      amount: num(300),
      creatorId: str('bob'),
      status: str('open'),
      offsetAmount: num(0),
      hasConfirmedPayment: boolVal(false),
    }),
    setWrite('groups/g1/payments/p_pending', {
      groupId: str('g1'),
      payerId: str('carol'),
      recipientId: str('bob'),
      amount: num(300),
      status: str('pending'),
      createdBy: str('carol'),
      debtId: str('d_bob_open'),
    }),
    setWrite('groups/g1/debts/d_carol_open', {
      groupId: str('g1'),
      debtorId: str('bob'),
      creditorId: str('carol'),
      amount: num(150),
      creatorId: str('carol'),
      status: str('open'),
      offsetAmount: num(0),
      hasConfirmedPayment: boolVal(false),
    }),
    setWrite('groups/g1/debts/d_confirmed', {
      groupId: str('g1'),
      debtorId: str('bob'),
      creditorId: str('alice'),
      amount: num(500),
      creatorId: str('alice'),
      status: str('open'),
      offsetAmount: num(0),
      hasConfirmedPayment: boolVal(false),
    }),
    setWrite('groups/g1/payments/p_to_confirm', {
      groupId: str('g1'),
      payerId: str('bob'),
      recipientId: str('alice'),
      amount: num(100),
      status: str('pending'),
      createdBy: str('bob'),
      debtId: str('d_confirmed'),
    }),
  ], { admin: true });

  // Non-creator member Carol and outsider CANNOT delete Bob's debt or cancel pending payment via cancelledForDebtId
  assertDenied(await deleteDoc('carol', 'groups/g1/debts/d_bob_open'), 'non-creator carol cannot delete bob debt');
  assertDenied(await deleteDoc('outsider', 'groups/g1/debts/d_bob_open'), 'outsider cannot delete bob debt');
  assertDenied(
    await commit('carol', [
      updateWrite(
        'groups/g1/payments/p_pending',
        { status: str('cancelled'), cancelledBy: str('carol'), cancelledForDebtId: str('d_bob_open') },
        ['status', 'cancelledBy', 'cancelledForDebtId'],
        ['cancelledAt']
      ),
      deleteWrite('groups/g1/debts/d_bob_open'),
    ]),
    'non-creator cannot cancel pending payment for debt delete'
  );

  // Debt creator Bob CAN atomically delete his open debt and cancel the linked pending payment
  assertOk(
    await commit('bob', [
      updateWrite(
        'groups/g1/payments/p_pending',
        { status: str('cancelled'), cancelledBy: str('bob'), cancelledForDebtId: str('d_bob_open') },
        ['status', 'cancelledBy', 'cancelledForDebtId'],
        ['cancelledAt']
      ),
      deleteWrite('groups/g1/debts/d_bob_open'),
    ]),
    'debt creator bob deletes open debt and cancels linked pending payment'
  );

  // Group creator Alice CAN delete another member's open unconfirmed debt
  assertOk(await deleteDoc('alice', 'groups/g1/debts/d_carol_open'), 'group creator alice deletes carol open debt');

  // Confirming a payment atomically marks hasConfirmedPayment: true on the covered open debt
  assertOk(
    await commit('alice', [
      updateWrite(
        'groups/g1/payments/p_to_confirm',
        { status: str('confirmed'), confirmedBy: str('alice') },
        ['status', 'confirmedBy'],
        ['confirmedAt']
      ),
      updateWrite(
        'groups/g1/debts/d_confirmed',
        { hasConfirmedPayment: boolVal(true), confirmedPaymentId: str('p_to_confirm') },
        ['hasConfirmedPayment', 'confirmedPaymentId']
      ),
    ]),
    'confirmPayment stamps hasConfirmedPayment on covered debt'
  );

  // Once hasConfirmedPayment == true, EVEN the group creator cannot delete the debt or confirmed payment on an active group
  assertDenied(await deleteDoc('alice', 'groups/g1/debts/d_confirmed'), 'creator cannot delete debt with confirmed payment history');
  assertDenied(await deleteDoc('alice', 'groups/g1/payments/p_to_confirm'), 'creator cannot delete confirmed payment on active group');
  assertDenied(
    await commit('alice', [
      updateWrite('groups/g1/payments/p_to_confirm', { status: str('cancelled') }, ['status']),
    ]),
    'confirmed payment cannot be modified'
  );
});

await runTest('10. Private owner-only users/{userId}/deviceTokens/{tokenId}', async () => {
  // Owner alice creates valid Android token doc
  assertOk(
    await commit('alice', [
      setWrite(
        'users/alice/deviceTokens/tok_phone_1',
        { token: str('fcm_token_valid_12345'), platform: str('android') },
        ['updatedAt']
      ),
    ]),
    'alice creates own device token'
  );
  assertOk(await getDoc('alice', 'users/alice/deviceTokens/tok_phone_1'), 'alice reads own device token');

  // Other user & unauthenticated caller denied read/write/delete
  assertDenied(await getDoc('bob', 'users/alice/deviceTokens/tok_phone_1'), 'bob cannot read alice device token');
  assertDenied(await getDoc(null, 'users/alice/deviceTokens/tok_phone_1'), 'unauthenticated cannot read device token');
  assertDenied(
    await commit('bob', [
      setWrite(
        'users/alice/deviceTokens/tok_evil',
        { token: str('fcm_token_spoof_12345'), platform: str('android') },
        ['updatedAt']
      ),
    ]),
    'bob cannot write alice device token'
  );
  assertDenied(await deleteDoc('bob', 'users/alice/deviceTokens/tok_phone_1'), 'bob cannot delete alice device token');

  // Invalid platform, too-short token, and non-server updatedAt denied
  assertDenied(
    await commit('alice', [
      setWrite(
        'users/alice/deviceTokens/tok_bad_plat',
        { token: str('fcm_token_valid_12345'), platform: str('blackberry') },
        ['updatedAt']
      ),
    ]),
    'invalid platform denied'
  );
  assertDenied(
    await commit('alice', [
      setWrite(
        'users/alice/deviceTokens/tok_short',
        { token: str('short'), platform: str('android') },
        ['updatedAt']
      ),
    ]),
    'too-short token denied'
  );
  assertDenied(
    await commit('alice', [
      setWrite(
        'users/alice/deviceTokens/tok_bad_ts',
        { token: str('fcm_token_valid_12345'), platform: str('android'), updatedAt: ts(new Date()) }
      ),
    ]),
    'non-server updatedAt denied'
  );

  // Owner updates and deletes own device token
  assertOk(
    await commit('alice', [
      updateWrite(
        'users/alice/deviceTokens/tok_phone_1',
        { token: str('fcm_token_refreshed_999'), platform: str('android') },
        ['token', 'platform'],
        ['updatedAt']
      ),
    ]),
    'alice updates own device token'
  );
  assertOk(await deleteDoc('alice', 'users/alice/deviceTokens/tok_phone_1'), 'alice deletes own device token');
});

console.log(`\nFirestore Rules Emulator Tests: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exit(1);
