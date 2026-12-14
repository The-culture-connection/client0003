/**
 * In-app events (livestream + speed-networking breakouts).
 *
 * Data model — `app_events/{eventId}`:
 *   title, description, opens_at (Timestamp), status 'draft' | 'published',
 *   phase 'waiting' | 'live' | 'breakouts' | 'ended', youtube_url,
 *   youtube_video_id, breakout_round, breakout_minutes, breakout_ends_at,
 *   created_at, updated_at.
 *   Admins edit the doc directly from the portal (In-app events tab); only the
 *   breakout lifecycle below goes through callables.
 * Subcollections:
 *   presence/{uid}   — { uid, name, photo_url, joined_at, last_seen } heartbeat
 *   messages/{id}    — livestream chat { sender_id, author_name, author_photo, text, created_at }
 *   rooms/{roomId}   — one breakout room per pair (or trio) per round:
 *     { round, participant_ids (sorted), participants {uid: {name, photo_url}},
 *       why {viewerUid: {partnerUid: [reason lines]}}, score, status 'open' | 'closed',
 *       ends_at, created_at, continue_uids [], dm_thread_ids [] }
 *   rooms/{roomId}/messages/{id} — { sender_id, text, created_at }
 *
 * Callables:
 *   startAppEventBreakouts({eventId, minutes})  — admin: pair everyone present
 *   endAppEventBreakouts({eventId})             — admin: close rooms, back to the stream
 *   continueAppEventChat({eventId, roomId})     — participant: opt in to keep talking;
 *       when both people in a pair opted in, their DM thread is created and the
 *       breakout conversation is copied into it.
 */

import {onCall, HttpsError} from "firebase-functions/v2/https";
import {initializeApp, getApps} from "firebase-admin/app";
import {FieldValue, Timestamp, getFirestore} from "firebase-admin/firestore";
import * as logger from "firebase-functions/logger";
import {z} from "zod";
import {assertCallerIsNetworkAdmin} from "../helpers/assertNetworkAdmin";
import {scorePair, toMatchCandidate, type MatchCandidate, type PairScore} from "../matching/matchScoring";

if (getApps().length === 0) {
  initializeApp();
}

const db = getFirestore();

/** Someone counts as "in the event" if their heartbeat is this fresh. */
const PRESENCE_WINDOW_MS = 2 * 60 * 1000;
const MAX_POOL = 1000;

const eventIdSchema = z.object({eventId: z.string().trim().min(1)});
const startSchema = eventIdSchema.extend({minutes: z.number().int().min(1).max(60)});
const continueSchema = eventIdSchema.extend({roomId: z.string().trim().min(1)});

function displayName(d: FirebaseFirestore.DocumentData | undefined): string {
  if (!d) return "Member";
  const first = typeof d.first_name === "string" ? d.first_name.trim() : "";
  const last = typeof d.last_name === "string" ? d.last_name.trim() : "";
  const full = `${first} ${last}`.trim();
  if (full) return full;
  if (typeof d.display_name === "string" && d.display_name.trim()) return d.display_name.trim();
  if (typeof d.name === "string" && d.name.trim()) return d.name.trim();
  return "Member";
}

function photoUrl(d: FirebaseFirestore.DocumentData | undefined): string | null {
  const p = d?.photo_url;
  return typeof p === "string" && p.trim() ? p.trim() : null;
}

/** Same reasons as the app's `ExpansionMatch.whyLines`, from `viewer`'s side. */
export function whyLines(s: PairScore): string[] {
  const lines: string[] = [];
  for (const g of s.goalMatches) {
    if (lines.length >= 3) break;
    lines.push(g.replace(/\s*\((reverse|A|B)\)\s*$/, ""));
  }
  if (s.aNeedsFromB.length > 0) lines.push(`You could strengthen: ${s.aNeedsFromB.slice(0, 4).join(", ")}`);
  if (s.bNeedsFromA.length > 0) lines.push(`They could learn from you: ${s.bNeedsFromA.slice(0, 4).join(", ")}`);
  if (s.sameCity) lines.push("Same city");
  if (s.sameIndustry) lines.push("Same tribe");
  if (lines.length === 0) lines.push("You haven’t met yet — a fresh connection for your network.");
  return lines;
}

function pairKey(a: string, b: string): string {
  return a < b ? `${a}_${b}` : `${b}_${a}`;
}

/**
 * Greedy pairing: best-scoring pairs first, skipping people already paired and
 * strongly preferring pairs who have not met in an earlier round. An odd person
 * out joins the room where they score best, making a trio.
 */
export function pairUp(
  pool: MatchCandidate[],
  metBefore: Set<string>
): string[][] {
  const edges: {a: number; b: number; w: number}[] = [];
  for (let i = 0; i < pool.length; i++) {
    for (let j = i + 1; j < pool.length; j++) {
      const s = scorePair(pool[i], pool[j]);
      const repeat = metBefore.has(pairKey(pool[i].uid, pool[j].uid));
      edges.push({a: i, b: j, w: s.rawTotal - (repeat ? 100000 : 0)});
    }
  }
  edges.sort((x, y) => y.w - x.w);
  const taken = new Set<number>();
  const rooms: number[][] = [];
  for (const e of edges) {
    if (taken.has(e.a) || taken.has(e.b)) continue;
    taken.add(e.a);
    taken.add(e.b);
    rooms.push([e.a, e.b]);
  }
  for (let i = 0; i < pool.length; i++) {
    if (taken.has(i)) continue;
    // The odd one out: join the pair they fit best.
    let best = 0;
    let bestW = -Infinity;
    rooms.forEach((r, ri) => {
      const w = r.reduce((acc, m) =>
        acc + scorePair(pool[i], pool[m]).rawTotal - (metBefore.has(pairKey(pool[i].uid, pool[m].uid)) ? 100000 : 0), 0);
      if (w > bestW) {
        bestW = w;
        best = ri;
      }
    });
    if (rooms.length > 0) rooms[best].push(i);
    taken.add(i);
  }
  return rooms.map((r) => r.map((i) => pool[i].uid));
}

async function closeOpenRooms(eventRef: FirebaseFirestore.DocumentReference): Promise<number> {
  const open = await eventRef.collection("rooms").where("status", "==", "open").get();
  let batch = db.batch();
  let n = 0;
  for (const d of open.docs) {
    batch.update(d.ref, {status: "closed", closed_at: FieldValue.serverTimestamp()});
    if (++n % 450 === 0) {
      await batch.commit();
      batch = db.batch();
    }
  }
  if (n % 450 !== 0) await batch.commit();
  return n;
}

export const startAppEventBreakouts = onCall({invoker: "public"}, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in required.");
  await assertCallerIsNetworkAdmin(request.auth.uid, {authToken: request.auth.token as Record<string, unknown>});
  const parsed = startSchema.safeParse(request.data);
  if (!parsed.success) throw new HttpsError("invalid-argument", "eventId and minutes (1–60) are required.");
  const {eventId, minutes} = parsed.data;

  const eventRef = db.collection("app_events").doc(eventId);
  const ev = await eventRef.get();
  if (!ev.exists) throw new HttpsError("not-found", "Event not found.");
  if (ev.data()?.phase === "ended") throw new HttpsError("failed-precondition", "This event has ended.");

  // Who is here right now (fresh heartbeat), excluding the admin running it.
  const since = Timestamp.fromMillis(Date.now() - PRESENCE_WINDOW_MS);
  const presence = await eventRef.collection("presence").where("last_seen", ">=", since).limit(MAX_POOL).get();
  const uids = presence.docs.map((d) => d.id).filter((u) => u !== request.auth!.uid);
  if (uids.length < 2) {
    throw new HttpsError("failed-precondition", `Only ${uids.length} member(s) are in the event — at least 2 are needed.`);
  }

  const userDocs = await db.getAll(...uids.map((u) => db.collection("users").doc(u)));
  const data = new Map(userDocs.map((d) => [d.id, d.data() ?? {}]));
  const pool = uids.map((u) => toMatchCandidate(u, data.get(u) ?? {}));

  // Pairs from earlier rounds of this event, so each round meets someone new.
  const earlier = await eventRef.collection("rooms").get();
  const metBefore = new Set<string>();
  for (const r of earlier.docs) {
    const ids = (r.data().participant_ids as string[] | undefined) ?? [];
    for (let i = 0; i < ids.length; i++) for (let j = i + 1; j < ids.length; j++) metBefore.add(pairKey(ids[i], ids[j]));
  }

  await closeOpenRooms(eventRef);

  const round = (typeof ev.data()?.breakout_round === "number" ? ev.data()!.breakout_round : 0) + 1;
  const endsAt = Timestamp.fromMillis(Date.now() + minutes * 60 * 1000);
  const byUid = new Map(pool.map((c) => [c.uid, c]));
  const groups = pairUp(pool, metBefore);

  let batch = db.batch();
  let n = 0;
  for (const group of groups) {
    const ids = [...group].sort();
    const why: Record<string, Record<string, string[]>> = {};
    const participants: Record<string, {name: string; photo_url: string | null}> = {};
    let score = 0;
    for (const viewer of ids) {
      participants[viewer] = {name: displayName(data.get(viewer)), photo_url: photoUrl(data.get(viewer))};
      why[viewer] = {};
      for (const partner of ids) {
        if (partner === viewer) continue;
        const s = scorePair(byUid.get(viewer)!, byUid.get(partner)!);
        why[viewer][partner] = whyLines(s);
        score = Math.max(score, s.weighted);
      }
    }
    batch.set(eventRef.collection("rooms").doc(`r${round}_${ids.join("_")}`.slice(0, 1400)), {
      round,
      participant_ids: ids,
      participants,
      why,
      score,
      status: "open",
      ends_at: endsAt,
      created_at: FieldValue.serverTimestamp(),
      continue_uids: [],
      dm_thread_ids: [],
    });
    if (++n % 450 === 0) {
      await batch.commit();
      batch = db.batch();
    }
  }
  batch.update(eventRef, {
    phase: "breakouts",
    breakout_round: round,
    breakout_minutes: minutes,
    breakout_ends_at: endsAt,
    updated_at: FieldValue.serverTimestamp(),
  });
  await batch.commit();

  logger.info("startAppEventBreakouts", {eventId, round, members: uids.length, rooms: groups.length});
  return {round, rooms: groups.length, members: uids.length};
});

export const endAppEventBreakouts = onCall({invoker: "public"}, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in required.");
  await assertCallerIsNetworkAdmin(request.auth.uid, {authToken: request.auth.token as Record<string, unknown>});
  const parsed = eventIdSchema.safeParse(request.data);
  if (!parsed.success) throw new HttpsError("invalid-argument", "eventId is required.");
  const eventRef = db.collection("app_events").doc(parsed.data.eventId);
  const ev = await eventRef.get();
  if (!ev.exists) throw new HttpsError("not-found", "Event not found.");

  const closed = await closeOpenRooms(eventRef);
  await eventRef.update({
    phase: ev.data()?.phase === "ended" ? "ended" : "live",
    breakout_ends_at: null,
    updated_at: FieldValue.serverTimestamp(),
  });
  return {closed};
});

/** Creates (or reuses) the 1:1 DM thread and copies the pair's breakout messages into it. */
async function openDmFromRoom(
  roomRef: FirebaseFirestore.DocumentReference,
  a: string,
  b: string,
  eventTitle: string
): Promise<string> {
  const [p0, p1] = a < b ? [a, b] : [b, a];
  const threadId = `${p0}_${p1}`;
  const threadRef = db.collection("dm_threads").doc(threadId);
  const msgs = await roomRef.collection("messages").orderBy("created_at", "asc").limit(400).get();
  const mine = msgs.docs.filter((m) => {
    const s = m.data().sender_id;
    return s === a || s === b;
  });
  const last = mine.length > 0 ? mine[mine.length - 1].data() : null;
  const preview = last && typeof last.text === "string" ?
    (last.text.length > 120 ? `${last.text.slice(0, 120)}…` : last.text) :
    `You met at ${eventTitle}`;

  const existing = await threadRef.get();
  let batch = db.batch();
  if (!existing.exists) {
    batch.set(threadRef, {
      participant_ids: [p0, p1],
      created_at: FieldValue.serverTimestamp(),
      updated_at: FieldValue.serverTimestamp(),
      last_preview: preview,
      last_sender_id: last?.sender_id ?? p0,
    });
  } else {
    batch.update(threadRef, {
      updated_at: FieldValue.serverTimestamp(),
      last_preview: preview,
      last_sender_id: last?.sender_id ?? p0,
    });
  }
  let n = 1;
  for (const m of mine) {
    const d = m.data();
    if (typeof d.text !== "string" || !d.text) continue;
    // Same id as the breakout message, so a retry never duplicates it.
    batch.set(threadRef.collection("messages").doc(`breakout_${m.id}`), {
      sender_id: d.sender_id,
      text: d.text,
      created_at: d.created_at ?? FieldValue.serverTimestamp(),
    });
    if (++n % 450 === 0) {
      await batch.commit();
      batch = db.batch();
    }
  }
  await batch.commit();
  return threadId;
}

export const continueAppEventChat = onCall({invoker: "public"}, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in required.");
  const uid = request.auth.uid;
  const parsed = continueSchema.safeParse(request.data);
  if (!parsed.success) throw new HttpsError("invalid-argument", "eventId and roomId are required.");
  const eventRef = db.collection("app_events").doc(parsed.data.eventId);
  const roomRef = eventRef.collection("rooms").doc(parsed.data.roomId);

  const room = await db.runTransaction(async (tx) => {
    const snap = await tx.get(roomRef);
    if (!snap.exists) throw new HttpsError("not-found", "Room not found.");
    const ids = (snap.data()?.participant_ids as string[] | undefined) ?? [];
    if (!ids.includes(uid)) throw new HttpsError("permission-denied", "You are not in this room.");
    tx.update(roomRef, {continue_uids: FieldValue.arrayUnion(uid)});
    const cont = new Set<string>((snap.data()?.continue_uids as string[] | undefined) ?? []);
    cont.add(uid);
    return {ids, cont, threads: new Set<string>((snap.data()?.dm_thread_ids as string[] | undefined) ?? [])};
  });

  const ev = await eventRef.get();
  const title = typeof ev.data()?.title === "string" ? ev.data()!.title : "the event";
  const opened: string[] = [];
  for (const other of room.ids) {
    if (other === uid || !room.cont.has(other)) continue;
    const threadId = await openDmFromRoom(roomRef, uid, other, title);
    if (!room.threads.has(threadId)) opened.push(threadId);
  }
  if (opened.length > 0) {
    await roomRef.update({dm_thread_ids: FieldValue.arrayUnion(...opened)});
  }
  const mutual = room.ids.some((o) => o !== uid && room.cont.has(o));
  return {continued: true, mutual, threadIds: opened};
});
