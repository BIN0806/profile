import { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { invoke } from "@tauri-apps/api/core";
import {
  AppWindow,
  BookOpen,
  ChevronRight,
  CircleHelp,
  Clock3,
  CodeXml,
  Database,
  File,
  Folder,
  Globe,
  History,
  Layers,
  LayoutGrid,
  Monitor,
  Pencil,
  Plus,
  RotateCcw,
  Settings2,
  ShieldCheck,
  Trash2,
  X,
} from "lucide-react";
import "./style.css";
import { ChromeLink, Live, parseGroup, ChatReference, Integrations, selectDesktop } from "./Live";
const mark = new URL("./mark.svg", import.meta.url).href;
const betaLabel = "Profile Beta 0.3";

const kinds = {
  app: ["Application", "App name or path", AppWindow],
  file: ["File", "File path", File],
  folder: ["Folder", "Folder path", Folder],
  url: ["Web page", "https://example.com", Globe],
  chrome: ["Chrome group", "Group name", Layers],
  codex: ["Codex chat", "codex://threads/…", CodeXml],
  note: ["Obsidian note", "Vault/Note.md or obsidian://open link", BookOpen],
  workspace: ["Obsidian workspace", "Vault/Workspace name", LayoutGrid],
} as const;
const positions = {
  auto: "Automatic",
  left: "Left half",
  right: "Right half",
  topLeft: "Upper left",
  bottomLeft: "Lower left",
  topRight: "Upper right",
  bottomRight: "Lower right",
  full: "Full area",
};
const policies = { ask: "Ask before moving", leave: "Keep in place", move: "Move verified match" };
const cases = {
  missing: "Windows are closed",
  matching: "Exact match and idle",
  different: "Different content",
  active: "Codex is busy",
  unknown: "Identity is unknown",
  failed: "A launch failed",
};
type Kind = keyof typeof kinds;
export type Item = {
  frames?: Record<string, number[]>;
  browser?: { urls: string[]; tracking: string; source?: string | null; empty?: boolean } | null;
  id: string;
  kind: Kind;
  label: string;
  target: string;
  reuse: keyof typeof policies;
  layout: keyof typeof positions;
};
type Setup = { id: string; name: string; desktop: boolean; days: number | null; items: Item[] };
type Session = { revision: number; time: number; source: string; items: Item[] };
export type Workspace = { setup: Setup; current: Session };
type Plan = { token: string; rows: { id: string; label: string; decision: string }[] };
type Mode = "latest" | "baseline" | "history" | "edit" | "session" | "settings" | "preview";
const sources: Record<string, string> = {
  setup: "Setup saved",
  session: "Session updated",
  restore: "History restored",
  reset: "Reset to saved setup",
};
const date = (time: number) =>
  new Date(time * 1000).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });
const entry = (kind: Kind = "app", label = "", layout: Item["layout"] = "auto", target = ""): Item => ({
  id: crypto.randomUUID(),
  kind,
  label,
  target,
  layout,
  reuse: "ask",
});
const blank = (sample: boolean): Setup => ({
  id: crypto.randomUUID(),
  name: sample ? "CS" : "",
  desktop: sample,
  days: 30,
  items: sample
    ? [
        entry("chrome", "Course tabs", "topLeft", "CS"),
        entry("codex", "Algorithms", "bottomLeft"),
        entry("note", "Class notes", "right"),
      ]
    : [entry()],
});
const options = (map: Record<string, string>) =>
  Object.entries(map).map(([v, n]) => (
    <option key={v} value={v}>
      {n}
    </option>
  ));
function Icon({ item }: { item: Item }) {
  const Glyph = kinds[item.kind][2];
  return (
    <span className={"glyph " + item.kind}>
      <Glyph size={19} />
    </span>
  );
}
function Tile({ position }: { position: string }) {
  return (
    <span aria-hidden className={"tile " + position}>
      <i />
    </span>
  );
}
function LayoutMap({ items }: { items: Item[] }) {
  const [choice, select] = useState("");
  const keys = Array.from(new Set(items.flatMap((i) => Object.keys(i.frames ?? {}))));
  const display = keys.includes(choice) ? choice : keys[0];
  const presets: Record<string, number[]> = {
    left: [0, 0, 0, 0.5, 1],
    right: [0, 0.5, 0, 0.5, 1],
    full: [0, 0, 0, 1, 1],
    topLeft: [0, 0, 0, 0.5, 0.5],
    topRight: [0, 0.5, 0, 0.5, 0.5],
    bottomLeft: [0, 0, 0.5, 0.5, 0.5],
    bottomRight: [0, 0.5, 0.5, 0.5, 0.5],
  };
  const frames = items.map((i) => i.frames?.[display] ?? presets[i.layout]);
  if (!frames.some(Boolean)) return null;
  return (
    <details className="layout">
      <summary>View window layout</summary>
      {keys.length > 1 && (
        <select
          aria-label="Display arrangement"
          value={display}
          onChange={(e) => select(e.target.value)}
        >
          {keys.map((k) => (
            <option key={k}>{k}</option>
          ))}
        </select>
      )}
      <div className="maps">
        {(display || "Primary display").split("|").map((screen, n) => (
          <div key={n}>
            <small>{screen}</small>
            <div className="screen">
              {frames.map(
                (f, k) =>
                  f &&
                  f[0] === n && (
                    <span
                      key={k}
                      title={items[k].label}
                      style={{
                        left: f[1] * 100 + "%",
                        top: f[2] * 100 + "%",
                        width: f[3] * 100 + "%",
                        height: f[4] * 100 + "%",
                      }}
                    >
                      {k + 1} · {items[k].label}
                    </span>
                  ),
              )}
            </div>
          </div>
        ))}
      </div>
      {items.map((i, n) => (
        <small key={i.id}>
          {n + 1} · {i.label} · {frames[n] ? "Display " + (frames[n][0] + 1) : "Automatic"}
        </small>
      ))}
    </details>
  );
}
function WindowList({ items }: { items: Item[] }) {
  return (
    <>
      <LayoutMap items={items} />
      <div className="panel rows">
        {items.map((i) => (
          <div className="row" key={i.id}>
            <Icon item={i} />
            <div className="detail">
              <b>{i.label}</b>
              <small title={i.target}>{i.target}</small>
              {i.browser && (
                <details>
                  <summary>
                    {i.browser.urls.length} tabs ·{" "}
                    {i.browser.source ? i.browser.tracking + " tracking" : "Saved URLs"}
                  </summary>
                  {i.browser.urls.map((url, n) => (
                    <small key={n} title={url}>
                      {url}
                    </small>
                  ))}
                </details>
              )}
              {i.kind === "codex" && <small>Native window · Verify chat ID on open</small>}
            </div>
            <span className="where">
              <Tile position={i.layout} />
              {Object.keys(i.frames ?? {}).length ? "Captured" : positions[i.layout]}
            </span>
          </div>
        ))}
      </div>
    </>
  );
}
function Settings({ draft, patch }: { draft: Setup; patch: (p: Partial<Setup>) => void }) {
  return (
    <div className="panel settings">
      <label>
        <Monitor size={20} />
        <span>
          <b>Open in a separate desktop</b>
          <small>Return to the same desktop on later launches.</small>
        </span>
        <input
          type="checkbox"
          checked={draft.desktop}
          onChange={(e) => patch({ desktop: e.target.checked })}
        />
      </label>
      <label>
        <History size={20} />
        <span>
          <b>Session history</b>
          <small>The latest session is always kept.</small>
        </span>
        <select
          aria-label="History period"
          value={draft.days ?? "all"}
          onChange={(e) => patch({ days: e.target.value === "all" ? null : Number(e.target.value) })}
        >
          {[7, 14, 30, 60, 90, 365].map((d) => (
            <option key={d} value={d}>
              {d} days
            </option>
          ))}
          <option value="all">Unlimited</option>
        </select>
      </label>
    </div>
  );
}
function App() {
  const [records, setRecords] = useState<Workspace[]>([]);
  const [ready, setReady] = useState(false);
  const [id, setId] = useState("");
  const [mode, setMode] = useState<Mode>("latest");
  const [draft, setDraft] = useState<Setup | null>(null);
  const [history, setHistory] = useState<Session[]>([]);
  const [picked, pick] = useState(0);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [confirm, setConfirm] = useState(false);
  const [scenario, setScenario] = useState("missing");
  const [plan, setPlan] = useState<Plan | null>(null);
  const previewQueue = useRef(Promise.resolve());
  const selected = records.find((x) => x.setup.id === id);
  const revision = history.find((x) => x.revision === picked);
  const editing = !!draft;
  const setProblem = (err: unknown) =>
    setError(
      typeof err === "string"
        ? err
        : err instanceof Error
          ? err.message
          : "Unable to save. Check the fields and try again.",
    );
  async function load(prefer?: string) {
    const result = await invoke<Workspace[]>("profiles");
    setRecords(result);
    setId(prefer || result[0]?.setup.id || "");
    setReady(true);
  }
  useEffect(() => {
    load().catch(setProblem);
  }, []);
  useEffect(() => {
    if (mode !== "preview") return;
    let closed = false,
      token = "";
    // Wait for the previous preview to be dismissed before requesting new decisions.
    previewQueue.current = previewQueue.current
      .then(async () => {
        if (closed) return;
        const p = await invoke<Plan>("preview", { id, scenario });
        token = p.token;
        if (!closed) setPlan(p);
      })
      .catch(setProblem);
    return () => {
      closed = true;
      previewQueue.current = previewQueue.current
        .then(async () => {
          if (token) await invoke("dismiss", { id, token });
        })
        .catch(setProblem);
    };
  }, [id, mode, scenario]);
  async function go(next: Mode, record = selected) {
    if (!record || busy) return;
    if (next === "preview" && mode === "preview") return;
    setConfirm(false);
    setError("");
    setDraft(null);
    setPlan(null);
    if (next === "history") {
      setBusy(true);
      try {
        const rows = await invoke<Session[]>("history", { id: record.setup.id });
        setHistory(rows);
        pick(rows[1]?.revision ?? rows[0]?.revision);
      } catch (e) {
        setProblem(e);
        return;
      } finally {
        setBusy(false);
      }
    }
    if (["edit", "settings", "session"].includes(next))
      setDraft({
        ...record.setup,
        items: next === "session" ? record.current.items : record.setup.items,
      });
    setMode(next);
    setId(record.setup.id);
  }
  function create(sample = false) {
    setDraft(blank(sample));
    setMode("edit");
    setError("");
    setConfirm(false);
  }
  function patch(p: Partial<Setup>) {
    if (draft) setDraft({ ...draft, ...p });
  }
  function update(item: Item, p: Partial<Item>) {
    if (draft) patch({ items: draft.items.map((i) => (i.id === item.id ? { ...i, ...p } : i)) });
  }
  async function save(edit: object) {
    const key = draft?.id ?? id;
    setBusy(true);
    setError("");
    try {
      await invoke("update", {
        id: key,
        expected: records.find((r) => r.setup.id === key)?.current.revision ?? 0,
        edit,
      });
      await load(key);
      setMode("latest");
      setDraft(null);
      setConfirm(false);
    } catch (e) {
      setProblem(e);
    } finally {
      setBusy(false);
    }
  }
  const session = mode === "session",
    settings = mode === "settings";
  const isNew = draft && !records.some((r) => r.setup.id === draft.id);
  const heading = settings
    ? "Profile settings"
    : session
      ? "Update session"
      : isNew
        ? "New profile"
        : "Edit saved setup";
  return (
    <div className="shell">
      <aside>
        <div className="brand">
          <img src={mark} alt="" width={33} />
          Profile
        </div>
        <button className="new" disabled={editing || busy || !ready} onClick={() => create()}>
          <Plus size={17} />
          New profile
        </button>
        <div className="cap">
          Profiles <span>{records.length}</span>
        </div>
        <label className="import">
          Import profile
          <input
            hidden
            type="file"
            accept=".json"
            disabled={editing || busy}
            onChange={async (e) => {
              const f = e.target.files?.[0];
              e.target.value = "";
              if (!f) return;
              try {
                if (f.size > 5000000) throw Error("Profile file too large.");
                const incoming = await invoke<Setup>("read_setup", { raw: await f.text() });
                setDraft(incoming);
                setMode("edit");
                setError("");
              } catch (e) {
                setProblem(e);
              }
            }}
          />
        </label>
        <nav>
          {records.map(({ setup: p }, i) => (
            <button
              key={p.id}
              disabled={editing || busy}
              className={id === p.id ? "chosen" : ""}
              onClick={() => go("latest", records[i])}
            >
              <span className="avatar">{p.name.slice(0, 2).toUpperCase()}</span>
              <span>{p.name}</span>
            </button>
          ))}
        </nav>
        <Integrations onError={setProblem} />
        <footer>
          <Database size={16} />
          <div>
            Stored locally<small>{betaLabel}</small>
          </div>
        </footer>
      </aside>
      <main>
        <header>
          <span>Profiles</span>
          <ChevronRight size={15} />
          <b>{editing ? heading : (selected?.setup.name ?? "Overview")}</b>
        </header>
        {error && (
          <div className="error" role="alert">
            {error}{" "}
            <button
              onClick={() => {
                setError("");
                void load(id).catch(setProblem);
              }}
            >
              Refresh
            </button>
          </div>
        )}
        {!ready && !error && <p>Opening local profiles…</p>}
        {draft ? (
          <form
            onSubmit={(e) => {
              e.preventDefault();
              void save(
                session ? { action: "session", items: draft.items } : { action: "save", setup: draft },
              );
            }}
          >
            <div className="line">
              <h1>{heading}</h1>
              <button
                type="button"
                aria-label="Cancel editing"
                disabled={busy}
                onClick={() => {
                  setDraft(null);
                  setMode("latest");
                  setError("");
                }}
              >
                <X size={17} />
              </button>
            </div>
            {session && <p>Changes affect the latest session only. Your saved setup stays intact.</p>}
            {!session && !settings && (
              <label className="field">
                Profile name
                <input
                  required
                  autoFocus
                  maxLength={80}
                  placeholder="e.g. CS"
                  value={draft.name}
                  onChange={(e) => patch({ name: e.target.value })}
                />
              </label>
            )}
            {!session && <Settings draft={draft} patch={patch} />}
            {!settings && (
              <>
                <div className="line section">
                  <h2>Windows</h2>
                  <small>One entry per window</small>
                </div>
                {draft.items.map((i, n) => (
                  <fieldset key={i.id} className="panel item">
                    <div className="line">
                      <Icon item={i} />
                      <b>Window {n + 1}</b>
                      <span className="spacer" />
                      {!session && (
                        <button
                          type="button"
                          className="plain"
                          disabled={draft.items.length === 1}
                          aria-label={"Remove window " + (n + 1)}
                          onClick={() => patch({ items: draft.items.filter((x) => x !== i) })}
                        >
                          <Trash2 size={16} />
                        </button>
                      )}
                    </div>
                    <div className="pair">
                      <label>
                        Type
                        <select
                          value={i.kind}
                          disabled={session}
                          onChange={(e) =>
                            update(i, {
                              kind: e.target.value as Kind,
                              target: "",
                              frames: {},
                              browser: null,
                            })
                          }
                        >
                          {Object.entries(kinds).map(([k, v]) => (
                            <option key={k} value={k}>
                              {v[0]}
                            </option>
                          ))}
                        </select>
                      </label>
                      <label>
                        Window label
                        <input
                          required
                          disabled={session}
                          placeholder="e.g. Algorithms"
                          value={i.label}
                          onChange={(e) => update(i, { label: e.target.value })}
                        />
                      </label>
                    </div>
                    <label>
                      Reference
                      <input
                        required
                        value={i.target}
                        placeholder={kinds[i.kind][1]}
                        onChange={(e) =>
                          update(i, { target: e.target.value, frames: {}, browser: null })
                        }
                      />
                    </label>
                    {["app", "file", "folder"].includes(i.kind) && (
                      <button
                        className="browse"
                        type="button"
                        onClick={async () => {
                          try {
                            const path = await selectDesktop(i.kind);
                            if (path)
                              update(i, {
                                target: path,
                                frames: {},
                                ...(!i.label && !session
                                  ? {
                                      label:
                                        path
                                          .split("/")
                                          .pop()
                                          ?.replace(/\.app$/, "") ?? path,
                                    }
                                  : {}),
                              });
                          } catch (e) {
                            setProblem(e);
                          }
                        }}
                      >
                        Choose {i.kind === "app" ? "application" : i.kind}…
                      </button>
                    )}
                    {i.kind === "codex" && <ChatReference key={i.target} link={i.target} />}
                    {i.kind === "workspace" && (
                      <small>
                        Enable Profile Workspace in the target vault. You can find the plugin under
                        Connections.
                      </small>
                    )}
                    {i.kind === "chrome" && (
                      <div className="actions">
                        {!i.browser && (
                          <small>Select a named group or import its web tabs to enable restore.</small>
                        )}
                        <ChromeLink
                          onPick={(group) =>
                            update(i, {
                              target: group.name,
                              frames: {},
                              browser: {
                                source: group.source,
                                urls: group.urls,
                                tracking: i.browser?.tracking ?? "group",
                              },
                            })
                          }
                        />
                        <label className="import">
                          Import tabs JSON
                          <input
                            type="file"
                            hidden
                            accept=".json"
                            onChange={async (e) => {
                              const f = e.target.files?.[0];
                              e.target.value = "";
                              if (!f) return;
                              try {
                                if (f.size > 500000) throw Error("Group file too large.");
                                const group = parseGroup(await f.text());
                                update(i, {
                                  target: group.name,
                                  browser: {
                                    urls: group.urls,
                                    tracking: i.browser?.tracking ?? "group",
                                  },
                                });
                                setError("");
                              } catch (e) {
                                setProblem(e);
                              }
                            }}
                          />
                        </label>
                        {i.browser && (
                          <>
                            <small>
                              {i.browser.urls.length} tabs ·{" "}
                              {i.browser.source ? "Linked" : "Snapshot only"}
                            </small>
                            <select
                              aria-label="Tab tracking"
                              value={i.browser.tracking}
                              onChange={(e) =>
                                update(i, { browser: { ...i.browser!, tracking: e.target.value } })
                              }
                            >
                              <option value="group">Group only</option>
                              <option value="window">Dedicated window</option>
                              <option value="fixed">Fixed snapshot</option>
                            </select>
                          </>
                        )}
                      </div>
                    )}
                    <div className="pair">
                      <label>
                        Placement
                        <select
                          value={i.layout}
                          onChange={(e) =>
                            update(i, { layout: e.target.value as Item["layout"], frames: {} })
                          }
                        >
                          {options(positions)}
                        </select>
                      </label>
                      <label>
                        Existing match
                        <select
                          disabled={session || i.kind === "codex"}
                          value={i.kind === "codex" ? "ask" : i.reuse}
                          onChange={(e) => update(i, { reuse: e.target.value as Item["reuse"] })}
                        >
                          {options(policies)}
                        </select>
                      </label>
                    </div>
                  </fieldset>
                ))}
                {!session && (
                  <button
                    type="button"
                    disabled={draft.items.length >= 100}
                    onClick={() => patch({ items: [...draft.items, entry()] })}
                  >
                    <Plus size={15} />
                    Add window
                  </button>
                )}
              </>
            )}
            <div className="save">
              <button
                disabled={busy}
                type="button"
                onClick={() => {
                  setDraft(null);
                  setMode("latest");
                  setError("");
                }}
              >
                Cancel
              </button>
              <button disabled={busy} className="primary" type="submit">
                {session ? "Save session" : settings ? "Save settings" : "Save setup"}
              </button>
            </div>
          </form>
        ) : selected ? (
          <div>
            <div className="line title">
              <h1>{selected.setup.name}</h1>
              <button aria-label="Profile settings" onClick={() => go("settings")}>
                <Settings2 size={17} />
              </button>
              <button onClick={() => go("preview")}>
                <LayoutGrid size={16} />
                Preview launch
              </button>
            </div>
            <p className="sub">
              <Monitor size={16} />
              {selected.setup.desktop ? "Separate desktop" : "Current desktop"} <span>·</span>{" "}
              <Clock3 size={15} /> {date(selected.current.time)}
            </p>
            {mode === "latest" && (
              <Live key={id} profile={selected} onUpdate={() => load(id)} onError={setProblem} />
            )}
            <div className="tabs">
              {(["latest", "baseline", "history"] as const).map((key, n) => (
                <button
                  disabled={busy}
                  key={key}
                  className={mode === key ? "active" : ""}
                  onClick={() => go(key)}
                >
                  {["Latest session", "Saved setup", "History"][n]}
                </button>
              ))}
            </div>
            {mode === "preview" ? (
              <>
                <h2>Preview launch</h2>
                <p>
                  Simulate the launch rules for this session. This preview leaves your apps and desktops
                  untouched.
                </p>
                <label className="field">
                  Simulated state
                  <select
                    onChange={(e) => {
                      setPlan(null);
                      setScenario(e.target.value);
                    }}
                    value={scenario}
                  >
                    {options(cases)}
                  </select>
                </label>
                <div className="panel">
                  {plan?.rows.map((r) => (
                    <div className="row" key={r.id}>
                      <ShieldCheck size={18} />
                      <b className="detail">{r.label}</b>
                      {r.decision}
                    </div>
                  ))}
                </div>
                <button onClick={() => go("latest")}>Done</button>
              </>
            ) : mode === "history" ? (
              <>
                <div className="line section">
                  <h2>Session history</h2>
                  <small>{selected.setup.days ? selected.setup.days + " days" : "Unlimited"}</small>
                </div>
                <label className="field">
                  Recovery point
                  <select
                    value={picked}
                    onChange={(e) => {
                      pick(+e.target.value);
                      setConfirm(false);
                    }}
                  >
                    {history.map((r, n) => (
                      <option key={r.revision} value={r.revision}>
                        {n === 0 ? "Current · " : ""}
                        {date(r.time)} · {sources[r.source]} · #{r.revision}
                      </option>
                    ))}
                  </select>
                </label>
                {revision && (
                  <>
                    <WindowList items={revision.items} />
                    {revision.revision !== selected.current.revision && (
                      <button disabled={busy} onClick={() => setConfirm(true)}>
                        <RotateCcw size={16} />
                        Restore this session
                      </button>
                    )}
                  </>
                )}
              </>
            ) : (
              <>
                <div className="line section">
                  <h2>Windows</h2>
                  <button disabled={busy} onClick={() => go(mode === "latest" ? "session" : "edit")}>
                    <Pencil size={15} />
                    {mode === "latest" ? "Update session" : "Edit setup"}
                  </button>
                </div>
                <WindowList items={mode === "latest" ? selected.current.items : selected.setup.items} />
                {mode === "latest" ? (
                  <p className="note">
                    <ShieldCheck size={17} />
                    Layouts save after stable changes. Existing Codex chats stay protected.
                  </p>
                ) : (
                  <button disabled={busy} onClick={() => setConfirm(true)}>
                    <RotateCcw size={15} />
                    Use as latest session
                  </button>
                )}
              </>
            )}
            {confirm && (
              <div className="panel confirm">
                <b>Replace your latest session?</b>
                <p>The previous session will stay in History. The saved setup will stay unchanged.</p>
                <div className="line">
                  <button disabled={busy} onClick={() => setConfirm(false)}>
                    Cancel
                  </button>
                  <button
                    disabled={busy}
                    className="primary"
                    onClick={() =>
                      save(
                        mode === "history"
                          ? { action: "restore", revision: picked }
                          : { action: "reset" },
                      )
                    }
                  >
                    Confirm restore
                  </button>
                </div>
              </div>
            )}
          </div>
        ) : (
          ready && (
            <div className="welcome">
              <div className="illustration">
                <div>
                  <Globe />
                  <CodeXml />
                </div>
                <BookOpen />
              </div>
              <h1>Your first workspace</h1>
              <p>
                Group the apps, chats and notes you use together. Save their positions and keep earlier
                sessions within reach.
              </p>
              <div className="line">
                <button className="primary" onClick={() => create()}>
                  <Plus size={16} />
                  Create a profile
                </button>
                <button onClick={() => create(true)}>Use CS template</button>
              </div>
              <small>
                <CircleHelp size={15} /> The template opens an editor for your own links.
              </small>
            </div>
          )
        )}
      </main>
    </div>
  );
}
createRoot(document.getElementById("root")!).render(<App />);
