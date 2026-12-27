import test from "node:test";
import assert from "node:assert/strict";
import vm from "node:vm";
import { readFileSync } from "node:fs";

const script = readFileSync(new URL("../public/appearance.js", import.meta.url), "utf8");

function open(storage, dark = false) {
  const root = { dataset: {}, style: {} };
  const events = new EventTarget();
  const system = Object.assign(new EventTarget(), { matches: dark });
  vm.runInNewContext(script, {
    window: events,
    document: { documentElement: root },
    localStorage: storage,
    matchMedia: () => system,
  });
  return {
    root,
    select(detail) {
      events.dispatchEvent(Object.assign(new Event("profile-appearance"), { detail }));
    },
    changeOS(matches) {
      system.matches = matches;
      system.dispatchEvent(new Event("change"));
    },
  };
}

test("Appearance follows system changes until an explicit preference survives reopening", () => {
  const settings = new Map();
  const storage = {
    getItem: (key) => settings.get(key),
    setItem: (key, value) => settings.set(key, value),
  };
  const app = open(storage);
  assert.equal(app.root.dataset.appearance, "system");
  app.changeOS(true);
  assert.equal(app.root.dataset.theme, "dark");
  app.select("light");
  app.changeOS(false);
  app.changeOS(true);
  assert.equal(app.root.dataset.theme, "light");
  assert.equal(open(storage, true).root.style.colorScheme, "light");
  app.select("dark");
  const reopened = open(storage);
  assert.equal(reopened.root.dataset.theme, "dark");
  reopened.select("system");
  assert.equal(reopened.root.dataset.theme, "light");
});

test("Invalid or unavailable storage leaves the controls usable", () => {
  const fail = () => {
    throw new Error("No storage");
  };
  assert.equal(open({ getItem: () => "other" }, true).root.dataset.theme, "dark");
  const app = open({ getItem: fail, setItem: fail });
  app.select("dark");
  assert.equal(app.root.dataset.theme, "dark");
});
