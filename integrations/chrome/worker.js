import { list, change, safe } from "./groups.js";
const host = "local.profile.tabs";
let port,
  client,
  poll,
  refresh,
  connecting = false;
const removed = new Map();
let queue = Promise.resolve();
function serial(task) {
  queue = queue.then(task).catch(() => {});
}
function send(type, data = {}) {
  try {
    port?.postMessage({ ...data, type, client });
  } catch {}
}
async function publish() {
  const groups = [];
  for (const g of await chrome.tabGroups.query({})) {
    if (!g.title?.trim() || g.title.length > 64) continue;
    const urls = list(await chrome.tabs.query({ groupId: g.id }));
    if (urls && groups.length < 100) {
      const entry = { name: g.title, urls };
      if (new TextEncoder().encode(JSON.stringify([...groups, entry])).length < 840000)
        groups.push(entry);
    }
  }
  send("groups", { groups });
}
function geometry(win) {
  if (!win || win.incognito || win.state !== "normal") return null;
  const values = [win.left, win.top, win.width, win.height];
  return values.every(Number.isInteger) && win.width >= 80 && win.height >= 50 ? values : null;
}
async function recordFrame(item, link, window) {
  const frame = geometry(window);
  send("frame", { item, name: link.name, frame });
  return frame;
}
async function sync() {
  const { links = {} } = await chrome.storage.session.get("links");
  for (const [item, l] of Object.entries(links)) {
    const win = await chrome.windows.get(l.window, { populate: true }).catch(() => null);
    if (!win || win.incognito) {
      send("frame", { item, name: l.name, frame: null });
      delete links[item];
      continue;
    }
    if (l.tracking === "window" || win.tabs.some((t) => t.groupId === l.group))
      await recordFrame(item, l, win);
    const state = change(l, win.tabs, removed.get(l.window));
    if (!state) continue;
    const selected = win.tabs.filter((t) => l.tracking === "window" || t.groupId === l.group);
    l.ids = selected.map((t) => t.id);
    if (JSON.stringify(l.urls) !== JSON.stringify(state.urls)) {
      send("snapshot", { item, name: l.name, ...state });
      l.urls = state.urls;
      if (state.empty) delete links[item];
    }
  }
  removed.clear();
  await chrome.storage.session.set({ links });
}
async function launch({ item, name, urls, tracking, bounds, fresh }) {
  if (!Array.isArray(urls) || urls.length < 1 || urls.length > 100 || !urls.every(safe)) return false;
  const { links = {} } = await chrome.storage.session.get("links");
  const old = links[item];
  if (!fresh && old && old.name === name) {
    const w = await chrome.windows.get(old.window, { populate: true }).catch(() => null);
    if (w && !w.incognito) {
      const selected = w.tabs.filter((t) => tracking === "window" || t.groupId === old.group);
      if (selected.length) {
        old.tracking = tracking;
        await chrome.storage.session.set({ links });
        await recordFrame(item, old, w);
        return !!list(selected);
      }
      // A missing group must never commandeer the remaining tabs in this window.
      delete links[item];
    }
  }
  // A group title by itself is insufficient evidence. Do not move tabs from unrelated windows.
  let matches = [];
  if (!fresh && tracking !== "fixed") {
    for (const g of await chrome.tabGroups.query({ title: name })) {
      const ts = await chrome.tabs.query({ windowId: g.windowId });
      if (
        ts.every((t) => t.groupId === g.id) &&
        JSON.stringify(list(ts)) === JSON.stringify(urls) &&
        !Object.values(links).some((l) => l.window === g.windowId)
      )
        matches.push({ g, ts });
    }
  }
  let tabs, group, windowId;
  if (matches.length === 1) {
    const { g, ts } = matches[0];
    group = g.id;
    windowId = g.windowId;
    tabs = ts;
  } else {
    const w = await chrome.windows.create({
      url: urls,
      type: "normal",
      incognito: false,
      ...(bounds || {}),
    });
    if (!w?.id || w.incognito) return false;
    windowId = w.id;
    tabs = w.tabs || (await chrome.tabs.query({ windowId }));
    if (tabs.length !== urls.length) return false;
    group = await chrome.tabs.group({ tabIds: tabs.map((t) => t.id) });
    await chrome.tabGroups.update(group, { title: name });
  }
  links[item] = { name, window: windowId, group, tracking, ids: tabs.map((t) => t.id), urls };
  await chrome.storage.session.set({ links });
  await recordFrame(item, links[item], await chrome.windows.get(windowId));
  return true;
}
async function connect() {
  if (port || connecting) return;
  connecting = true;
  try {
    client = (await chrome.storage.local.get("client")).client || crypto.randomUUID();
    await chrome.storage.local.set({ client });
    const current = chrome.runtime.connectNative(host);
    port = current;
    current.onDisconnect.addListener(() => {
      void chrome.runtime.lastError;
      clearInterval(poll);
      port = null;
    });
    current.onMessage.addListener((msg) => {
      if (msg.list) serial(publish);
      if (msg.job)
        serial(async () => {
          let ok = false;
          try {
            ok = await launch(msg.body);
          } finally {
            send("done", { job: msg.job, ok });
          }
        });
    });
    send("poll");
    let ticks = 0;
    poll = setInterval(() => {
      send("poll");
      if (++ticks % 6 === 0) serial(sync);
    }, 1400);
    serial(sync);
  } finally {
    connecting = false;
  }
}
function changed() {
  clearTimeout(refresh);
  refresh = setTimeout(() => {
    if (port) serial(sync);
  }, 950);
}
for (const e of [
  chrome.tabs.onUpdated,
  chrome.tabs.onCreated,
  chrome.tabs.onMoved,
  chrome.tabs.onDetached,
  chrome.tabs.onAttached,
  chrome.tabGroups.onUpdated,
  chrome.tabGroups.onRemoved,
])
  e.addListener(changed);
chrome.tabs.onRemoved.addListener((id, info) => {
  if (!info.isWindowClosing) removed.set(info.windowId, [...(removed.get(info.windowId) || []), id]);
  changed();
});
chrome.windows.onRemoved.addListener(changed);
chrome.windows.onBoundsChanged?.addListener(changed);
chrome.alarms.onAlarm.addListener(() => void connect());
chrome.alarms.create("connect", { periodInMinutes: 1 });
void connect();
