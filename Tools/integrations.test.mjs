import test from "node:test";
import assert from "node:assert/strict";
import { list, change, safe } from "../integrations/chrome/groups.js";
import vm from "node:vm";
import { readFileSync } from "node:fs";
const tabs = Array.from({ length: 6 }, (_, i) => ({
  url: "https://example.org/" + i,
  index: i,
  groupId: 3,
  id: i + 1,
}));
const link = { tracking: "group", group: 3, ids: tabs.map((t) => t.id) };
test("Chrome filters unsafe or incomplete sets without dropping duplicate tabs", () => {
  assert.equal(list([tabs[0], { ...tabs[1], incognito: true }]), null);
  for (const s of [
    "javascript:alert(1)",
    "https://me:pass@example.org",
    "file:///etc",
    "chrome://settings",
  ])
    assert.equal(safe(s), false);
  assert.deepEqual(list([tabs[1], tabs[0], tabs[1]]), [tabs[0].url, tabs[1].url, tabs[1].url]);
});
test("Six tabs restore in order and four survive two removals", () => {
  assert.equal(change(link, tabs).urls.length, 6);
  assert.deepEqual(
    change(link, tabs.slice(2), [1, 2]).urls,
    tabs.slice(2).map((t) => t.url),
  );
  assert.equal(change(link, [], link.ids), null);
  const extra = { ...tabs[0], groupId: -1, id: 7 };
  assert.equal(change(link, [extra], link.ids), null);
  assert.deepEqual(change({ ...link, ids: [6] }, [extra], [6]), { urls: [], empty: true });
  assert.equal(change({ ...link, tracking: "window" }, [...tabs, extra]).urls.length, 7);
  assert.equal(change({ ...link, tracking: "fixed" }, tabs), null);
});
test("A dedicated window reopens once and the next request cannot duplicate it", async () => {
  let count = 0,
    send,
    session = {},
    created;
  const port = {
    onDisconnect: { addListener() {} },
    onMessage: {
      addListener(f) {
        send = f;
      },
    },
    postMessage() {},
  };
  const noop = { addListener() {} };
  const chrome = {
    runtime: { connectNative: () => port },
    alarms: { onAlarm: noop, create() {} },
    storage: {
      session: {
        async get() {
          return session;
        },
        async set(s) {
          session = s;
        },
      },
      local: {
        async get() {
          return { client: "test" };
        },
        async set() {},
      },
    },
    windows: {
      onRemoved: noop,
      async create(o) {
        count++;
        created = o;
        return { id: 23, tabs };
      },
      async get() {
        return { id: 23, tabs };
      },
    },
    tabs: new Proxy(
      {
        async group() {
          return 3;
        },
      },
      { get: (o, k) => o[k] || noop },
    ),
    tabGroups: {
      onUpdated: noop,
      onRemoved: noop,
      async query() {
        return [];
      },
      async update() {},
    },
  };
  const raw = readFileSync(new URL("../integrations/chrome/worker.js", import.meta.url), "utf8");
  vm.runInNewContext(raw.replace(/^import[^\n]+/, ""), { chrome, list, safe, change, setInterval() {} });
  const tick = () => new Promise((r) => setImmediate(r));
  await tick();
  const body = {
    item: "profile1",
    name: "CS",
    tracking: "group",
    urls: list(tabs),
    bounds: { left: 400, width: 700 },
  };
  send({ job: 1, body });
  await tick();
  send({ job: 2, body });
  await tick();
  assert.equal(count, 1);
  assert.equal(created.left, 400);
  assert.equal(created.url.length, 6);
  assert.equal(session.links.profile1.tracking, "group");
  send({ job: 3, body: { ...body, fresh: true } });
  await tick();
  assert.equal(count, 2, "A newly created Space needs its own Chrome window");
  send({ job: 4, body });
  await tick();
  assert.equal(count, 2);
});
test("Obsidian layout export strips plugin controls, note bodies and traversal paths", () => {
  const module = {};
  const raw = readFileSync(new URL("../integrations/obsidian/main.js", import.meta.url), "utf8");
  vm.runInNewContext(raw, { module, require: () => ({ Plugin: class {}, Modal: class {} }) });
  const { clean, leaves } = module.exports;
  const note = (file) => ({
    type: "leaf",
    state: { type: "markdown", state: { file, body: "private" } },
  });
  const root = clean({
    type: "split",
    direction: "vertical",
    children: [
      { type: "tabs", children: [note("A.md"), note("../bad.md"), note("B.md")] },
      { type: "leaf", state: { type: "terminal" } },
    ],
  });
  assert.equal(root.direction, "vertical");
  assert.equal(leaves(root).length, 2);
  assert.equal(JSON.stringify(root).includes("private"), false);
  assert.equal(leaves(root)[1].state.state.file, "B.md");
});

test("Isolated Obsidian restore keeps other windows intact and notes-only keeps the full snapshot", async () => {
  const module = {};
  class TFile {}
  const raw = readFileSync(new URL("../integrations/obsidian/main.js", import.meta.url), "utf8");
  vm.runInNewContext(raw, {
    module,
    require: () => ({ Plugin: class {}, Modal: class {}, TFile, Notice: class {} }),
    setTimeout: () => 0,
  });
  const plugin = new module.exports();
  const personal = { title: "Personal" };
  const created = [];
  const directions = [];
  const leaf = (doc) => {
    const entry = {
      containerEl: { ownerDocument: doc },
      parent: { doc },
      getContainer: () => ({ id: "work" }),
      async setViewState(state) {
        this.file = state.state.file;
      },
    };
    created.push(entry);
    return entry;
  };
  const file = (id) => ({
    type: "leaf",
    id,
    state: { type: "markdown", state: { file: id + ".md" } },
  });
  const root = {
    type: "split",
    direction: "vertical",
    children: [
      { type: "tabs", currentTab: 1, children: [file("A"), file("B")] },
      { type: "tabs", currentTab: 0, children: [file("C")] },
    ],
  };
  let active;
  const workspace = {
    containerEl: { ownerDocument: personal },
    openPopoutLeaf: () => leaf({ title: "Study", defaultView: { closed: false } }),
    createLeafInParent: (parent) => leaf(parent.doc),
    createLeafBySplit: (anchor, direction) => {
      directions.push(direction);
      return leaf(anchor.containerEl.ownerDocument);
    },
    setActiveLeaf: (next) => {
      active = next;
    },
    getLayout: () => ({
      active: "B",
      floating: {
        children: [
          { type: "window", id: "personal", children: [file("Private")] },
          { type: "window", id: "work", children: [root] },
        ],
      },
    }),
  };
  plugin.app = { workspace, vault: { getAbstractFileByPath: () => new TFile() } };
  plugin.bound = new Map();
  plugin.pending = new Set();
  plugin.records = {};
  plugin.writes = Promise.resolve();
  let count = 0;
  plugin.saveData = async () => {
    count++;
  };
  const request = { item: "study", name: "Study" };
  const plan = { root, active: "B" };
  await plugin.resume(request, plan, false);
  await plugin.writes;
  assert.equal(active.file, "B.md");
  assert.deepEqual(directions, ["vertical"]);
  assert.equal(created.length, 3);
  assert.equal(new Set(created.map((x) => x.containerEl.ownerDocument)).size, 1);
  assert.equal(
    created.some((x) => x.containerEl.ownerDocument === personal),
    false,
  );
  assert.equal(JSON.stringify(plugin.records).includes("Private"), false);
  const saved = JSON.stringify(plugin.records);
  assert.equal(count, 1);
  active.containerEl.ownerDocument.defaultView.closed = true;
  await plugin.resume(request, plan, true);
  assert.equal(JSON.stringify(plugin.records), saved);
  assert.deepEqual(
    created.slice(-3).map((x) => x.file),
    ["A.md", "B.md", "C.md"],
  );
  assert.equal(personal.title, "Personal");
  assert.equal(directions.length, 1);
});
