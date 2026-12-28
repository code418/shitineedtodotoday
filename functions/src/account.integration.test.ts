/**
 * Integration tests for account deletion against a real Firestore emulator
 * (`npm run test:integration`). Skips without FIRESTORE_EMULATOR_HOST.
 */

import assert from "node:assert/strict";
import test from "node:test";

import {deleteApp, initializeApp} from "firebase-admin/app";
import {getFirestore} from "firebase-admin/firestore";

import {deleteAccountData} from "./account";

const skip = process.env.FIRESTORE_EMULATOR_HOST
  ? false
  : "requires FIRESTORE_EMULATOR_HOST";

const app = initializeApp({projectId: "demo-sintdt"}, "account-tests");
const db = getFirestore(app);
test.after(() => deleteApp(app));

const PATHS = [
  "tasks/t1",
  "occurrences/t1_2026-07-24",
  "tokens/tok",
  "meta/notifications",
  "meta/household",
  "reminderLog/2026-07-24",
];

const seed = (uid: string) =>
  Promise.all(PATHS.map((p) => db.doc(`users/${uid}/${p}`).set({x: 1})));

const remaining = async (uid: string) => {
  const snaps = await Promise.all(
    PATHS.map((p) => db.doc(`users/${uid}/${p}`).get()),
  );
  return snaps.filter((s) => s.exists).length;
};

/** Records the uids it is asked to delete; optionally throws. */
const fakeAuth = (error?: unknown) => {
  const deleted: string[] = [];
  return {
    deleted,
    deleteUser: async (uid: string) => {
      deleted.push(uid);
      if (error) throw error;
    },
  };
};

test("erases every subcollection and the auth user", {skip}, async () => {
  await seed("del-a");
  const auth = fakeAuth();
  await deleteAccountData(db, auth, "del-a");
  assert.equal(await remaining("del-a"), 0);
  assert.deepEqual(auth.deleted, ["del-a"]);
});

test("another user's data is untouched", {skip}, async () => {
  await Promise.all([seed("del-b"), seed("del-b2")]);
  await deleteAccountData(db, fakeAuth(), "del-b");
  assert.equal(await remaining("del-b2"), PATHS.length);
});

test("repeating it succeeds once the auth user is gone", {skip}, async () => {
  await deleteAccountData(
    db,
    fakeAuth({code: "auth/user-not-found"}),
    "del-c",
  );
});

test("any other auth failure is reported", {skip}, async () => {
  await assert.rejects(
    deleteAccountData(db, fakeAuth({code: "auth/internal-error"}), "del-d"),
  );
});
