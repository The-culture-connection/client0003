import { useEffect, useMemo, useState } from "react";
import {
  addDoc,
  collection,
  deleteDoc,
  doc,
  limit,
  onSnapshot,
  orderBy,
  query,
  serverTimestamp,
  Timestamp,
  updateDoc,
  where,
} from "firebase/firestore";
import { httpsCallable } from "firebase/functions";
import { Loader2, Trash2, Radio, Users, Timer, MessageSquare } from "lucide-react";
import { toast } from "sonner";
import { auth, db, functions } from "../../lib/firebase";
import { Card } from "../ui/card";
import { Button } from "../ui/button";
import { Input } from "../ui/input";
import { Textarea } from "../ui/textarea";
import { Label } from "../ui/label";
import { Badge } from "../ui/badge";

/**
 * In-app events — livestream + speed-networking breakouts in the Expansion app.
 *
 * Contract: `functions/src/callables/appEvents.ts` (header) and the "In-app
 * events" block in firestore.rules. The event doc is edited directly here; the
 * breakout lifecycle goes through `startAppEventBreakouts` /
 * `endAppEventBreakouts`. Rooms are written only by those functions.
 */

const APP_EVENTS = "app_events";
/** Same window as `PRESENCE_WINDOW_MS` in appEvents.ts. */
const PRESENCE_WINDOW_MS = 2 * 60 * 1000;
const DEFAULT_OPENS_AT = "2027-02-18T18:00";

type EventStatus = "draft" | "published";
type EventPhase = "waiting" | "live" | "breakouts" | "ended";

interface AppEventRow {
  id: string;
  title?: string;
  description?: string;
  opens_at?: Timestamp | null;
  status?: EventStatus;
  phase?: EventPhase;
  youtube_url?: string | null;
  youtube_video_id?: string | null;
  breakout_round?: number;
  breakout_minutes?: number;
  breakout_ends_at?: Timestamp | null;
}

interface PresenceRow {
  id: string;
  name?: string;
  last_seen?: Timestamp | null;
}

interface RoomRow {
  id: string;
  round?: number;
  participant_ids?: string[];
  participants?: Record<string, { name?: string; photo_url?: string | null }>;
  score?: number;
  status?: "open" | "closed";
  continue_uids?: string[];
  dm_thread_ids?: string[];
}

interface ChatMessageRow {
  id: string;
  sender_id?: string;
  author_name?: string;
  text?: string;
  created_at?: Timestamp | null;
}

/** `<input type="datetime-local">` value ↔ Firestore Timestamp (browser local time). */
function tsToLocalInput(ts?: Timestamp | null): string {
  if (!ts) return "";
  const d = ts.toDate();
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}
function localInputToTs(v: string): Timestamp | null {
  if (!v) return null;
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? null : Timestamp.fromDate(d);
}

function fmtTs(ts?: Timestamp | null): string {
  return ts ? ts.toDate().toLocaleString() : "—";
}

/**
 * Video id from a YouTube link: youtube.com/watch?v=, youtu.be/, youtube.com/live/
 * and youtube.com/embed/. Returns null when the link is not one of those.
 */
export function parseYouTubeVideoId(raw: string): string | null {
  const s = raw.trim();
  if (!s) return null;
  let url: URL;
  try {
    url = new URL(/^https?:\/\//i.test(s) ? s : `https://${s}`);
  } catch {
    return null;
  }
  const host = url.hostname.toLowerCase().replace(/^(www|m)\./, "");
  let id: string | null = null;
  if (host === "youtu.be") {
    id = url.pathname.split("/")[1] ?? null;
  } else if (host === "youtube.com" || host === "youtube-nocookie.com") {
    if (url.pathname === "/watch") {
      id = url.searchParams.get("v");
    } else {
      const m = url.pathname.match(/^\/(?:live|embed)\/([^/]+)/);
      if (m) id = m[1];
    }
  }
  return id && /^[A-Za-z0-9_-]{11}$/.test(id) ? id : null;
}

function callableMessage(e: unknown): string {
  return (e as { message?: string })?.message ?? String(e);
}

function phaseBadgeClass(phase: EventPhase | undefined): string {
  switch (phase) {
    case "live":
      return "bg-red-500/15 text-red-700 dark:text-red-300 border-red-500/30";
    case "breakouts":
      return "bg-amber-500/15 text-amber-800 dark:text-amber-200 border-amber-500/30";
    case "ended":
      return "bg-muted text-muted-foreground border-border";
    default:
      return "bg-sky-500/15 text-sky-800 dark:text-sky-200 border-sky-500/30";
  }
}

function PhaseBadge({ phase }: { phase?: EventPhase }) {
  return (
    <Badge variant="outline" className={phaseBadgeClass(phase)}>
      {phase ?? "waiting"}
    </Badge>
  );
}

function StatusBadge({ status }: { status?: EventStatus }) {
  return status === "published" ? (
    <Badge variant="outline" className="bg-emerald-500/15 text-emerald-800 dark:text-emerald-200 border-emerald-500/30">
      published
    </Badge>
  ) : (
    <Badge variant="secondary">draft</Badge>
  );
}

function fmtCountdown(ms: number): string {
  const total = Math.max(0, Math.ceil(ms / 1000));
  const m = Math.floor(total / 60);
  const s = total % 60;
  return `${m}:${String(s).padStart(2, "0")}`;
}

export function InAppEventsPanel() {
  const [events, setEvents] = useState<AppEventRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [listError, setListError] = useState<string | null>(null);

  // Create / edit form
  const [editingId, setEditingId] = useState<string | null>(null);
  const [title, setTitle] = useState("");
  const [description, setDescription] = useState("");
  const [opensAt, setOpensAt] = useState(DEFAULT_OPENS_AT);
  const [status, setStatus] = useState<EventStatus>("draft");
  const [saving, setSaving] = useState(false);

  // Run of show
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [youtubeInput, setYoutubeInput] = useState("");
  const [breakoutMinutes, setBreakoutMinutes] = useState("5");
  const [busy, setBusy] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const [presence, setPresence] = useState<PresenceRow[]>([]);
  const [rooms, setRooms] = useState<RoomRow[]>([]);
  const [messages, setMessages] = useState<ChatMessageRow[]>([]);
  const [now, setNow] = useState(() => Date.now());

  useEffect(() => {
    const unsub = onSnapshot(
      collection(db, APP_EVENTS),
      (snap) => {
        const rows: AppEventRow[] = snap.docs.map((d) => ({ id: d.id, ...(d.data() as Omit<AppEventRow, "id">) }));
        rows.sort((a, b) => (b.opens_at?.toMillis() ?? 0) - (a.opens_at?.toMillis() ?? 0) || a.id.localeCompare(b.id));
        setEvents(rows);
        setLoading(false);
        setListError(null);
      },
      (e) => {
        setListError(e.message);
        setLoading(false);
      },
    );
    return () => unsub();
  }, []);

  const selected = useMemo(() => events.find((e) => e.id === selectedId) ?? null, [events, selectedId]);
  const phase: EventPhase = selected?.phase ?? "waiting";
  const round = selected?.breakout_round ?? 0;

  // Fill the YouTube field when another event is picked.
  useEffect(() => {
    setYoutubeInput(selected?.youtube_url ?? "");
    setActionError(null);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [selectedId]);

  // Presence (heartbeat docs) for the selected event.
  useEffect(() => {
    if (!selectedId) {
      setPresence([]);
      return;
    }
    const unsub = onSnapshot(
      collection(db, APP_EVENTS, selectedId, "presence"),
      (snap) => setPresence(snap.docs.map((d) => ({ id: d.id, ...(d.data() as Omit<PresenceRow, "id">) }))),
      (e) => setActionError(e.message),
    );
    return () => unsub();
  }, [selectedId]);

  // Breakout rooms of the current round.
  useEffect(() => {
    if (!selectedId || round <= 0) {
      setRooms([]);
      return;
    }
    const unsub = onSnapshot(
      query(collection(db, APP_EVENTS, selectedId, "rooms"), where("round", "==", round)),
      (snap) => {
        const rows: RoomRow[] = snap.docs.map((d) => ({ id: d.id, ...(d.data() as Omit<RoomRow, "id">) }));
        rows.sort((a, b) => (b.score ?? 0) - (a.score ?? 0) || a.id.localeCompare(b.id));
        setRooms(rows);
      },
      (e) => setActionError(e.message),
    );
    return () => unsub();
  }, [selectedId, round]);

  // Last 200 livestream chat messages, newest first.
  useEffect(() => {
    if (!selectedId) {
      setMessages([]);
      return;
    }
    const unsub = onSnapshot(
      query(collection(db, APP_EVENTS, selectedId, "messages"), orderBy("created_at", "desc"), limit(200)),
      (snap) => setMessages(snap.docs.map((d) => ({ id: d.id, ...(d.data() as Omit<ChatMessageRow, "id">) }))),
      (e) => setActionError(e.message),
    );
    return () => unsub();
  }, [selectedId]);

  // Clock: every second while a breakout countdown runs, otherwise every 15s
  // (enough to keep the "present" count honest).
  useEffect(() => {
    const ms = phase === "breakouts" && selected?.breakout_ends_at ? 1000 : 15000;
    const t = window.setInterval(() => setNow(Date.now()), ms);
    return () => window.clearInterval(t);
  }, [phase, selected?.breakout_ends_at]);

  const myUid = auth.currentUser?.uid ?? null;
  /** Fresh heartbeats, excluding you — the same pool startAppEventBreakouts pairs. */
  const presentNow = useMemo(
    () =>
      presence.filter(
        (p) => p.id !== myUid && p.last_seen != null && now - p.last_seen.toMillis() <= PRESENCE_WINDOW_MS,
      ),
    [presence, now, myUid],
  );

  const parsedVideoId = parseYouTubeVideoId(youtubeInput);
  const savedVideoId = selected?.youtube_video_id ?? null;
  const previewId = parsedVideoId ?? savedVideoId;
  const youtubeDirty = youtubeInput.trim() !== (selected?.youtube_url ?? "");

  const resetForm = () => {
    setEditingId(null);
    setTitle("");
    setDescription("");
    setOpensAt(DEFAULT_OPENS_AT);
    setStatus("draft");
  };

  const loadIntoForm = (ev: AppEventRow) => {
    setEditingId(ev.id);
    setTitle(ev.title ?? "");
    setDescription(ev.description ?? "");
    setOpensAt(tsToLocalInput(ev.opens_at) || DEFAULT_OPENS_AT);
    setStatus(ev.status === "published" ? "published" : "draft");
  };

  const saveEvent = async () => {
    const opens = localInputToTs(opensAt);
    if (!title.trim()) {
      toast.error("Title is required.");
      return;
    }
    if (!opens) {
      toast.error("Pick when the event opens.");
      return;
    }
    setSaving(true);
    try {
      const fields = {
        title: title.trim(),
        description: description.trim(),
        opens_at: opens,
        status,
        updated_at: serverTimestamp(),
      };
      if (editingId) {
        await updateDoc(doc(db, APP_EVENTS, editingId), fields);
        toast.success(`Saved “${title.trim()}”.`);
      } else {
        const ref = await addDoc(collection(db, APP_EVENTS), {
          ...fields,
          phase: "waiting",
          breakout_round: 0,
          breakout_ends_at: null,
          youtube_url: null,
          youtube_video_id: null,
          created_at: serverTimestamp(),
          created_by: auth.currentUser?.uid ?? null,
        });
        toast.success(`Created “${title.trim()}”.`);
        setSelectedId(ref.id);
      }
      resetForm();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Save failed");
    } finally {
      setSaving(false);
    }
  };

  /** Runs one run-of-show action, showing its error inline and as a toast. */
  const run = async (key: string, fn: () => Promise<void>) => {
    setBusy(key);
    setActionError(null);
    try {
      await fn();
    } catch (e) {
      const msg = callableMessage(e);
      setActionError(msg);
      toast.error(msg);
    } finally {
      setBusy(null);
    }
  };

  const setPhase = (next: EventPhase, extra: Record<string, unknown> = {}) =>
    updateDoc(doc(db, APP_EVENTS, selectedId!), { phase: next, ...extra, updated_at: serverTimestamp() });

  const saveYoutube = () =>
    run("youtube", async () => {
      if (!parsedVideoId) throw new Error("That is not a YouTube video or live link we can read.");
      await updateDoc(doc(db, APP_EVENTS, selectedId!), {
        youtube_url: youtubeInput.trim(),
        youtube_video_id: parsedVideoId,
        updated_at: serverTimestamp(),
      });
      toast.success("Livestream link saved.");
    });

  const goLive = () =>
    run("live", async () => {
      if (!savedVideoId) throw new Error("Save a YouTube link first.");
      const early = selected?.opens_at && selected.opens_at.toMillis() > Date.now();
      const statusNote = selected?.status !== "published" ? "\n\nThis event is still a DRAFT — members can't see it." : "";
      const earlyNote = early
        ? `\n\nIt opens ${fmtTs(selected!.opens_at)} — members can't enter before then.`
        : "";
      if (!confirm(`Go live with “${selected?.title ?? "this event"}”? Members in the event will see the stream.${earlyNote}${statusNote}`)) return;
      await setPhase("live");
      toast.success("You're live.");
    });

  const startBreakouts = () =>
    run("start", async () => {
      const minutes = Number(breakoutMinutes);
      if (!Number.isInteger(minutes) || minutes < 1 || minutes > 60) {
        throw new Error("Breakout length must be a whole number of minutes from 1 to 60.");
      }
      const res = await httpsCallable(functions, "startAppEventBreakouts")({ eventId: selectedId, minutes });
      const out = res.data as { round?: number; rooms?: number; members?: number };
      toast.success(`${out.rooms ?? 0} rooms for ${out.members ?? 0} members — round ${out.round ?? "?"}`);
    });

  const endBreakouts = () =>
    run("end-breakouts", async () => {
      const res = await httpsCallable(functions, "endAppEventBreakouts")({ eventId: selectedId });
      const out = res.data as { closed?: number };
      toast.success(`Breakouts ended — ${out.closed ?? 0} room(s) closed. Everyone is back on the stream.`);
    });

  const endEvent = () =>
    run("end-event", async () => {
      if (!confirm(`End “${selected?.title ?? "this event"}” for everyone? This cannot be undone from here.`)) return;
      if (phase === "breakouts") {
        await httpsCallable(functions, "endAppEventBreakouts")({ eventId: selectedId });
      }
      await setPhase("ended", { breakout_ends_at: null });
      toast.success("Event ended.");
    });

  const backToWaiting = () =>
    run("waiting", async () => {
      if (!confirm("Take the stream down and put members back in the waiting room?")) return;
      await setPhase("waiting");
      toast.success("Back to waiting.");
    });

  const deleteMessage = async (m: ChatMessageRow) => {
    if (!selectedId) return;
    if (!confirm(`Delete this message from ${m.author_name || "a member"}?\n\n“${m.text ?? ""}”`)) return;
    try {
      await deleteDoc(doc(db, APP_EVENTS, selectedId, "messages", m.id));
      toast.success("Message deleted.");
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Delete failed");
    }
  };

  const countdownMs =
    phase === "breakouts" && selected?.breakout_ends_at ? selected.breakout_ends_at.toMillis() - now : null;

  return (
    <div className="space-y-8">
      {/* Events list */}
      <Card className="p-6 space-y-4">
        <div>
          <h2 className="text-xl font-semibold text-foreground">In-app events</h2>
          <p className="text-sm text-muted-foreground mt-1 max-w-4xl">
            A livestream with chat inside the Expansion app, plus speed-networking breakouts that pair everyone
            present. Members only see <strong>published</strong> events, and can't enter before the event's{" "}
            <strong>opens at</strong> time. Stored in <code className="text-xs bg-muted px-1 rounded">app_events</code>.
          </p>
        </div>
        {listError ? <p className="text-sm text-destructive">{listError}</p> : null}
        {loading ? (
          <p className="text-sm text-muted-foreground flex items-center gap-2">
            <Loader2 className="w-4 h-4 animate-spin" /> Loading…
          </p>
        ) : events.length === 0 ? (
          <p className="text-sm text-muted-foreground">No in-app events yet. Create one below.</p>
        ) : (
          <ul className="space-y-2">
            {events.map((ev) => (
              <li
                key={ev.id}
                className={`rounded-md border p-3 flex flex-wrap items-center gap-3 ${
                  ev.id === selectedId ? "border-primary bg-primary/5" : "border-border/80 bg-background/40"
                }`}
              >
                <div className="min-w-0 flex-1">
                  <p className="text-sm font-semibold text-foreground truncate">{ev.title || ev.id}</p>
                  <p className="text-xs text-muted-foreground">Opens {fmtTs(ev.opens_at)}</p>
                </div>
                <StatusBadge status={ev.status} />
                <PhaseBadge phase={ev.phase} />
                <Button type="button" variant="outline" size="sm" onClick={() => loadIntoForm(ev)}>
                  Edit
                </Button>
                <Button
                  type="button"
                  size="sm"
                  className="bg-accent hover:bg-accent/90 text-accent-foreground"
                  onClick={() => setSelectedId(ev.id === selectedId ? null : ev.id)}
                >
                  {ev.id === selectedId ? "Close run of show" : "Run of show"}
                </Button>
              </li>
            ))}
          </ul>
        )}
      </Card>

      {/* Create / edit */}
      <Card className="p-6 space-y-4">
        <h2 className="text-xl font-semibold text-foreground">{editingId ? "Edit event" : "New event"}</h2>
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          <div className="space-y-2">
            <Label className="text-foreground">Title *</Label>
            <Input value={title} onChange={(e) => setTitle(e.target.value)} className="bg-background" maxLength={120} />
          </div>
          <div className="space-y-2">
            <Label className="text-foreground">Status</Label>
            <select
              value={status}
              onChange={(e) => setStatus(e.target.value as EventStatus)}
              className="w-full px-3 py-2 rounded-md border border-border bg-background text-foreground"
            >
              <option value="draft">Draft (hidden from members)</option>
              <option value="published">Published</option>
            </select>
          </div>
        </div>
        <div className="space-y-2">
          <Label className="text-foreground">Description</Label>
          <Textarea value={description} onChange={(e) => setDescription(e.target.value)} rows={3} className="bg-background" />
        </div>
        <div className="space-y-2 max-w-sm">
          <Label className="text-foreground">Opens at *</Label>
          <Input type="datetime-local" value={opensAt} onChange={(e) => setOpensAt(e.target.value)} className="bg-background" />
          <p className="text-xs text-muted-foreground">
            Your browser's local time ({Intl.DateTimeFormat().resolvedOptions().timeZone}). Members are blocked before this.
          </p>
        </div>
        <div className="flex gap-2">
          <Button
            type="button"
            className="bg-accent hover:bg-accent/90 text-accent-foreground"
            disabled={saving || !title.trim()}
            onClick={() => void saveEvent()}
          >
            {saving ? <Loader2 className="w-4 h-4 mr-2 animate-spin" /> : null}
            {editingId ? "Save changes" : "Create event"}
          </Button>
          {editingId ? (
            <Button type="button" variant="outline" onClick={resetForm} disabled={saving}>
              Cancel
            </Button>
          ) : null}
        </div>
      </Card>

      {/* Run of show */}
      {selected ? (
        <Card className="p-6 space-y-6">
          <div className="flex flex-wrap items-center gap-3">
            <Radio className="w-5 h-5 text-red-500" />
            <h2 className="text-xl font-semibold text-foreground">Run of show — {selected.title || selected.id}</h2>
            <StatusBadge status={selected.status} />
            <PhaseBadge phase={selected.phase} />
          </div>

          <div className="rounded-md border border-border bg-muted/20 p-4 text-sm text-muted-foreground space-y-1">
            <p className="font-medium text-foreground">How to run it</p>
            <ol className="list-decimal ml-5 space-y-1">
              <li>
                In YouTube Studio, create a live stream with visibility <strong>Unlisted</strong>,{" "}
                <strong>embedding allowed</strong>, and audience set to <strong>not made for kids</strong> (otherwise
                the in-app player and chat won't work).
              </li>
              <li>Paste its link below and save it.</li>
              <li>
                Press <strong>Go live</strong>. Members can't enter before {fmtTs(selected.opens_at)}, even once you're
                live.
              </li>
              <li>Start breakouts when you're ready; end them to bring everyone back to the stream. Repeat as needed.</li>
            </ol>
          </div>

          {actionError ? (
            <Card className="p-4 border-destructive/40 bg-destructive/10 text-destructive text-sm">{actionError}</Card>
          ) : null}

          {/* YouTube link */}
          <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
            <div className="space-y-2">
              <Label className="text-foreground">YouTube Live link</Label>
              <div className="flex gap-2">
                <Input
                  value={youtubeInput}
                  onChange={(e) => setYoutubeInput(e.target.value)}
                  className="bg-background"
                  placeholder="https://youtube.com/live/… or https://youtu.be/…"
                />
                <Button
                  type="button"
                  variant="outline"
                  disabled={busy !== null || !youtubeInput.trim() || !youtubeDirty}
                  onClick={() => void saveYoutube()}
                >
                  {busy === "youtube" ? <Loader2 className="w-4 h-4 animate-spin" /> : "Save link"}
                </Button>
              </div>
              {youtubeInput.trim() && !parsedVideoId ? (
                <p className="text-xs text-destructive">
                  Can't find a video id in that link. Use a youtube.com/watch?v=, youtu.be/, youtube.com/live/ or
                  youtube.com/embed/ link.
                </p>
              ) : (
                <p className="text-xs text-muted-foreground">
                  Saved video id: <code className="bg-muted px-1">{savedVideoId ?? "none"}</code>
                  {youtubeDirty && parsedVideoId ? " — unsaved change" : ""}
                </p>
              )}
            </div>
            <div>
              {previewId ? (
                <div className="aspect-video w-full max-w-md overflow-hidden rounded-md border border-border bg-black">
                  <iframe
                    key={previewId}
                    src={`https://www.youtube.com/embed/${previewId}`}
                    title="Livestream preview"
                    className="w-full h-full"
                    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture"
                    allowFullScreen
                  />
                </div>
              ) : (
                <p className="text-sm text-muted-foreground">Preview appears once a link is entered.</p>
              )}
            </div>
          </div>

          {/* Phase controls */}
          <div className="space-y-3">
            <p className="text-sm font-medium text-foreground">Controls</p>
            <div className="flex flex-wrap items-end gap-3">
              {phase === "waiting" ? (
                <Button
                  type="button"
                  className="bg-red-600 hover:bg-red-600/90 text-white"
                  disabled={busy !== null || !savedVideoId}
                  title={savedVideoId ? undefined : "Save a YouTube link first"}
                  onClick={() => void goLive()}
                >
                  {busy === "live" ? <Loader2 className="w-4 h-4 mr-2 animate-spin" /> : <Radio className="w-4 h-4 mr-2" />}
                  Go live
                </Button>
              ) : null}

              {phase === "live" ? (
                <>
                  <div className="space-y-1">
                    <Label className="text-xs text-muted-foreground">Breakout minutes (1–60)</Label>
                    <Input
                      type="number"
                      min={1}
                      max={60}
                      step={1}
                      value={breakoutMinutes}
                      onChange={(e) => setBreakoutMinutes(e.target.value)}
                      className="bg-background w-28"
                    />
                  </div>
                  <Button
                    type="button"
                    className="bg-accent hover:bg-accent/90 text-accent-foreground"
                    disabled={busy !== null}
                    onClick={() => void startBreakouts()}
                  >
                    {busy === "start" ? <Loader2 className="w-4 h-4 mr-2 animate-spin" /> : <Users className="w-4 h-4 mr-2" />}
                    Start breakouts
                  </Button>
                </>
              ) : null}

              {phase === "breakouts" ? (
                <Button
                  type="button"
                  className="bg-accent hover:bg-accent/90 text-accent-foreground"
                  disabled={busy !== null}
                  onClick={() => void endBreakouts()}
                >
                  {busy === "end-breakouts" ? <Loader2 className="w-4 h-4 mr-2 animate-spin" /> : null}
                  End breakouts
                </Button>
              ) : null}

              {phase === "live" ? (
                <Button type="button" variant="outline" disabled={busy !== null} onClick={() => void backToWaiting()}>
                  {busy === "waiting" ? <Loader2 className="w-4 h-4 mr-2 animate-spin" /> : null}
                  Back to waiting
                </Button>
              ) : null}

              {phase !== "ended" ? (
                <Button
                  type="button"
                  variant="outline"
                  className="border-destructive/50 text-destructive hover:bg-destructive/10"
                  disabled={busy !== null}
                  onClick={() => void endEvent()}
                >
                  {busy === "end-event" ? <Loader2 className="w-4 h-4 mr-2 animate-spin" /> : null}
                  End event
                </Button>
              ) : (
                <p className="text-sm text-muted-foreground">This event has ended.</p>
              )}
            </div>
          </div>

          {/* Live stats */}
          <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
            <div className="rounded-md border border-border p-4">
              <p className="text-xs text-muted-foreground flex items-center gap-1">
                <Users className="w-3.5 h-3.5" /> Present now
              </p>
              <p className="text-2xl font-semibold text-foreground">{presentNow.length}</p>
              <p className="text-[11px] text-muted-foreground">Heartbeat in the last 2 minutes, not counting you.</p>
            </div>
            <div className="rounded-md border border-border p-4">
              <p className="text-xs text-muted-foreground">Breakout round</p>
              <p className="text-2xl font-semibold text-foreground">{round}</p>
              <p className="text-[11px] text-muted-foreground">
                {selected.breakout_minutes ? `Last length: ${selected.breakout_minutes} min` : "No rounds yet"}
              </p>
            </div>
            <div className="rounded-md border border-border p-4">
              <p className="text-xs text-muted-foreground flex items-center gap-1">
                <Timer className="w-3.5 h-3.5" /> Breakout time left
              </p>
              <p className="text-2xl font-semibold text-foreground tabular-nums">
                {countdownMs == null ? "—" : fmtCountdown(countdownMs)}
              </p>
              <p className="text-[11px] text-muted-foreground">
                {countdownMs != null && countdownMs <= 0
                  ? "Time's up — rooms stay open until you press End breakouts."
                  : "Breakouts only end when you press End breakouts."}
              </p>
            </div>
          </div>
          {presentNow.length > 0 ? (
            <p className="text-xs text-muted-foreground">
              In the event: {presentNow.map((p) => p.name || "Member").join(", ")}
            </p>
          ) : null}

          {/* Rooms */}
          {round > 0 ? (
            <div className="space-y-2">
              <p className="text-sm font-medium text-foreground">
                Round {round} rooms ({rooms.length})
              </p>
              {rooms.length === 0 ? (
                <p className="text-sm text-muted-foreground">No rooms in this round.</p>
              ) : (
                <ul className="grid grid-cols-1 md:grid-cols-2 gap-2">
                  {rooms.map((r) => {
                    const ids = r.participant_ids ?? [];
                    const nameOf = (uid: string) => r.participants?.[uid]?.name || "Member";
                    const cont = r.continue_uids ?? [];
                    const dms = r.dm_thread_ids ?? [];
                    return (
                      <li key={r.id} className="rounded-md border border-border/80 bg-background/40 p-3 space-y-1">
                        <div className="flex flex-wrap items-center gap-2">
                          <span className="text-sm font-semibold text-foreground">{ids.map(nameOf).join(" · ")}</span>
                          <Badge variant={r.status === "open" ? "default" : "secondary"}>{r.status ?? "—"}</Badge>
                          <span className="text-xs text-muted-foreground">score {Math.round(r.score ?? 0)}</span>
                        </div>
                        <p className="text-xs text-muted-foreground">
                          Continue tapped: {cont.length > 0 ? cont.map(nameOf).join(", ") : "nobody yet"}
                        </p>
                        <p className="text-xs text-muted-foreground">
                          {dms.length > 0 ? `DM created (${dms.length})` : "No DM yet"}
                        </p>
                      </li>
                    );
                  })}
                </ul>
              )}
            </div>
          ) : null}

          {/* Chat moderation */}
          <div className="space-y-2">
            <p className="text-sm font-medium text-foreground flex items-center gap-2">
              <MessageSquare className="w-4 h-4" /> Livestream chat ({messages.length}
              {messages.length >= 200 ? ", latest 200" : ""})
            </p>
            {messages.length === 0 ? (
              <p className="text-sm text-muted-foreground">No chat messages yet.</p>
            ) : (
              <ul className="max-h-[28rem] overflow-y-auto divide-y divide-border rounded-md border border-border">
                {messages.map((m) => (
                  <li key={m.id} className="flex items-start gap-3 p-2">
                    <div className="min-w-0 flex-1">
                      <p className="text-xs text-muted-foreground">
                        <span className="font-semibold text-foreground">{m.author_name || "Member"}</span> ·{" "}
                        {m.created_at ? m.created_at.toDate().toLocaleTimeString() : "sending…"}
                      </p>
                      <p className="text-sm text-foreground whitespace-pre-wrap break-words">{m.text}</p>
                    </div>
                    <Button
                      type="button"
                      variant="ghost"
                      size="sm"
                      className="text-destructive hover:bg-destructive/10"
                      onClick={() => void deleteMessage(m)}
                      aria-label="Delete message"
                    >
                      <Trash2 className="w-4 h-4" />
                    </Button>
                  </li>
                ))}
              </ul>
            )}
          </div>
        </Card>
      ) : null}
    </div>
  );
}
