import { useState, useEffect, useRef } from "react";
import { invoke } from "@tauri-apps/api/core";
import { Play, Scan, ShieldCheck, Download, RefreshCw, Plug, X, ScanLine } from "lucide-react";
import type { Workspace } from "./main";

type Row = { id: string; state: string; message: string };
type Report = {
  rows?: Row[];
  blocked?: string;
  message?: string;
  desktopBlocked?: boolean;
  accessibility?: boolean;
  accessCheck?: boolean;
  saved?: boolean;
};
type Status = {
  suspended?: boolean;
  revision?: number;
  tracked: number;
  space?: number;
  last?: number;
  paused: boolean;
};

export type LaunchResult = { report: Report; here: boolean; references: string };

// Share the latest check between Connections and the launch report. A report
// can outlive the permission problem that produced it.
export function useAccessibility() {
  const [granted, update] = useState<boolean>();
  const [checking, setChecking] = useState(false);
  const [error, setError] = useState("");
  const request = useRef(0);
  async function run(operation: "status" | "settings" | "reveal") {
    const number = ++request.current;
    setChecking(true);
    setError("");
    try {
      const reply = await invoke<Report>("desktop_tool", { operation });
      if (operation === "status" && number === request.current) update(reply.accessibility);
    } catch (e) {
      if (number === request.current) setError(String(e));
    } finally {
      if (number === request.current) setChecking(false);
    }
  }
  useEffect(() => {
    if (granted !== false) return;
    const check = () => void run("status");
    window.addEventListener("focus", check);
    return () => window.removeEventListener("focus", check);
  }, [granted]);
  return { granted, update, checking, error, run };
}

type Access = ReturnType<typeof useAccessibility>;

function AccessControls({ access }: { access: Access }) {
  const { granted, checking, error, run } = access;
  return (
    <>
      {granted === false && (
        <p>
          In Privacy &amp; Security → Accessibility, enable Profile. If it’s already on, remove the
          old Profile entry with − and add this copy with +. Use Finder to locate the running app.
        </p>
      )}
      {error && <p role="alert">{error}</p>}
      <div className="actions">
        <button disabled={checking} onClick={() => run("settings")}>
          Accessibility settings
        </button>
        {granted === false && (
          <button disabled={checking} onClick={() => run("reveal")}>
            Show Profile in Finder
          </button>
        )}
        <button disabled={checking} onClick={() => run("status")}>
          {checking ? "Checking…" : "Check again"}
        </button>
      </div>
    </>
  );
}

export function Live({
  access,
  profile,
  onUpdate,
  onError,
  busy,
  setBusy,
  result,
  onResult,
}: {
  access: Access;
  busy: boolean;
  setBusy: (state: boolean) => void;
  result?: LaunchResult;
  onResult: (next?: LaunchResult) => void;
  profile: Workspace;
  onUpdate: () => Promise<void>;
  onError: (e: unknown) => void;
}) {
  const id = profile.setup.id;
  const [pending, run] = useState<{ action: string; only: string | null }>();
  const running = busy || !!pending;
  const [notice, notify] = useState<Report>();
  // Autosaves change frames without changing which chat or document a retry targets.
  const references = JSON.stringify(profile.current.items.map((i) => [i.id, i.kind, i.target]));
  const launch = result?.references === references ? result : undefined;
  const here = launch?.here ?? false;
  const [status, setStatus] = useState<Status>();
  const [exported, setExport] = useState("");
  const [grants, setGrants] = useState<string[]>([]);
  const labels = profile.current.items;
  const requests = labels.filter((item) => ["codex", "note", "workspace"].includes(item.kind));
  useEffect(() => {
    setGrants([]);
  }, [id, profile.current.revision]);
  useEffect(() => {
    let live = true;
    const tick = async () => {
      try {
        const s = await invoke<Status>("live_status", { id });
        if (live) {
          setStatus(s);
          if (s.revision && s.revision > profile.current.revision) await onUpdate();
        }
      } catch (e) {
        if (live) onError(e);
      }
    };
    void tick();
    const timer = setInterval(tick, 6500);
    return () => {
      live = false;
      clearInterval(timer);
    };
  }, [id, profile.current.revision]);
  async function perform(
    action: string,
    only: string | null = null,
    approved = false,
    current = false,
  ) {
    if (running) return;
    run({ action, only });
    setBusy(true);
    try {
      const allowOnce = action === "launch" && !only ? grants : [];
      if (action === "launch") setGrants([]);
      const next = await invoke<Report>("perform", {
        id,
        action,
        only,
        approved,
        here: current,
        allowOnce,
      });
      if (action === "inspect") {
        if (next.blocked) onError(next.blocked);
        return;
      }
      if (next.accessibility !== undefined) access.update(next.accessibility);
      if (action === "status" && next.accessibility !== undefined) next.accessCheck = true;
      if (action === "launch") {
        const rows = launch?.report.rows;
        const updated = next.rows?.find((r) => r.id === only);
        if (only && updated && rows) next.rows = rows.map((x) => (x.id === only ? updated : x));
        notify(undefined);
        onResult({ report: next, here: current, references });
      } else notify(next);
      if (next.saved) await onUpdate();
      setStatus(await invoke<Status>("live_status", { id }));
    } catch (e) {
      onError(e);
    } finally {
      run(undefined);
      setBusy(false);
    }
  }
  return (
    <section className="live" aria-label="Launch controls" aria-busy={running}>
      <div className="actions">
        <button className="primary" disabled={running} onClick={() => perform("launch")}>
          <Play size={16} />
          {pending?.action === "launch" && !pending.only
            ? "Opening…"
            : profile.setup.desktop && status?.space
              ? "Return to " + profile.setup.name
              : "Resume"}
        </button>
        <button
          title={
            status?.tracked
              ? "Save verified window positions"
              : "Resume to link windows before capturing their layout"
          }
          disabled={running || !status?.tracked}
          onClick={() => perform("capture")}
        >
          <Scan size={16} />
          {pending?.action === "capture" ? "Capturing…" : "Capture layout"}
        </button>
        <button disabled={running} onClick={() => perform("status")}>
          <ShieldCheck size={16} />
          {pending?.action === "status" ? "Checking…" : "Permissions"}
        </button>
        <button
          disabled={running}
          onClick={async () => {
            try {
              setExport(await invoke<string>("export_setup", { id }));
            } catch (e) {
              onError(e);
            }
          }}
        >
          <Download size={16} />
          Export
        </button>
      </div>
      <div className="launch-meta">
        <small role="status">
          <ScanLine size={16} />
          {status?.paused
            ? "Automatic saving paused"
            : status?.suspended
              ? "Resume to apply the changed setup before tracking those windows."
              : status?.tracked
                ? "Watching " +
                  status.tracked +
                  (status.tracked === 1 ? " linked window · " : " linked windows · ") +
                  (status.last
                    ? "saved " + new Date(status.last * 1000).toLocaleTimeString()
                    : "waiting for stable changes")
                : "Resume to track window positions"}{" "}
        </small>
        {requests.length > 0 && (
          <details className="consent">
            <summary>
              Permissions for the next launch
              {grants.length ? " · " + grants.length + " allowed" : ""}
            </summary>
            <small>
              Approve these requests before switching desktops, or review each one after launch.
            </small>
            {requests.map((item) => (
              <label key={item.id}>
                <input
                  type="checkbox"
                  disabled={running}
                  checked={grants.includes(item.id)}
                  onChange={(e) =>
                    setGrants(
                      e.target.checked
                        ? [...grants, item.id]
                        : grants.filter((id) => id !== item.id),
                    )
                  }
                />
                <span>
                  <b>{item.label}</b> ·{" "}
                  {item.kind === "codex"
                    ? "Temporarily use and restore plain clipboard text to check the chat link."
                    : item.kind === "workspace"
                      ? "Request a new window. Review the files in Obsidian."
                      : "Open this note in a new Obsidian window. The active vault may change."}
                </span>
              </label>
            ))}
          </details>
        )}
      </div>
      {exported && (
        <div className="panel detailbox">
          <b>Export saved setup</b>
          <p>
            Review the references, paths and URLs before sharing. Browser pairing and history stay
            here.
          </p>
          <textarea
            aria-label="Exported setup"
            readOnly
            value={exported}
            onFocus={(e) => e.target.select()}
          />
          <div className="actions">
            <button
              onClick={async () => {
                try {
                  const result = await invoke<{ saved?: boolean }>("desktop_tool", {
                    operation: "export",
                    id,
                  });
                  if (result.saved) setExport("");
                } catch (e) {
                  onError(e);
                }
              }}
            >
              Save JSON…
            </button>
            <button onClick={() => setExport("")}>Close</button>
          </div>
        </div>
      )}
      {[notice, launch?.report].map(
        (report, index) =>
          report && (
            <div key={index} className="panel detailbox" role="status">
              <div className="line">
                <b>
                  {report.accessCheck
                    ? access.granted
                      ? "Accessibility is enabled."
                      : "macOS hasn’t authorized this copy of Profile."
                    : report.blocked ||
                      report.message ||
                      (report.rows?.filter((r) => r.state === "ready").length ?? 0) +
                        " of " +
                        (report.rows?.length ?? 0) +
                        " windows ready"}
                </b>
                <button
                  disabled={running}
                  onClick={() => (index === 0 ? notify(undefined) : onResult())}
                >
                  Dismiss
                </button>
              </div>
              {report.accessibility !== undefined &&
                access.granted === false &&
                (index === 0 || notice?.accessibility === undefined) && (
                  <AccessControls access={access} />
                )}
              {report.desktopBlocked && (
                <div className="actions">
                  <button disabled={running} onClick={() => perform("launch")}>
                    Retry desktop
                  </button>
                  <button disabled={running} onClick={() => perform("launch", null, false, true)}>
                    Open here once
                  </button>
                  <button disabled={running} onClick={() => onResult()}>
                    Cancel
                  </button>
                </div>
              )}
              {report.rows?.map((r) => (
                <div key={r.id} className="result">
                  <div>
                    <b>{labels.find((x) => x.id === r.id)?.label}</b>
                    <small>{r.message}</small>
                  </div>
                  {pending?.only === r.id ? (
                    <small>Opening window…</small>
                  ) : r.state === "protected" ? (
                    <div className="actions">
                      <button disabled={running} onClick={() => perform("inspect")}>
                        {pending?.action === "inspect" ? "Inspecting…" : "Inspect Codex"}
                      </button>
                      <button
                        disabled={running}
                        onClick={() => perform("launch", r.id, false, here)}
                      >
                        Retry
                      </button>
                    </div>
                  ) : r.state === "permission" ? (
                    <button disabled={running} onClick={() => perform("launch", r.id, true, here)}>
                      Allow once
                    </button>
                  ) : r.state === "attention" ? (
                    <button disabled={running} onClick={() => perform("launch", r.id, false, here)}>
                      <RefreshCw size={16} />
                      Retry
                    </button>
                  ) : null}
                </div>
              ))}
            </div>
          ),
      )}
    </section>
  );
}

export function parseGroup(raw: string) {
  if (raw.length > 500000) throw Error("Select a smaller group file.");
  let input;
  try {
    input = JSON.parse(raw);
  } catch {
    throw Error("Could not read this file. Choose a JSON list of web URLs or a tab group.");
  }
  const urls = Array.isArray(input) ? input : (input?.urls ?? input?.tabs);
  if (!Array.isArray(urls) || urls.length < 1 || urls.length > 100)
    throw Error("Choose a JSON array with 1–100 URLs or a group with tabs.");
  const checked = urls.map((v) => {
    const s = typeof v === "string" ? v : v?.url;
    if (typeof s !== "string" || s.length > 4096 || s.trim() !== s) throw Error("Invalid tab URL.");
    const u = new URL(s);
    if (!["https:", "http:"].includes(u.protocol) || u.password || u.username)
      throw Error("Only web tabs without credentials can be imported.");
    return s;
  });
  return { name: String(input.name || input.title || "Imported group"), urls: checked };
}

type Group = { name: string; source: string; urls: string[] };
export function ChromeLink({ onPick }: { onPick: (group: Group) => void }) {
  const [open, toggle] = useState(false);
  const [extension, set] = useState("");
  const [groups, list] = useState<Group[]>([]);
  const [message, say] = useState("");
  const [busy, lock] = useState(false);
  async function refresh() {
    lock(true);
    list([]);
    say("Looking for groups…");
    try {
      const results = await invoke<Group[]>("groups");
      list(results);
      say(
        results.length
          ? "Select a named group"
          : "No groups found. Check the extension and open a named group with web tabs.",
      );
    } catch (e) {
      say(String(e));
    } finally {
      lock(false);
    }
  }
  return (
    <>
      <button
        type="button"
        disabled={busy}
        onClick={() => {
          toggle(!open);
          if (!open) void refresh();
        }}
      >
        {open ? "Close picker" : "Select from Chrome"}
      </button>
      {open && (
        <div className="panel detailbox">
          <small role="status">{message}</small>
          {groups.map((g, i) => (
            <button
              type="button"
              key={i}
              title={g.urls.join("\n")}
              onClick={() => {
                onPick(g);
                toggle(false);
              }}
            >
              {g.name} · {g.urls.length} {g.urls.length === 1 ? "tab" : "tabs"} ·{" "}
              {new URL(g.urls[0]).hostname} · {g.source.slice(0, 5)}
            </button>
          ))}
          <button type="button" disabled={busy} onClick={refresh}>
            Refresh groups
          </button>
          <details>
            <summary>Connect a browser profile</summary>
            <p>
              Load integrations/chrome as an unpacked Chrome extension. Register only its ID. This
              lets the extension exchange group URLs and open tabs through Profile on this Mac.
            </p>
            <input
              aria-label="Chrome extension ID"
              placeholder="32-letter extension ID"
              value={extension}
              onChange={(e) => set(e.target.value)}
            />
            <button
              type="button"
              onClick={async () => {
                try {
                  await invoke("pair_chrome", { extension });
                  say("Registered. Reload the extension and refresh groups.");
                } catch (e) {
                  say(String(e));
                }
              }}
            >
              Register extension
            </button>
          </details>
        </div>
      )}
    </>
  );
}

export async function selectDesktop(choice: string) {
  return (await invoke<{ selection?: string }>("desktop_tool", { operation: "choose", choice }))
    .selection;
}
export function ChatReference({ link }: { link: string }) {
  const [message, show] = useState("");
  const [checking, check] = useState(false);
  return (
    <div className="chatref">
      <small>
        In Codex, press ⌘⌥L on the chat and paste its link above. Keep it visible in the sidebar.
      </small>
      <div className="actions">
        <button
          type="button"
          disabled={!link || checking}
          onClick={async () => {
            check(true);
            try {
              const chat = await invoke<{ title: string; activity: string }>("check_chat", {
                link,
              });
              show(
                chat.title + (chat.activity === "active" ? " · Generating" : " · Found locally"),
              );
            } catch (e) {
              show(String(e));
            } finally {
              check(false);
            }
          }}
        >
          {checking ? "Checking…" : "Check chat link"}
        </button>
        <small role="status">{message}</small>
      </div>
    </div>
  );
}

export function Integrations({
  access,
  onError,
}: {
  access: Access;
  onError: (e: unknown) => void;
}) {
  async function showFolder(choice: string) {
    try {
      await invoke("desktop_tool", { operation: "integrations", choice });
    } catch (e) {
      onError(e);
      document.querySelector<HTMLDialogElement>("#connections")?.close();
    }
  }
  return (
    <>
      <button
        className="connection"
        onClick={() => {
          document.querySelector<HTMLDialogElement>("#connections")?.showModal();
          void access.run("status");
        }}
      >
        <Plug size={16} />
        Connections
      </button>
      <dialog id="connections" aria-labelledby="connection-title">
        <div className="line">
          <h1 id="connection-title">Connections</h1>
          <button
            aria-label="Close connections"
            onClick={() => document.querySelector<HTMLDialogElement>("#connections")?.close()}
          >
            <X size={16} />
          </button>
        </div>
        <section>
          <h2>
            Window control{" "}
            <small role="status">
              {access.checking
                ? "Checking…"
                : access.granted === undefined
                  ? ""
                  : access.granted
                    ? "Enabled"
                    : "Permission needed"}
            </small>
          </h2>
          {access.granted !== false && (
            <p>Profile uses Accessibility to identify and arrange windows.</p>
          )}
          <AccessControls access={access} />
        </section>
        <section>
          <h2>Chrome</h2>
          <p>
            From chrome://extensions, turn on Developer mode and load the chrome folder as an
            unpacked extension. Register its ID in the Chrome group picker, then reload the
            extension. JSON lists work without pairing.
          </p>
          <button onClick={() => showFolder("chrome")}>Show Chrome extension</button>
        </section>
        <section>
          <h2>Codex</h2>
          <p>
            Link one local chat per window. Profile selects a visible sidebar row in a new window
            and checks the copied link. If the clipboard is occupied, it asks first. Profile never
            sends prompts or stops a response.
          </p>
        </section>
        <section>
          <h2>Obsidian</h2>
          <p>
            For saved workspaces, copy the obsidian folder into your vault’s .obsidian/plugins
            folder, rename it profile-workspace and enable Profile Workspace. Individual notes work
            without the plugin.
          </p>
          <button onClick={() => showFolder("obsidian")}>Show Obsidian plugin</button>
        </section>
      </dialog>
    </>
  );
}
