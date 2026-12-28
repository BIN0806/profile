import { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { invoke } from "@tauri-apps/api/core";
import {
  Check,
  PanelLeft,
  PanelsTopLeft,
  Clock3,
  Database,
  History,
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
import { kinds, positions, Icon, WindowList, TemplatePreview } from "./Windows";
import { Appearance, ImportJSON, RequiredField } from "./Controls";
import {
  ChromeLink,
  Live,
  type LaunchResult,
  parseGroup,
  ChatReference,
  Integrations,
  selectDesktop,
  useAccessibility,
} from "./Live";
const mark = new URL("./mark.svg", import.meta.url).href;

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
const entry = (
  kind: Kind = "app",
  label = "",
  layout: Item["layout"] = "auto",
  target = "",
): Item => ({
  id: crypto.randomUUID(),
  kind,
  label,
  target,
  layout,
  reuse: "ask",
});
const blank = (sample: boolean): Setup => ({
  id: crypto.randomUUID(),
  name: sample ? "Study" : "",
  desktop: sample,
  days: 30,
  items: sample
    ? [
        entry("chrome", "Course tabs", "topLeft", "Study"),
        entry("codex", "Chatbots", "bottomLeft"),
        entry("note", "Class notes", "right"),
      ]
    : [entry()],
});
const sampleWindows = blank(true).items;
const options = (map: Record<string, string>) =>
  Object.entries(map).map(([v, n]) => (
    <option key={v} value={v}>
      {n}
    </option>
  ));
function Settings({ draft, patch }: { draft: Setup; patch: (p: Partial<Setup>) => void }) {
  return (
    <div className="panel settings">
      <label>
        <Monitor size={18} />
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
        <History size={18} />
        <span>
          <b>Session history</b>
          <small>The latest session is always kept.</small>
        </span>
        <select
          aria-label="History period"
          value={draft.days ?? "all"}
          onChange={(e) =>
            patch({ days: e.target.value === "all" ? null : Number(e.target.value) })
          }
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
  const access = useAccessibility();
  const [records, setRecords] = useState<Workspace[]>([]);
  const [ready, setReady] = useState(false);
  const [id, setId] = useState("");
  const [mode, setMode] = useState<Mode>("latest");
  const [draft, setDraft] = useState<Setup | null>(null);
  const [history, setHistory] = useState<Session[]>([]);
  const [picked, pick] = useState(0);
  const [error, setError] = useState("");
  const [confirm, setConfirm] = useState(false);
  const [busy, setBusy] = useState(false);
  const [menu, setMenu] = useState(false);
  const [reports, setReports] = useState<Record<string, LaunchResult | undefined>>({});
  const main = useRef<HTMLElement>(null);
  const alert = useRef<HTMLDivElement>(null);
  const restore = useRef<HTMLDialogElement>(null);
  const menuToggle = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    if (error) {
      alert.current?.focus({ preventScroll: true });
      alert.current?.scrollIntoView({ block: "nearest" });
    }
  }, [error]);
  useEffect(() => {
    if (confirm) restore.current?.showModal();
  }, [confirm]);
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
          : "Profile could not complete that action. Try again.",
    );
  async function load(prefer?: string) {
    const result = await invoke<Workspace[]>("profiles");
    setRecords(result);
    setId((previous) =>
      result.some((p) => p.setup.id === (prefer || previous))
        ? prefer || previous
        : result[0]?.setup.id || "",
    );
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
    if (menu) {
      setMenu(false);
      main.current?.focus();
    }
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
    setMenu(false);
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
  async function save(edit: object, layoutRevision?: number) {
    const key = draft?.id ?? id;
    setBusy(true);
    setError("");
    try {
      await invoke("update", {
        id: key,
        expected: layoutRevision ?? records.find((r) => r.setup.id === key)?.current.revision ?? 0,
        edit,
      });
      setReports((previous) => ({ ...previous, [key]: undefined }));
      await load(key);
      if (layoutRevision === undefined) setMode("latest");
      setDraft(null);
      setConfirm(false);
    } catch (e) {
      setConfirm(false);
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
      <aside
        onKeyDown={(e) => {
          if (e.key === "Escape" && menu && !document.querySelector("dialog[open]")) {
            setMenu(false);
            menuToggle.current?.focus();
          }
        }}
      >
        <div className="brand">
          <img src={mark} alt="" width={32} height={32} />
          Profile
          <button
            type="button"
            className="menu"
            ref={menuToggle}
            aria-controls="library"
            aria-expanded={menu}
            onClick={() => setMenu(!menu)}
          >
            <PanelLeft size={16} /> Menu
          </button>
        </div>
        <div className={"library" + (menu ? " expanded" : "")} id="library">
          <button className="new" disabled={editing || busy || !ready} onClick={() => create()}>
            <Plus size={17} />
            New profile
          </button>
          <div className="cap">
            Profiles <span>{records.length}</span>
          </div>
          <nav aria-label="Profiles">
            {records.map(({ setup: p }, i) => (
              <button
                key={p.id}
                disabled={editing || busy}
                aria-current={id === p.id && !isNew ? "page" : undefined}
                className={id === p.id && !isNew ? "chosen" : ""}
                onClick={() => go("latest", records[i])}
              >
                <PanelsTopLeft size={18} />
                <span title={p.name}>{p.name}</span>
                {id === p.id && !isNew && <Check size={16} />}
              </button>
            ))}
          </nav>
          <ImportJSON
            label="Import profile"
            disabled={editing || busy}
            onChange={async (e) => {
              const f = e.target.files?.[0];
              e.target.value = "";
              if (!f) return;
              try {
                if (f.size > 5000000) throw Error("Choose a profile JSON file under 5 MB.");
                const incoming = await invoke<Setup>("read_setup", { raw: await f.text() });
                setMenu(false);
                setDraft(incoming);
                setMode("edit");
                setError("");
              } catch (e) {
                setProblem(e);
              }
            }}
          />
          <Integrations access={access} onError={setProblem} />
          <Appearance />
          <footer>
            <Database size={16} />
            Stored locally
          </footer>
        </div>
      </aside>
      <main tabIndex={-1} ref={main}>
        {error && (
          <div className="error" role="alert" tabIndex={-1} ref={alert}>
            {error}{" "}
            <button
              onClick={() => {
                setError("");
                if (!draft) void load(id).catch(setProblem);
              }}
            >
              {draft ? "Dismiss" : "Refresh"}
            </button>
          </div>
        )}
        {!ready && !error && <p>Opening local profiles…</p>}
        {draft ? (
          <form
            onSubmit={(e) => {
              e.preventDefault();
              void save(
                session
                  ? { action: "session", items: draft.items }
                  : { action: "save", setup: draft },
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
            {!isNew && <p className="editing-name">{draft.name}</p>}
            {session && <p>Only the latest session will change.</p>}
            {!session && !settings && (
              <RequiredField
                label="Profile name"
                autoFocus
                maxLength={80}
                placeholder="e.g. Study"
                value={draft.name}
                onChange={(e) => patch({ name: e.target.value })}
              />
            )}
            {!session && <Settings draft={draft} patch={patch} />}
            {!settings && (
              <>
                <div className="line section">
                  <h2>Windows</h2>
                  <small>One app or reference per window</small>
                </div>
                {draft.items.map((i, n) => (
                  <fieldset key={i.id} aria-label={"Window " + (n + 1)} className="panel item">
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
                      <RequiredField
                        label="Window label"
                        disabled={session}
                        placeholder="e.g. Chatbots"
                        value={i.label}
                        onChange={(e) => update(i, { label: e.target.value })}
                      />
                    </div>
                    <RequiredField
                      label="Reference"
                      value={i.target}
                      placeholder={kinds[i.kind][1]}
                      onChange={(e) =>
                        update(i, { target: e.target.value, frames: {}, browser: null })
                      }
                    />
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
                          <small>
                            Select a named group or import its web tabs to enable restore.
                          </small>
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
                        <ImportJSON
                          label="Import tabs JSON"
                          onChange={async (e) => {
                            const f = e.target.files?.[0];
                            e.target.value = "";
                            if (!f) return;
                            try {
                              if (f.size > 500000)
                                throw Error("Choose a tabs JSON file under 500 KB.");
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
                        {i.browser && (
                          <>
                            <small>
                              {i.browser.urls.length} {i.browser.urls.length === 1 ? "tab" : "tabs"}{" "}
                              · {i.browser.source ? "Linked" : "Snapshot only"}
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
                    <Plus size={16} />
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
                {busy
                  ? "Saving…"
                  : session
                    ? "Save session"
                    : settings
                      ? "Save settings"
                      : "Save setup"}
              </button>
            </div>
          </form>
        ) : selected ? (
          <div>
            <div className="line title">
              <h1>{selected.setup.name}</h1>
              <button
                title="Profile settings"
                disabled={busy}
                aria-label="Profile settings"
                onClick={() => go("settings")}
              >
                <Settings2 size={17} />
              </button>
              <button
                disabled={busy}
                aria-pressed={mode === "preview"}
                onClick={() => go("preview")}
              >
                <LayoutGrid size={16} />
                Preview launch
              </button>
            </div>
            <p className="sub">
              <span>
                <Monitor size={16} />
                {selected.setup.desktop ? "Separate desktop" : "Current desktop"}
              </span>
              <span>
                <Clock3 size={16} /> Last saved {date(selected.current.time)}
              </span>
            </p>
            {mode === "latest" && (
              <Live
                key={id}
                access={access}
                profile={selected}
                onUpdate={() => load()}
                onError={setProblem}
                busy={busy}
                setBusy={setBusy}
                result={reports[id]}
                onResult={(result) => setReports((prev) => ({ ...prev, [id]: result }))}
              />
            )}
            <div className="tabs" role="group" aria-label="Profile views">
              {(["latest", "baseline", "history"] as const).map((key, n) => (
                <button
                  disabled={busy}
                  key={key}
                  aria-pressed={mode === key}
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
                  Simulate the launch rules for this session. This preview leaves your apps and
                  desktops untouched.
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
                <div className="panel decisions" aria-live="polite">
                  {!plan && !error && <small>Checking launch rules…</small>}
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
                    <WindowList key={revision.revision} items={revision.items} />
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
                <WindowList
                  key={id + mode}
                  items={mode === "latest" ? selected.current.items : selected.setup.items}
                  revision={selected.current.revision}
                  busy={busy}
                  onResize={(changed, revision) => {
                    const items = selected.setup.items.map(
                      (i) => changed.find((c) => c.id === i.id) ?? i,
                    );
                    return save(
                      mode === "latest"
                        ? { action: "session", items: changed }
                        : { action: "save", setup: { ...selected.setup, items } },
                      revision,
                    );
                  }}
                  action={
                    <button
                      className="edit-link"
                      disabled={busy}
                      onClick={() => go(mode === "latest" ? "session" : "edit")}
                    >
                      <Pencil size={16} />
                      {mode === "latest" ? "Update session" : "Edit setup"}
                    </button>
                  }
                />
                {mode === "baseline" && (
                  <button disabled={busy} onClick={() => setConfirm(true)}>
                    <RotateCcw size={16} />
                    Use as latest session
                  </button>
                )}
              </>
            )}
            {confirm && (
              <dialog
                ref={restore}
                className="confirm"
                aria-labelledby="restore-title"
                onClose={() => setConfirm(false)}
              >
                <h2 id="restore-title">Replace your latest session?</h2>
                <p>
                  Your saved setup stays the same. You can recover the previous session from
                  History.
                </p>
                <div className="line">
                  <button disabled={busy} onClick={() => restore.current?.close()}>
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
              </dialog>
            )}
          </div>
        ) : (
          ready && (
            <div className="welcome">
              <div>
                <h1>Set up your first profile</h1>
                <p>
                  Save the apps, chats and notes you use together. Resume them in the same window
                  layout when you return.
                </p>
                <div className="line">
                  <button className="primary" onClick={() => create()}>
                    <Plus size={16} />
                    Create a profile
                  </button>
                  <button onClick={() => create(true)}>Use template</button>
                </div>
                <small>You can edit the template before saving. No apps will open.</small>
              </div>
              <TemplatePreview items={sampleWindows} />
            </div>
          )
        )}
      </main>
    </div>
  );
}
createRoot(document.getElementById("root")!).render(<App />);
