/**
 * Account deletion: erases everything stored for a user, then the user.
 *
 * Kept apart from index.ts (like dispatch.ts) so the real Firestore deletes are
 * exercised against the emulator in account.integration.test.ts.
 */

/** The one Auth operation deletion needs (firebase-admin's `Auth` has it). */
export interface UserDeleter {
  deleteUser(uid: string): Promise<void>;
}

/**
 * Deletes `users/{uid}` with every subcollection, then the Auth user.
 *
 * Data first: while the Auth user still exists, a failure part-way leaves
 * someone who can sign in and try again. The other way round could strand
 * their data with nobody able to reach it. Safe to repeat: deleting nothing is
 * a no-op, and an already-deleted Auth user counts as success.
 */
export async function deleteAccountData(
  db: FirebaseFirestore.Firestore,
  auth: UserDeleter,
  uid: string,
): Promise<void> {
  // The parent doc is never written, but recursiveDelete still finds the
  // subcollections beneath it.
  await db.recursiveDelete(db.doc(`users/${uid}`));
  try {
    await auth.deleteUser(uid);
  } catch (error) {
    if ((error as {code?: unknown})?.code !== "auth/user-not-found") {
      throw error;
    }
  }
}
