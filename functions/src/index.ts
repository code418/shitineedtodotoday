import {initializeApp} from "firebase-admin/app";
import {getAuth} from "firebase-admin/auth";
import {getFirestore} from "firebase-admin/firestore";
import {getMessaging} from "firebase-admin/messaging";
import {logger, setGlobalOptions} from "firebase-functions/v2";
import {HttpsError, onCall} from "firebase-functions/v2/https";
import {onSchedule} from "firebase-functions/v2/scheduler";

import {deleteAccountData} from "./account";
import {
  claimDay,
  computeOutstanding,
  loadDueUser,
  releaseClaim,
} from "./dispatch";
import {minuteOfDayInZone} from "./reminder";

// Run all functions in London (europe-west2) — the region closest to our
// users — to keep latency and data residency tight.
setGlobalOptions({region: "europe-west2"});

initializeApp();

const TIME_ZONE = "Europe/London";
// Tolerance of 14 means the window is [nudge, nudge+14], which is narrower than
// one 15-minute tick interval — so exactly one tick can fire per nudge time
// (prevents double-sends when two consecutive ticks both fall in a wider window).
const TICK_TOLERANCE_MINUTES = 14;

// Users processed concurrently per chunk — large enough to be fast, small
// enough to stay well within Cloud Functions memory and Firestore quota limits.
const CHUNK = 25;

// FCM's sendEachForMulticast accepts at most 500 tokens per call.
const MAX_MULTICAST_TOKENS = 500;

/**
 * Reminder dispatcher.
 *
 * Runs every 15 minutes. For each user it reads their notification prefs (and,
 * only when the nudge is due, their active tasks), sends a single gentle daily
 * nudge at their chosen time (respecting quiet hours) when there is genuinely
 * something outstanding, and pushes it to their registered FCM device tokens. This server-driven push
 * is the app's reminder mechanism — no on-device local notifications.
 *
 * "Outstanding" mirrors what the client actually renders on today's checklist
 * — see `outstandingTaskIds`, which is where that rule lives.
 *
 * Push copy is always the clean register (the OS-level notification, like the
 * launcher label, stays clean regardless of the in-app profanity toggle).
 *
 * Users are processed in parallel chunks to avoid serial timeout at scale.
 */
export const sendDueReminders = onSchedule(
  {schedule: "every 15 minutes", timeZone: TIME_ZONE},
  async () => {
    const db = getFirestore();
    const messaging = getMessaging();
    // A single wall-clock instant for the whole tick; each user's local minute
    // and calendar day are derived from it in THEIR zone (below), not globally.
    const now = new Date();

    // Enumerate users via their registered device tokens. We can't list the
    // `users` collection directly: those parent docs are never written (the app
    // only ever creates subcollections), so `collection('users').get()` returns
    // nothing. A collectionGroup over `tokens` finds exactly the users who can
    // receive a push — with their tokens already in hand.
    const tokenDocs = await db.collectionGroup("tokens").get();
    const tokensByUser = new Map<string, string[]>();
    for (const doc of tokenDocs.docs) {
      const uid = doc.ref.parent.parent?.id;
      if (!uid) continue;
      const token = (doc.get("token") as string | undefined) ?? doc.id;
      if (!token) continue;
      const existing = tokensByUser.get(uid);
      if (existing) {
        existing.push(token);
      } else {
        tokensByUser.set(uid, [token]);
      }
    }

    let pushed = 0;
    let recipients = 0;

    /**
     * Process a single user: read prefs and, if the nudge is due, active
     * tasks; evaluate recurrence to decide if there's genuinely something to
     * do today, send a push to their [tokens] if the nudge should fire, and
     * prune stale tokens.
     */
    async function processUser(
      uid: string,
      tokens: string[],
    ): Promise<{recipients: number; pushed: number}> {
      if (tokens.length === 0) return {recipients: 0, pushed: 0};

      // Prefs first: they alone decide whether this tick is the user's nudge
      // time; the task query only runs for the few who are due.
      const due = await loadDueUser(
        db,
        uid,
        now,
        TIME_ZONE,
        TICK_TOLERANCE_MINUTES,
      );
      if (due === null) return {recipients: 0, pushed: 0};
      const {todayLocal, activeTasks} = due;

      const outstanding = await computeOutstanding(
        db,
        uid,
        todayLocal,
        activeTasks,
        (limit) =>
          logger.warn(
            `overdue scan hit the ${limit}-doc cap for uid=${uid} ` +
              "— older carried-forward work may be missed",
          ),
      );
      if (outstanding.size === 0) return {recipients: 0, pushed: 0};

      // Claim the day before sending — at-least-once delivery means this tick
      // can run twice, and claimDay wins-or-defers atomically via create().
      if (!(await claimDay(db, uid, todayLocal, now))) {
        return {recipients: 0, pushed: 0};
      }

      // sendEachForMulticast rejects when handed more than 500 tokens, so send
      // in chunks (a device that reinstalls can accrue stale tokens over time).
      const notification = {
        title: "Stuff I Need To Do Today",
        body: "You've got things lined up for today — open when you're ready.",
      };
      const stale: string[] = [];
      let pushed = 0;
      try {
        for (let t = 0; t < tokens.length; t += MAX_MULTICAST_TOKENS) {
          const batch = tokens.slice(t, t + MAX_MULTICAST_TOKENS);
          const result = await messaging.sendEachForMulticast({
            tokens: batch,
            notification,
          });
          pushed += result.successCount;
          // Prune tokens the device no longer accepts so we don't keep retrying.
          result.responses.forEach((r, i) => {
            const code = r.error?.code ?? "";
            if (
              !r.success &&
              (code.includes("registration-token-not-registered") ||
                code.includes("invalid-argument"))
            ) {
              stale.push(batch[i]);
            }
          });
        }
      } finally {
        // Release the claim if the nudge reached nobody, so a retry of this
        // tick can try again. Holding a claim we never made good on would turn
        // one transient FCM failure into a silently skipped day.
        if (pushed === 0) await releaseClaim(db, uid, todayLocal);
      }
      await Promise.all(
        stale.map((t) =>
          db.doc(`users/${uid}/tokens/${t}`).delete().catch(() => undefined),
        ),
      );

      return {recipients: 1, pushed};
    }

    // Process users in bounded-concurrency chunks to avoid timeout at scale.
    // Each user is isolated: one user's transient Firestore/FCM error must not
    // reject the whole batch and skip everyone else's reminder this tick.
    const entries = [...tokensByUser.entries()];
    for (let i = 0; i < entries.length; i += CHUNK) {
      const slice = entries.slice(i, i + CHUNK);
      const results = await Promise.all(
        slice.map(([uid, tokens]) =>
          processUser(uid, tokens).catch((err) => {
            logger.error(`processUser failed for uid=${uid}`, err);
            return {recipients: 0, pushed: 0};
          }),
        ),
      );
      for (const r of results) {
        recipients += r.recipients;
        pushed += r.pushed;
      }
    }

    logger.info(
      `sendDueReminders tick — ${TIME_ZONE} minute=` +
        `${minuteOfDayInZone(now, TIME_ZONE)}, ` +
        `recipients=${recipients}, pushes=${pushed}`,
    );
  },
);

/**
 * Permanently deletes the caller's account and everything stored for it.
 *
 * The uid comes only from the verified auth token, never from the request, so
 * a caller can only ever delete themselves. Guests (anonymous users) can call
 * it too: their data is theirs to erase.
 */
export const deleteAccount = onCall({timeoutSeconds: 120}, async (request) => {
  const uid = request.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Sign in first.");
  try {
    await deleteAccountData(getFirestore(), getAuth(), uid);
  } catch (error) {
    logger.error("deleteAccount failed", error);
    throw new HttpsError("internal", "Couldn't delete the account.");
  }
  return {deleted: true};
});
