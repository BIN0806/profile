import { useEffect, useRef, useState, type ReactNode, type PointerEvent } from "react";
import { invoke } from "@tauri-apps/api/core";
import { edges, horizontal, resize, type Edge } from "./resize";
import {
  AppWindow,
  BookOpen,
  CodeXml,
  File,
  Folder,
  Globe,
  Layers,
  LayoutGrid,
  Monitor,
  PanelsTopLeft,
} from "lucide-react";
import type { Item } from "./main";

export const kinds = {
  app: ["Application", "App name or path", AppWindow],
  file: ["File", "File path", File],
  folder: ["Folder", "Folder path", Folder],
  url: ["Web page", "https://example.com", Globe],
  chrome: ["Chrome group", "Group name", Layers],
  codex: ["Codex chat", "codex://threads/…", CodeXml],
  note: ["Obsidian note", "Vault/Note.md or obsidian://open link", BookOpen],
  workspace: ["Obsidian workspace", "Vault/Workspace name", LayoutGrid],
} as const;
export const positions = {
  auto: "Automatic",
  left: "Left half",
  right: "Right half",
  topLeft: "Upper left",
  bottomLeft: "Lower left",
  topRight: "Upper right",
  bottomRight: "Lower right",
  full: "Full area",
};
export function Icon({ item }: { item: Item }) {
  const Glyph = kinds[item.kind][2];
  return (
    <i aria-hidden className={"glyph " + item.kind}>
      <Glyph size={18} />
    </i>
  );
}

const presets: Partial<Record<Item["layout"], number[]>> = {
  left: [0, 0, 0, 0.5, 1],
  right: [0, 0.5, 0, 0.5, 1],
  full: [0, 0, 0, 1, 1],
  topLeft: [0, 0, 0, 0.5, 0.5],
  topRight: [0, 0.5, 0, 0.5, 0.5],
  bottomLeft: [0, 0, 0.5, 0.5, 0.5],
  bottomRight: [0, 0.5, 0.5, 0.5, 0.5],
};

function displays(key: string) {
  return key.split("|").map((screen) => {
    const [width, height] = screen.split("@")[0].split("x").map(Number);
    return width > 0 && height > 0 ? { width, height } : null;
  });
}

function arrangement(key: string) {
  return displays(key)
    .map((d, n) => (d ? d.width + " × " + d.height : "Display " + (n + 1)))
    .join(" + ");
}

// Match Geometry.resolve in Runtime.swift when an item lacks this display configuration.
function placement(item: Item, key: string) {
  const screens = displays(key);
  function distance(saved: string) {
    const parts = displays(saved);
    let total = Math.abs(parts.length - screens.length) * 8;
    for (let i = 0; i < Math.min(parts.length, screens.length); i++) {
      const a = parts[i],
        b = screens[i];
      if (!a || !b) return Infinity;
      total += Math.abs(a.width / b.width - 1) + Math.abs(a.height / b.height - 1);
    }
    return total;
  }
  const match = item.frames?.[key]
    ? key
    : Object.keys(item.frames ?? {})
        .sort()
        .sort((a, b) => distance(a) - distance(b))[0];
  const raw = item.frames?.[match] ?? presets[item.layout];
  if (!raw) return null;
  const index = raw[0] >= 0 && raw[0] < screens.length ? raw[0] : 0;
  const screen = screens[index];
  const width = Math.min(1, Math.max(screen ? 160 / screen.width : 0, raw[3]));
  const height = Math.min(1, Math.max(screen ? 100 / screen.height : 0, raw[4]));
  const left = Math.max(0, Math.min(1 - width, raw[1]));
  const top = Math.max(0, Math.min(1 - height, raw[2]));
  return {
    index,
    coordinates: [index, left, top, width, height],
    name: match ? (match === key ? "Custom" : "Adapted") : positions[item.layout],
    style: {
      left: left * 100 + "%",
      top: top * 100 + "%",
      width: width * 100 + "%",
      height: height * 100 + "%",
    },
  };
}
type Frame = ReturnType<typeof placement>;

function Screens({
  items,
  frames,
  display,
  active,
  onHover,
  editor,
}: {
  items: Item[];
  frames: Frame[];
  display: string;
  active?: string;
  onHover?: (id: string) => void;
  editor?: (index: number, edge: Edge, pixels: number) => ReactNode;
}) {
  return (
    <div className="maps">
      {displays(display).map((screen, n) => (
        <figure key={n}>
          <div
            className="screen"
            aria-hidden={editor ? undefined : true}
            style={{
              aspectRatio: screen ? screen.width + "/" + screen.height : "16/10",
              maxWidth: screen ? (52 * screen.width) / screen.height + "vh" : "100%",
            }}
            onMouseLeave={() => onHover?.("")}
          >
            {frames.map((f, k) => {
              if (!f || f.index !== n) return null;
              const item = items[k];
              return (
                <span
                  key={item.id}
                  title={item.label}
                  className={item.id === active ? "lit" : ""}
                  style={f.style}
                  onMouseEnter={() => onHover?.(item.id)}
                  onMouseLeave={() => onHover?.("")}
                >
                  <i className="window-bar" />
                  <Icon item={item} />
                  <b>{item.label}</b>
                  {editor &&
                    screen &&
                    edges.map((edge) =>
                      editor(k, edge, horizontal(edge) ? screen.width : screen.height),
                    )}
                </span>
              );
            })}
          </div>
          <figcaption>
            <Monitor size={16} />
            {screen
              ? "Display " + (n + 1) + " · " + screen.width + " × " + screen.height
              : "Primary display"}
          </figcaption>
        </figure>
      ))}
    </div>
  );
}

export function TemplatePreview({ items }: { items: Item[] }) {
  const [hover, point] = useState("");
  return (
    <div className="sample">
      <h2>Template</h2>
      <Screens
        items={items}
        frames={items.map((i) => placement(i, ""))}
        display=""
        active={hover || items[0].id}
        onHover={point}
      />
      <small>
        <span>Web browser and AI chatbot on the left,</span>{" "}
        <span>note-taking software on the right.</span>
      </small>
    </div>
  );
}

function Reference({ item: i }: { item: Item }) {
  const browser = i.browser;
  if (browser)
    return (
      <details>
        <summary>
          {browser.urls.length} {browser.urls.length === 1 ? "tab" : "tabs"} ·{" "}
          {browser.source
            ? ({ group: "Group tracking", window: "Window tracking", fixed: "Fixed snapshot" }[
                browser.tracking
              ] ?? "Linked")
            : "Saved URLs"}
        </summary>
        <small>Group · {i.target}</small>
        {browser.urls.map((url, n) => (
          <small key={n}>{url}</small>
        ))}
      </details>
    );
  if (i.kind === "codex")
    return (
      <details>
        <summary>Chat link</summary>
        <small>{i.target}</small>
        <small>Profile checks the chat ID in a new native window.</small>
      </details>
    );
  return (
    <small className="target" title={i.target}>
      {i.target}
    </small>
  );
}

type Drag = {
  index: number;
  edge: Edge;
  frames: (number[] | null)[];
  start: number;
  size: number;
  independent: boolean;
  revision: number;
  display: string;
};

export function WindowList({
  items,
  action,
  onResize,
  revision = 0,
  busy,
}: {
  items: Item[];
  action?: ReactNode;
  revision?: number;
  busy?: boolean;
  onResize?: (changed: Item[], revision: number) => Promise<void>;
}) {
  const layout = useRef<HTMLDetailsElement>(null);
  const [choice, select] = useState("");
  const [hover, point] = useState("");
  const [focused, focus] = useState("");
  const [pinned, pin] = useState("");
  const [current, setCurrent] = useState("");
  const [preview, setPreview] = useState<(number[] | null)[]>();
  const drag = useRef<Drag | null>(null);
  const active = drag.current ? items[drag.current.index]?.id : hover || focused || pinned;
  useEffect(() => {
    if (!onResize) return;
    let mounted = true;
    invoke<{ display: string }>("desktop_tool", { operation: "display" })
      .then((result) => {
        if (mounted) setCurrent(result.display);
      })
      .catch(() => {
        if (mounted) setCurrent("");
      });
    return () => {
      mounted = false;
    };
  }, [!!onResize]);
  const keys = Array.from(new Set(items.flatMap((i) => Object.keys(i.frames ?? {}))));
  if (current && !keys.includes(current)) keys.unshift(current);
  const display = keys.includes(choice) ? choice : current || keys[0] || "";
  const frames = items.map((item, index) => {
    const changed = preview?.[index];
    return changed
      ? placement({ ...item, frames: { [display]: changed } }, display)
      : placement(item, display);
  });
  const coordinates = frames.map((f) => f?.coordinates ?? null);
  const editable = !!onResize && !!display;
  const activeFrame = frames[items.findIndex((item) => item.id === active)];
  const activeDisplay = activeFrame && displays(display)[activeFrame.index];
  function commit(before: (number[] | null)[], after: (number[] | null)[], expected: number) {
    if (!onResize || busy) {
      setPreview(undefined);
      return;
    }
    const changed = items.flatMap((item, i) => {
      const next = after[i];
      if (!next || next === before[i]) return [];
      return [{ ...item, frames: { ...item.frames, [display]: next } }];
    });
    if (!changed.length) {
      setPreview(undefined);
      return;
    }
    select(display);
    setPreview(after);
    void onResize(changed, expected).finally(() => setPreview(undefined));
  }
  function handle(index: number, edge: Edge, pixels: number) {
    const across = horizontal(edge);
    const value = (e: PointerEvent) => (across ? e.clientX : e.clientY);
    function move(e: PointerEvent<HTMLButtonElement>, finish: boolean) {
      const d = drag.current;
      if (!d || !e.currentTarget.hasPointerCapture(e.pointerId)) return;
      const next = resize(
        d.frames,
        index,
        edge,
        (value(e) - d.start) / d.size,
        pixels,
        d.independent,
      );
      if (finish) {
        drag.current = null;
        if (d.display === display) commit(d.frames, next, d.revision);
        else setPreview(undefined);
      } else setPreview(next);
    }
    function cancel() {
      if (!drag.current) return;
      drag.current = null;
      setPreview(undefined);
    }
    return (
      <button
        key={edge}
        className={"edge " + edge}
        type="button"
        aria-label={items[index].label + " · Resize " + edge + " edge"}
        aria-disabled={busy}
        onFocus={() => focus(items[index].id)}
        onBlur={() => focus("")}
        onPointerDown={(e) => {
          if (busy || drag.current || e.button !== 0 || !e.isPrimary) return;
          const screen = e.currentTarget.closest<HTMLElement>(".screen")!;
          e.currentTarget.setPointerCapture(e.pointerId);
          drag.current = {
            index,
            edge,
            frames: coordinates,
            start: value(e),
            size: across ? screen.clientWidth : screen.clientHeight,
            independent: e.shiftKey,
            revision,
            display,
          };
          setPreview(coordinates);
        }}
        onPointerMove={(e) => move(e, false)}
        onPointerUp={(e) => move(e, true)}
        onLostPointerCapture={cancel}
        onKeyDown={(e) => {
          if (e.key === "Escape") return cancel();
          const direction =
            e.key === (across ? "ArrowLeft" : "ArrowUp")
              ? -1
              : e.key === (across ? "ArrowRight" : "ArrowDown")
                ? 1
                : 0;
          if (!direction || busy || drag.current) return;
          e.preventDefault();
          const delta = (direction * (e.altKey ? 1 : 10)) / pixels;
          commit(
            coordinates,
            resize(coordinates, index, edge, delta, pixels, e.shiftKey),
            revision,
          );
        }}
      />
    );
  }
  const mapped = frames.filter(Boolean).length;
  const multiple = display.includes("|");
  return (
    <div className="workspace">
      <section aria-label="Windows">
        <div className="line list-title">
          <h2>
            Windows <small>{items.length}</small>
          </h2>
          {action}
        </div>
        <div className="rows">
          {items.map((i, n) => {
            const f = frames[n];
            const where = f
              ? (multiple ? "Display " + (f.index + 1) + " · " : "") + f.name
              : "Automatic";
            return (
              <div
                key={i.id}
                className={"row" + (active === i.id ? " highlighted" : "")}
                onMouseEnter={() => point(i.id)}
                onMouseLeave={() => point("")}
                onFocus={() => {
                  point("");
                  focus(i.id);
                }}
                onBlur={() => focus("")}
              >
                <Icon item={i} />
                <div className="detail">
                  <b>{i.label}</b>
                  <small>{kinds[i.kind][0]}</small>
                  <Reference item={i} />
                </div>
                {f ? (
                  <button
                    type="button"
                    className="where"
                    aria-label={i.label + " · " + where + " · Highlight in layout"}
                    aria-pressed={pinned === i.id}
                    title="Highlight in layout"
                    onClick={() => {
                      if (layout.current) layout.current.open = true;
                      pin(pinned === i.id ? "" : i.id);
                    }}
                  >
                    <span aria-hidden className="tile">
                      <i style={f.style} />
                    </span>
                    {where}
                  </button>
                ) : editable ? (
                  <button
                    className="where"
                    disabled={busy}
                    onClick={() => {
                      if (layout.current) layout.current.open = true;
                      const next = [...coordinates];
                      next[n] = [0, 0.2, 0.2, 0.6, 0.6];
                      pin(i.id);
                      commit(coordinates, next, revision);
                    }}
                  >
                    Place window
                  </button>
                ) : (
                  <small className="where">Automatic</small>
                )}
              </div>
            );
          })}
        </div>
      </section>
      <details ref={layout} open className="layout">
        <summary>Window layout</summary>
        {keys.length > 1 && (
          <select
            aria-label="Display arrangement"
            value={display}
            onChange={(e) => select(e.target.value)}
          >
            {keys.map((k, n) => (
              <option key={k} value={k}>
                Layout {n + 1} · {arrangement(k)}
              </option>
            ))}
          </select>
        )}
        {mapped ? (
          <Screens
            items={items}
            frames={frames}
            display={display}
            active={active}
            onHover={point}
            editor={editable ? handle : undefined}
          />
        ) : (
          <div className="automatic">
            <PanelsTopLeft size={18} />
            <b>Automatic placement</b>
            <small>
              {editable
                ? "Choose Place window to set a starting frame."
                : "Resume this profile, arrange the linked windows, then choose Capture layout."}
            </small>
          </div>
        )}
        {editable && mapped > 0 && (
          <small className="layout-help" role="status">
            {busy
              ? "Saving…"
              : activeFrame && activeDisplay
                ? Math.round(activeFrame.coordinates[3] * activeDisplay.width) +
                  " × " +
                  Math.round(activeFrame.coordinates[4] * activeDisplay.height) +
                  " · Shift resizes one window"
                : "Drag an edge to resize. Hold Shift to resize one window."}
          </small>
        )}
        {!editable && mapped > 0 && mapped < items.length && (
          <small>Windows with automatic placement have no saved position.</small>
        )}
      </details>
    </div>
  );
}
