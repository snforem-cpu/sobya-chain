import test from "node:test";
import assert from "node:assert/strict";
import { qualifyReferralIfComplete } from "../src/airdrop.js";

function mockDb(eligibility) {
  const batches = [];
  const db = {
    prepare(sql) {
      return {
        bind(...values) {
          return {
            first: async () => eligibility,
            sql,
            values,
          };
        },
      };
    },
    async batch(statements) {
      batches.push(statements);
      return [];
    },
  };
  return { db, batches };
}

test("referral is not qualified until all seven tasks are approved", async () => {
  const { db, batches } = mockDb({
    referrer_telegram_id: "100",
    approved_task_count: 6,
    qualified_referral_count: 0,
  });
  assert.equal(await qualifyReferralIfComplete({ DB: db }, "200", 123), false);
  assert.equal(batches.length, 0);
});

test("referral is not qualified after inviter reaches five qualified referrals", async () => {
  const { db, batches } = mockDb({
    referrer_telegram_id: "100",
    approved_task_count: 7,
    qualified_referral_count: 5,
  });
  assert.equal(await qualifyReferralIfComplete({ DB: db }, "200", 123), false);
  assert.equal(batches.length, 0);
});

test("eligible referral queues one reward for inviter and invitee in one batch", async () => {
  const { db, batches } = mockDb({
    referrer_telegram_id: "100",
    approved_task_count: 7,
    qualified_referral_count: 4,
  });
  assert.equal(await qualifyReferralIfComplete({ DB: db }, "200", 123), true);
  assert.equal(batches.length, 1);
  assert.equal(batches[0].length, 3);
});

test("referral budget exhaustion does not throw or affect the caller's core reward flow", async () => {
  const { db } = mockDb({
    referrer_telegram_id: "100",
    approved_task_count: 7,
    qualified_referral_count: 0,
  });
  db.batch = async () => { throw new Error("airdrop_budget_exhausted"); };
  assert.equal(await qualifyReferralIfComplete({ DB: db }, "200", 123), false);
});


test("a transient referral database failure can be retried without duplicating rewards", async () => {
  const { db, batches } = mockDb({
    referrer_telegram_id: "100",
    approved_task_count: 7,
    qualified_referral_count: 0,
  });
  let attempts = 0;
  db.batch = async statements => {
    attempts += 1;
    batches.push(statements);
    if (attempts === 1) throw new Error("temporary_database_error");
    return [];
  };

  await assert.rejects(
    qualifyReferralIfComplete({ DB: db }, "200", 123),
    /temporary_database_error/,
  );
  assert.equal(await qualifyReferralIfComplete({ DB: db }, "200", 124), true);
  assert.equal(attempts, 2);
  assert.equal(batches[1].length, 3);
});


test("a transient referral database failure can be retried without losing eligibility", async () => {
  const { db, batches } = mockDb({
    referrer_telegram_id: "100",
    approved_task_count: 7,
    qualified_referral_count: 0,
  });
  let attempts = 0;
  db.batch = async (statements) => {
    attempts += 1;
    if (attempts === 1) throw new Error("temporary_database_error");
    batches.push(statements);
    return [];
  };

  await assert.rejects(
    qualifyReferralIfComplete({ DB: db }, "200", 123),
    /temporary_database_error/,
  );
  assert.equal(await qualifyReferralIfComplete({ DB: db }, "200", 124), true);
  assert.equal(attempts, 2);
  assert.equal(batches.length, 1);
});
