import { useState, useEffect } from "react";
import { invoke } from "@tauri-apps/api/core";
import { Play, Scan, ShieldCheck, Download, RefreshCw, Plug, X } from "lucide-react";
import type { Workspace } from "./main";

type Row = { id: string; state: string; message: string };
type Report = {
  rows?: Row[];
  blocked?: string;
  message?: string;
  desktopBlocked?: boolean;
  accessibility?: boolean;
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

export function Live({
  profile,
  onUpdate,
  onError,
}: {
  profile: Workspace;
  onUpdate: () => Promise<void>;
  onError: (e: unknown) => void;
}) {
  const id = profile.setup.id;
  const [running, run] = useState(false);
  const [report, show] = useState<Report>();
  const [status, setStatus] = useState<Status>();
  const [here, useHere] = useState(false);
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
  async function perform(action: string, only: string | null = null, approved = false, current = false) {
    if (running) return;
    run(true);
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
      if (action === "inspect" || action === "settings") {
        if (next.blocked) onError(next.blocked);
        return;
      }
      if (action === "status" && !next.message && !next.blocked)
        next.message = next.accessibility
          ? "Accessibility is enabled."
          : "Enable Accessibility for Profile in System Settings, then recheck.";
      if (action === "launch") useHere(current);
      if (only && next.rows?.length && report?.rows)
        next.rows = report.rows.map((x) => (x.id === only ? next.rows![0] : x));
      show(next);
      if (next.saved) await onUpdate();
      setStatus(await invoke<Status>("live_status", { id }));
    } catch (e) {
      onError(e);
    } finally {
      run(false);
    }
  }
  return (
    <section className="live">
      <div className="actions">
        <button className="primary" disabled={running} onClick={() => perform("launch")}>
          <Play size={15} />
          {running
            ? "Working…"
            : profile.setup.desktop && status?.space
              ? "Return to " + profile.setup.name
              : "Resume"}
        </button>
        <button disabled={running || !status?.tracked} onClick={() => perform("capture")}>
          <Scan size={16} />
          Capture layout
        </button>
        <button disabled={running} onClick={() => perform("status")}>
          <ShieldCheck size={16} />
          Permissions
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
          <Download size={15} />
          Export
        </button>
      </div>
      <small>
        {status?.paused
          ? "Automatic saving paused"
          : status?.suspended
            ? "Resume to apply the changed setup before tracking those windows."
            : status?.tracked
              ? "Watching " +
                status.tracked +
                " linked windows · " +
                (status.last
                  ? "saved " + new Date(status.last * 1000).toLocaleTimeString()
                  : "waiting for stable changes")
              : "Resume to track verified windows"}{" "}
      </small>
      {requests.length > 0 && (
        <details className="consent">
          <summary>
            Permissions for the next launch{grants.length ? " · " + grants.length + " allowed" : ""}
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
                    e.target.checked ? [...grants, item.id] : grants.filter((id) => id !== item.id),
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
      {exported && (
        <div className="panel detailbox">
          <b>Export saved setup</b>
          <p>
            Review the references, paths and URLs before sharing. Browser pairing and history stay here.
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
      {report && (
        <div className="panel detailbox" role="status">
          <div className="line">
            <b>
              {report.blocked ||
                report.message ||
                report.rows?.filter((r) => r.state === "ready").length +
                  " of " +
                  report.rows?.length +
                  " windows ready"}
            </b>
            <button onClick={() => show(undefined)}>Dismiss</button>
          </div>
          {report.accessibility === false && (
            <div className="actions">
              <button onClick={() => perform("settings")}>Open Accessibility settings</button>
              <button onClick={() => perform("status")}>Check again</button>
            </div>
          )}
          {report.desktopBlocked && (
            <div className="actions">
              <button disabled={running} onClick={() => perform("launch")}>
                Retry desktop
              </button>
              <button disabled={running} onClick={() => perform("launch", null, false, true)}>
                Open here once
              </button>
              <button onClick={() => show(undefined)}>Cancel</button>
            </div>
          )}
          {report.rows?.map((r) => (
            <div key={r.id} className="result">
              <div>
                <b>{labels.find((x) => x.id === r.id)?.label}</b>
                <small>{r.message}</small>
              </div>
              {r.state === "protected" ? (
                <div className="actions">
                  <button disabled={running} onClick={() => perform("inspect")}>
                    Inspect Codex
                  </button>
                  <button disabled={running} onClick={() => perform("launch", r.id, false, here)}>
                    Retry
                  </button>
                </div>
              ) : r.state === "permission" ? (
                <button disabled={running} onClick={() => perform("launch", r.id, true, here)}>
                  Allow once
                </button>
              ) : r.state === "attention" ? (
                <button disabled={running} onClick={() => perform("launch", r.id, false, here)}>
                  <RefreshCw size={13} />
                  Retry
                </button>
              ) : null}
            </div>
          ))}
        </div>
      )}
    </section>
  );
}

export function parseGroup(raw: string) {
  if (raw.length > 500000) throw Error("Select a smaller group file.");
  const input = JSON.parse(raw);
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
          <small>{message}</small>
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
              {g.name} · {g.urls.length} tabs · {new URL(g.urls[0]).hostname} · {g.source.slice(0, 5)}
            </button>
          ))}
          <button type="button" disabled={busy} onClick={refresh}>
            Refresh groups
          </button>
          <details>
            <summary>Connect a browser profile</summary>
            <p>
              Load integrations/chrome as an unpacked Chrome extension. Register only its ID. This lets
              the extension exchange group URLs and open tabs through Profile on this Mac.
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
              const chat = await invoke<{ title: string; activity: string }>("check_chat", { link });
              show(chat.title + (chat.activity === "active" ? " · Generating" : " · Found locally"));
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

export function Integrations({ onError }: { onError: (e: unknown) => void }) {
  const [status, set] = useState("");
  async function call(operation: string, choice?: string) {
    try {
      const result = await invoke<{ accessibility?: boolean }>("desktop_tool", { operation, choice });
      if (operation === "status") set(result.accessibility ? "Enabled" : "Permission needed");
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
          void call("status");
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
            Window control <small>{status}</small>
          </h2>
          <p>
            Allow Profile to identify and arrange windows. Confirm any requested permission in System
            Settings.
          </p>
          <div className="actions">
            <button onClick={() => call("settings")}>Accessibility settings</button>
            <button onClick={() => call("status")}>Check again</button>
          </div>
        </section>
        <section>
          <h2>Chrome</h2>
          <p>
            From chrome://extensions, turn on Developer mode and load the chrome folder as an unpacked
            extension. Register its ID in the Chrome group picker, then reload the extension. JSON lists
            work without pairing.
          </p>
          <button onClick={() => call("integrations", "chrome")}>Show Chrome extension</button>
        </section>
        <section>
          <h2>Codex</h2>
          <p>
            Link one local chat per window. Profile selects a visible sidebar row in a new window and
            checks the copied link. If the clipboard is occupied, it asks first. Profile never sends
            prompts or stops a response.
          </p>
        </section>
        <section>
          <h2>Obsidian</h2>
          <p>
            For saved workspaces, copy the obsidian folder into your vault’s .obsidian/plugins folder,
            rename it profile-workspace and enable Profile Workspace. Individual notes work without the
            plugin.
          </p>
          <button onClick={() => call("integrations", "obsidian")}>Show Obsidian plugin</button>
        </section>
      </dialog>
    </>
  );
}
