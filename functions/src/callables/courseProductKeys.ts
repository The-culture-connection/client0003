/**
 * Course product keys — admin-issued codes that unlock a course without paying.
 *
 * `course_product_keys/{CODE}` (doc id is the normalized code, e.g. "K7QM-2XPA-9HTD"):
 *   code, course_id, course_title, label, seat_limit, seats_used,
 *   status 'active' | 'revoked', created_at, created_by, updated_at
 * `course_product_keys/{CODE}/redemptions/{uid}`:
 *   uid, email, name, redeemed_at, module_ids
 *
 * Staff read these directly (rules); every write goes through the callables
 * below. Redeeming grants exactly what buying the course bundle grants: every
 * paid module's curriculum module id, appended to
 * `users/{uid}.membership.paid_modules` (same id rule as Stripe fulfillment).
 * One seat per person — redeeming the same key again is free and idempotent.
 */

import {randomInt} from "node:crypto";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {initializeApp, getApps} from "firebase-admin/app";
import {FieldValue, getFirestore, type DocumentData} from "firebase-admin/firestore";
import * as logger from "firebase-functions/logger";
import {z} from "zod";
import {assertCallerIsNetworkAdmin} from "../helpers/assertNetworkAdmin";
import {callableCorsAllowlist} from "../callableCorsAllowlist";

if (getApps().length === 0) {
  initializeApp();
}

const db = getFirestore();
const KEYS = "course_product_keys";
const options = {invoker: "public" as const, cors: callableCorsAllowlist};

/** No 0/O, 1/I — keys are read aloud and typed by hand. */
const ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const GROUPS = 3;
const GROUP_LEN = 4;

function generateCode(): string {
  const groups: string[] = [];
  for (let g = 0; g < GROUPS; g++) {
    let s = "";
    for (let i = 0; i < GROUP_LEN; i++) s += ALPHABET[randomInt(ALPHABET.length)];
    groups.push(s);
  }
  return groups.join("-");
}

/** "k7qm 2xpa-9htd" → "K7QM-2XPA-9HTD"; null if it can't be a key. */
export function normalizeCode(raw: string): string | null {
  const flat = raw.toUpperCase().replace(/[^A-Z0-9]/g, "");
  if (flat.length !== GROUPS * GROUP_LEN) return null;
  const parts: string[] = [];
  for (let g = 0; g < GROUPS; g++) parts.push(flat.slice(g * GROUP_LEN, (g + 1) * GROUP_LEN));
  return parts.join("-");
}

/** Curriculum module ids for every paid module of a course (bundle grant rule). */
export function paidModuleGrantIds(course: DocumentData): string[] {
  const modules = (course.modules as Array<Record<string, unknown>>) ?? [];
  const mapping =
    (course.curriculumMapping as {modules?: Array<{moduleId?: string}>} | undefined)?.modules ?? [];
  const sorted = modules
    .map((m, i) => ({m, i}))
    .sort((a, b) => Number(a.m.order ?? 0) - Number(b.m.order ?? 0));
  const ids: string[] = [];
  sorted.forEach(({m}, sortedIndex) => {
    if (!(Number(m.price ?? 0) > 0)) return;
    const grantId = mapping[sortedIndex]?.moduleId ?? String(m.id ?? "");
    if (grantId) ids.push(grantId);
  });
  return [...new Set(ids)];
}

async function requireAdmin(request: {auth?: {uid: string; token: unknown}}): Promise<string> {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in required.");
  await assertCallerIsNetworkAdmin(request.auth.uid, {authToken: request.auth.token as Record<string, unknown>});
  return request.auth.uid;
}

const createSchema = z.object({
  courseId: z.string().trim().min(1),
  seatLimit: z.number().int().min(1).max(100000),
  label: z.string().trim().max(120).optional(),
});

export const adminCreateCourseProductKey = onCall(options, async (request) => {
  const uid = await requireAdmin(request);
  const parsed = createSchema.safeParse(request.data);
  if (!parsed.success) throw new HttpsError("invalid-argument", "courseId and a seat limit of at least 1 are required.");
  const {courseId, seatLimit, label} = parsed.data;

  const course = await db.collection("courses").doc(courseId).get();
  if (!course.exists) throw new HttpsError("not-found", "Course not found.");
  if (paidModuleGrantIds(course.data()!).length === 0) {
    throw new HttpsError("failed-precondition", "This course has no paid modules, so a key would unlock nothing.");
  }

  // A collision is astronomically unlikely; create() fails rather than overwrite.
  for (let attempt = 0; attempt < 5; attempt++) {
    const code = generateCode();
    try {
      await db.collection(KEYS).doc(code).create({
        code,
        course_id: courseId,
        course_title: typeof course.data()?.title === "string" ? course.data()!.title : "",
        label: label ?? "",
        seat_limit: seatLimit,
        seats_used: 0,
        status: "active",
        created_by: uid,
        created_at: FieldValue.serverTimestamp(),
        updated_at: FieldValue.serverTimestamp(),
      });
      logger.info("adminCreateCourseProductKey", {courseId, seatLimit});
      return {code};
    } catch (e) {
      if ((e as {code?: number}).code === 6) continue; // ALREADY_EXISTS
      throw e;
    }
  }
  throw new HttpsError("internal", "Could not generate a unique key. Try again.");
});

const updateSchema = z.object({
  code: z.string().trim().min(1),
  seatLimit: z.number().int().min(1).max(100000).optional(),
  label: z.string().trim().max(120).optional(),
  status: z.enum(["active", "revoked"]).optional(),
});

export const adminUpdateCourseProductKey = onCall(options, async (request) => {
  await requireAdmin(request);
  const parsed = updateSchema.safeParse(request.data);
  if (!parsed.success) throw new HttpsError("invalid-argument", "Invalid update.");
  const code = normalizeCode(parsed.data.code);
  if (!code) throw new HttpsError("invalid-argument", "Invalid key.");
  const ref = db.collection(KEYS).doc(code);

  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) throw new HttpsError("not-found", "Key not found.");
    const used = Number(snap.data()?.seats_used ?? 0);
    const patch: Record<string, unknown> = {updated_at: FieldValue.serverTimestamp()};
    if (parsed.data.seatLimit !== undefined) {
      if (parsed.data.seatLimit < used) {
        throw new HttpsError("failed-precondition", `${used} seat(s) are already used — the limit can't go below that.`);
      }
      patch.seat_limit = parsed.data.seatLimit;
    }
    if (parsed.data.label !== undefined) patch.label = parsed.data.label;
    if (parsed.data.status !== undefined) patch.status = parsed.data.status;
    tx.update(ref, patch);
  });
  return {ok: true};
});

const redeemSchema = z.object({
  courseId: z.string().trim().min(1),
  code: z.string().trim().min(1).max(64),
});

export const redeemCourseProductKey = onCall(options, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in to redeem a product key.");
  const uid = request.auth.uid;
  const parsed = redeemSchema.safeParse(request.data);
  if (!parsed.success) throw new HttpsError("invalid-argument", "Enter a product key.");
  const code = normalizeCode(parsed.data.code);
  if (!code) throw new HttpsError("not-found", "That product key isn’t valid. Check it and try again.");
  const {courseId} = parsed.data;

  const keyRef = db.collection(KEYS).doc(code);
  const redemptionRef = keyRef.collection("redemptions").doc(uid);
  const userRef = db.collection("users").doc(uid);
  const courseRef = db.collection("courses").doc(courseId);

  const result = await db.runTransaction(async (tx) => {
    const [key, redemption, course, user] = await Promise.all([
      tx.get(keyRef), tx.get(redemptionRef), tx.get(courseRef), tx.get(userRef),
    ]);
    if (!key.exists) throw new HttpsError("not-found", "That product key isn’t valid. Check it and try again.");
    const k = key.data()!;
    if (k.course_id !== courseId) {
      throw new HttpsError("failed-precondition",
        `This product key is for ${k.course_title ? `“${k.course_title}”` : "a different course"}.`);
    }
    if (!course.exists) throw new HttpsError("not-found", "Course not found.");
    const moduleIds = paidModuleGrantIds(course.data()!);

    const grant = () => tx.set(userRef, {
      membership: {paid_modules: FieldValue.arrayUnion(...moduleIds)},
      updated_at: FieldValue.serverTimestamp(),
    }, {merge: true});

    // Same person again: no new seat; re-grant in case the course gained modules.
    if (redemption.exists) {
      if (moduleIds.length > 0) grant();
      return {alreadyRedeemed: true, modules: moduleIds.length};
    }
    if (k.status !== "active") throw new HttpsError("failed-precondition", "This product key is no longer active.");
    const used = Number(k.seats_used ?? 0);
    const limit = Number(k.seat_limit ?? 0);
    if (used >= limit) throw new HttpsError("resource-exhausted", "This product key has no seats left.");

    const u = user.data() ?? {};
    const name = [u.first_name, u.last_name].filter((s) => typeof s === "string" && s.trim()).join(" ") ||
      (typeof u.display_name === "string" ? u.display_name : "");
    tx.update(keyRef, {seats_used: FieldValue.increment(1), updated_at: FieldValue.serverTimestamp()});
    tx.set(redemptionRef, {
      uid,
      email: (request.auth?.token.email as string | undefined) ?? (typeof u.email === "string" ? u.email : ""),
      name,
      redeemed_at: FieldValue.serverTimestamp(),
      module_ids: moduleIds,
    });
    if (moduleIds.length > 0) grant();
    return {alreadyRedeemed: false, modules: moduleIds.length};
  });

  logger.info("redeemCourseProductKey", {courseId, alreadyRedeemed: result.alreadyRedeemed});
  return result;
});
