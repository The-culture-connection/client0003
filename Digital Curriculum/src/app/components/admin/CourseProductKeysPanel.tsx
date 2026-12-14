import { useEffect, useState } from "react";
import { collection, onSnapshot, query, where, type Timestamp } from "firebase/firestore";
import { httpsCallable } from "firebase/functions";
import { Copy, KeyRound, Loader2 } from "lucide-react";
import { toast } from "sonner";
import { db, functions } from "../../lib/firebase";
import { Card } from "../ui/card";
import { Button } from "../ui/button";
import { Input } from "../ui/input";
import { Label } from "../ui/label";
import { Badge } from "../ui/badge";
import { Progress } from "../ui/progress";

/**
 * Course product keys — admin-issued codes that unlock every paid module of a
 * course. Contract: `functions/src/callables/courseProductKeys.ts` (header) and
 * the "Course product keys" block in firestore.rules. Staff read the keys and
 * their redemptions directly; every write goes through the callables.
 */

const KEYS = "course_product_keys";

interface ProductKeyRow {
  id: string;
  code?: string;
  course_id?: string;
  label?: string;
  seat_limit?: number;
  seats_used?: number;
  status?: "active" | "revoked";
  created_at?: Timestamp | null;
}

interface RedemptionRow {
  id: string;
  name?: string;
  email?: string;
  redeemed_at?: Timestamp | null;
}

function errorMessage(e: unknown, fallback: string): string {
  return e instanceof Error && e.message ? e.message : fallback;
}

function formatDate(ts: Timestamp | null | undefined, withTime = false): string {
  if (!ts || typeof ts.toDate !== "function") return "—";
  const d = ts.toDate();
  return withTime ? d.toLocaleString() : d.toLocaleDateString();
}

async function copyText(text: string) {
  try {
    await navigator.clipboard.writeText(text);
    toast.success(`Copied ${text}`);
  } catch {
    toast.error("Couldn't copy — select the code and copy it manually.");
  }
}

function RedemptionsList({ code }: { code: string }) {
  const [rows, setRows] = useState<RedemptionRow[] | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    return onSnapshot(
      collection(db, KEYS, code, "redemptions"),
      (snap) => {
        const list = snap.docs.map((d) => ({ id: d.id, ...(d.data() as Omit<RedemptionRow, "id">) }));
        list.sort((a, b) => (b.redeemed_at?.toMillis?.() ?? 0) - (a.redeemed_at?.toMillis?.() ?? 0));
        setRows(list);
        setError(null);
      },
      (e) => setError(errorMessage(e, "Couldn't load redemptions."))
    );
  }, [code]);

  if (error) return <p className="text-sm text-destructive">{error}</p>;
  if (!rows) {
    return (
      <p className="text-sm text-muted-foreground flex items-center gap-2">
        <Loader2 className="w-4 h-4 animate-spin" /> Loading redemptions…
      </p>
    );
  }
  if (rows.length === 0) return <p className="text-sm text-muted-foreground">No one has redeemed this key yet.</p>;
  return (
    <div className="space-y-1">
      {rows.map((r) => (
        <div key={r.id} className="flex flex-wrap items-center justify-between gap-2 p-2 bg-muted/50 rounded text-sm">
          <div className="min-w-0">
            <p className="font-medium text-foreground truncate">{r.name || "Unnamed user"}</p>
            <p className="text-xs text-muted-foreground truncate">{r.email || r.id}</p>
          </div>
          <span className="text-xs text-muted-foreground">{formatDate(r.redeemed_at, true)}</span>
        </div>
      ))}
    </div>
  );
}

function ProductKeyItem({ row }: { row: ProductKeyRow }) {
  const code = row.code || row.id;
  const used = Number(row.seats_used ?? 0);
  const limit = Number(row.seat_limit ?? 0);
  const revoked = row.status === "revoked";
  const full = !revoked && limit > 0 && used >= limit;
  const [seatDraft, setSeatDraft] = useState(String(limit || ""));
  const [busy, setBusy] = useState<"seats" | "status" | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [showRedemptions, setShowRedemptions] = useState(false);

  // Keep the draft in step with live changes when it isn't being edited.
  useEffect(() => {
    setSeatDraft(String(limit || ""));
  }, [limit]);

  const update = async (
    kind: "seats" | "status",
    payload: { seatLimit?: number; status?: "active" | "revoked" },
    successMsg: string
  ) => {
    setBusy(kind);
    setError(null);
    try {
      const fn = httpsCallable<Record<string, unknown>, { ok: boolean }>(functions, "adminUpdateCourseProductKey");
      await fn({ code, ...payload });
      toast.success(successMsg);
    } catch (e) {
      const msg = errorMessage(e, "Update failed.");
      setError(msg);
      toast.error(msg);
    } finally {
      setBusy(null);
    }
  };

  const seatValue = Number(seatDraft);
  const seatDraftValid = Number.isInteger(seatValue) && seatValue >= 1;
  const seatChanged = seatDraftValid && seatValue !== limit;

  return (
    <div className="p-4 border border-border rounded-lg space-y-3">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0 space-y-1">
          <div className="flex items-center gap-2">
            <span className="font-mono text-base font-semibold tracking-wider text-foreground">{code}</span>
            <Button type="button" variant="ghost" size="sm" onClick={() => copyText(code)} aria-label={`Copy ${code}`}>
              <Copy className="w-4 h-4" />
            </Button>
            {revoked ? (
              <Badge variant="destructive">Revoked</Badge>
            ) : full ? (
              <Badge variant="secondary">Full</Badge>
            ) : (
              <Badge className="bg-green-500/10 text-green-600 border-green-500/20">Active</Badge>
            )}
          </div>
          {row.label && <p className="text-sm text-foreground">{row.label}</p>}
          <p className="text-xs text-muted-foreground">Created {formatDate(row.created_at)}</p>
        </div>
        <div className="w-48 space-y-1">
          <p className="text-sm text-foreground">
            {used} / {limit} used
          </p>
          <Progress value={limit > 0 ? Math.min(100, (used / limit) * 100) : 0} className="h-2" />
        </div>
      </div>

      <div className="flex flex-wrap items-end gap-2">
        <div className="space-y-1">
          <Label htmlFor={`seats-${code}`} className="text-xs">
            Seat limit
          </Label>
          <Input
            id={`seats-${code}`}
            type="number"
            min={Math.max(1, used)}
            step={1}
            value={seatDraft}
            onChange={(e) => setSeatDraft(e.target.value)}
            className="w-28"
          />
        </div>
        <Button
          type="button"
          size="sm"
          variant="outline"
          disabled={!seatChanged || busy !== null}
          onClick={() => update("seats", { seatLimit: seatValue }, `Seat limit for ${code} is now ${seatValue}.`)}
        >
          {busy === "seats" ? <Loader2 className="w-4 h-4 animate-spin" /> : "Save"}
        </Button>
        <Button
          type="button"
          size="sm"
          variant="outline"
          className={revoked ? "" : "text-destructive border-destructive hover:bg-destructive/10"}
          disabled={busy !== null}
          onClick={() => {
            const msg = revoked
              ? `Reactivate ${code}? People will be able to redeem it again while seats remain.`
              : `Revoke ${code}? No one new will be able to redeem it. People who already redeemed it keep their access.`;
            if (!confirm(msg)) return;
            void update(
              "status",
              { status: revoked ? "active" : "revoked" },
              revoked ? `${code} reactivated.` : `${code} revoked.`
            );
          }}
        >
          {busy === "status" ? <Loader2 className="w-4 h-4 animate-spin" /> : revoked ? "Reactivate" : "Revoke"}
        </Button>
        <Button type="button" size="sm" variant="ghost" onClick={() => setShowRedemptions((v) => !v)}>
          {showRedemptions ? "Hide redemptions" : `View redemptions (${used})`}
        </Button>
      </div>
      {error && <p className="text-sm text-destructive">{error}</p>}
      {showRedemptions && <RedemptionsList code={code} />}
    </div>
  );
}

export function CourseProductKeysPanel({ courseId }: { courseId: string | null | undefined }) {
  const [label, setLabel] = useState("");
  const [seatLimit, setSeatLimit] = useState("1");
  const [creating, setCreating] = useState(false);
  const [createError, setCreateError] = useState<string | null>(null);
  const [newCode, setNewCode] = useState<string | null>(null);
  const [keys, setKeys] = useState<ProductKeyRow[] | null>(null);
  const [listError, setListError] = useState<string | null>(null);

  useEffect(() => {
    if (!courseId) return;
    setKeys(null);
    // Single-field filter only; sorted client-side to avoid a composite index.
    return onSnapshot(
      query(collection(db, KEYS), where("course_id", "==", courseId)),
      (snap) => {
        const list = snap.docs.map((d) => ({ id: d.id, ...(d.data() as Omit<ProductKeyRow, "id">) }));
        list.sort((a, b) => (b.created_at?.toMillis?.() ?? Number.MAX_SAFE_INTEGER) - (a.created_at?.toMillis?.() ?? Number.MAX_SAFE_INTEGER));
        setKeys(list);
        setListError(null);
      },
      (e) => setListError(errorMessage(e, "Couldn't load product keys."))
    );
  }, [courseId]);

  if (!courseId) {
    return (
      <Card className="p-6">
        <h3 className="text-lg font-semibold mb-1">Product Keys</h3>
        <p className="text-sm text-muted-foreground">Save the course first to create product keys.</p>
      </Card>
    );
  }

  const seatValue = Number(seatLimit);
  const seatValid = Number.isInteger(seatValue) && seatValue >= 1;

  const createKey = async () => {
    if (!seatValid) {
      setCreateError("Enter a seat limit of at least 1.");
      return;
    }
    setCreating(true);
    setCreateError(null);
    try {
      const fn = httpsCallable<{ courseId: string; seatLimit: number; label?: string }, { code: string }>(
        functions,
        "adminCreateCourseProductKey"
      );
      const trimmed = label.trim();
      const { data } = await fn({ courseId, seatLimit: seatValue, ...(trimmed ? { label: trimmed } : {}) });
      setNewCode(data.code);
      setLabel("");
      setSeatLimit("1");
      toast.success(`Created product key ${data.code}.`);
    } catch (e) {
      const msg = errorMessage(e, "Couldn't create the key.");
      setCreateError(msg);
      toast.error(msg);
    } finally {
      setCreating(false);
    }
  };

  return (
    <div className="space-y-6">
      <Card className="p-6">
        <h3 className="text-lg font-semibold mb-1">Create a product key</h3>
        <p className="text-sm text-muted-foreground mb-4">
          A product key unlocks every paid module of this course — the same as buying the bundle. Each person who
          redeems it uses one seat.
        </p>
        <form
          className="flex flex-wrap items-end gap-3"
          onSubmit={(e) => {
            e.preventDefault();
            void createKey();
          }}
        >
          <div className="space-y-1 flex-1 min-w-[220px]">
            <Label htmlFor="pk-label">Label (optional)</Label>
            <Input
              id="pk-label"
              value={label}
              maxLength={120}
              placeholder="Spring cohort — Acme Corp"
              onChange={(e) => setLabel(e.target.value)}
            />
          </div>
          <div className="space-y-1">
            <Label htmlFor="pk-seats">Seat limit</Label>
            <Input
              id="pk-seats"
              type="number"
              min={1}
              step={1}
              required
              value={seatLimit}
              onChange={(e) => setSeatLimit(e.target.value)}
              className="w-28"
            />
          </div>
          <Button
            type="submit"
            className="bg-accent hover:bg-accent/90 text-accent-foreground"
            disabled={creating || !seatValid}
          >
            {creating ? <Loader2 className="w-4 h-4 mr-2 animate-spin" /> : <KeyRound className="w-4 h-4 mr-2" />}
            Create key
          </Button>
        </form>
        {createError && <p className="text-sm text-destructive mt-2">{createError}</p>}
        {newCode && (
          <div className="mt-4 p-4 border-2 border-accent rounded-lg">
            <p className="text-xs font-semibold uppercase tracking-wider text-accent">New product key</p>
            <div className="flex flex-wrap items-center gap-3 mt-1">
              <span className="font-mono text-2xl font-bold tracking-widest text-foreground select-all">{newCode}</span>
              <Button type="button" variant="outline" size="sm" onClick={() => copyText(newCode)}>
                <Copy className="w-4 h-4 mr-2" />
                Copy
              </Button>
            </div>
            <p className="text-sm text-muted-foreground mt-2">
              Send this code to the student(s); each person who enters it uses one seat.
            </p>
          </div>
        )}
      </Card>

      <Card className="p-6">
        <h3 className="text-lg font-semibold mb-4">Keys for this course</h3>
        {listError ? (
          <p className="text-sm text-destructive">{listError}</p>
        ) : keys === null ? (
          <p className="text-sm text-muted-foreground flex items-center gap-2">
            <Loader2 className="w-4 h-4 animate-spin" /> Loading keys…
          </p>
        ) : keys.length === 0 ? (
          <p className="text-sm text-muted-foreground">No product keys yet.</p>
        ) : (
          <div className="space-y-3">
            {keys.map((k) => (
              <ProductKeyItem key={k.id} row={k} />
            ))}
          </div>
        )}
      </Card>
    </div>
  );
}
