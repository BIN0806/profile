const { Plugin, Modal, Notice, TFile } = require("obsidian");

// Retain only the Markdown layout. Never replay arbitrary saved plugin view states.
function clean(node, depth = 0) {
  if (!node || depth > 16) return null;
  if (node.type === "leaf") {
    const state = node.state?.state;
    const file = state?.file;
    if (
      node.state?.type !== "markdown" ||
      typeof file !== "string" ||
      !file.toLowerCase().endsWith(".md") ||
      file.startsWith("/") ||
      file.split("/").includes("..")
    )
      return null;
    return {
      type: "leaf",
      id: node.id,
      state: {
        type: "markdown",
        state: {
          file,
          mode: state.mode === "preview" ? "preview" : "source",
          source: state.source === true,
        },
      },
    };
  }
  if (!["split", "tabs", "window"].includes(node.type) || !Array.isArray(node.children)) return null;
  const children = node.children.map((n) => clean(n, depth + 1)).filter(Boolean);
  if (!children.length) return null;
  return {
    type: node.type === "tabs" ? "tabs" : "split",
    children,
    direction: node.direction === "vertical" ? "vertical" : "horizontal",
    dimension: Number.isFinite(node.dimension) ? node.dimension : undefined,
    currentTab: Math.min(Math.max(0, node.currentTab || 0), children.length - 1),
  };
}
function leaves(node) {
  return node?.type === "leaf" ? [node] : node?.children?.flatMap(leaves) || [];
}

// A floating layout can omit dimensions even after the panes have been resized.
// Measure the visible containers in this pop-out only, never the vault's main window.
function measure(root, doc, workspace) {
  if (!workspace.iterateAllLeaves || !doc.defaultView) return;
  const tabs = new Map();
  workspace.iterateAllLeaves((leaf) => {
    if (
      leaf.containerEl.ownerDocument === doc &&
      leaf.id &&
      leaf.parent?.containerEl?.ownerDocument === doc
    )
      tabs.set(leaf.id, leaf.parent.containerEl);
  });
  function visit(node) {
    if (node.type === "leaf") return tabs.get(node.id);
    const parts = node.children.map(visit);
    if (node.type === "tabs") return parts.find(Boolean);
    if (parts.length === 1) return parts[0];
    const parent = parts[0]?.parentElement;
    if (!parent || parts.some((el) => el?.parentElement !== parent)) return;
    const sizes = parts.map(
      (el) => el.getBoundingClientRect()[node.direction === "vertical" ? "width" : "height"],
    );
    if (sizes.every((n) => Number.isFinite(n) && n > 0)) {
      const total = sizes.reduce((a, b) => a + b, 0);
      node.children.forEach((child, i) => {
        child.dimension = Math.round((sizes[i] * 10000) / total) / 100;
      });
    }
    return parent;
  }
  visit(root);
}
class Restore extends Modal {
  constructor(plugin, request, plan, saved) {
    super(plugin.app);
    this.request = request;
    this.plan = plan;
    this.saved = saved;
    this.plugin = plugin;
  }
  onOpen() {
    const { contentEl: el, plan } = this;
    el.createEl("h2", { text: "Open " + this.request.name + " in a new window?" });
    el.createEl("p", {
      text: "Only Markdown tabs will open. Other vault windows and sidebars will stay in place.",
    });
    const ul = el.createEl("ul");
    for (const n of leaves(plan.root)) ul.createEl("li", { text: n.state.state.file });
    const open = (label, chosen, flat = false) => {
      el.createEl("button", { text: label }).onclick = () => {
        this.close();
        this.plugin
          .resume(this.request, chosen, flat)
          .catch(() => new Notice("Restore stopped. Check the new window and note paths."));
      };
    };
    open(this.saved ? "Resume latest" : "Open layout", plan);
    if (this.saved) open("Open saved layout", this.saved);
    open("Notes only", plan, true);
    el.createEl("button", { text: "Cancel" }).onclick = () => this.close();
  }
  onClose() {
    this.contentEl.empty();
  }
}
class ProfileWorkspace extends Plugin {
  async onload() {
    this.records = (await this.loadData())?.records || {};
    this.bound = new Map();
    this.pending = new Set();
    this.writes = Promise.resolve();
    this.registerObsidianProtocolHandler("profile-workspace", (p) => {
      this.prepare(p).catch(() => new Notice("Check the vault and the saved workspace name."));
    });
    const w = this.app.workspace;
    const changed = () => {
      clearTimeout(this.timer);
      this.timer = setTimeout(() => this.capture(), 1200);
    };
    for (const event of ["layout-change", "active-leaf-change", "file-open", "resize"])
      this.registerEvent(w.on(event, changed));
    this.register(() => clearTimeout(this.timer));
  }
  async prepare(p) {
    if (
      p.vault !== this.app.vault.getName() ||
      !p.name ||
      !/^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/i.test(p.item)
    )
      throw Error();
    const vault = this.app.vault;
    const workspaces = JSON.parse(
      await vault.adapter.read(vault.configDir + "/workspaces.json"),
    ).workspaces;
    if (!Object.hasOwn(workspaces, p.name)) throw Error();
    const w = workspaces[p.name];
    const saved = { root: clean(w.main), active: w.active };
    if (!saved.root || leaves(saved.root).length > 100) throw Error();
    const latest = this.records[p.item];
    const prior = latest?.name === p.name ? clean(latest.root) : null;
    new Restore(
      this,
      p,
      prior ? { root: prior, active: latest.active } : saved,
      prior ? saved : null,
    ).open();
  }
  async resume(p, plan, flat) {
    if (this.pending.has(p.item)) return;
    this.pending.add(p.item);
    try {
      const w = this.app.workspace;
      const existing = this.bound.get(p.item);
      if (existing && !existing.doc.defaultView?.closed && existing.name === p.name) {
        existing.doc.defaultView?.focus();
        new Notice("The linked window is already open. It was left unchanged.");
        return;
      }
      const tabs = leaves(plan.root);
      if (
        !tabs.length ||
        tabs.length > 100 ||
        !tabs.every((t) => this.app.vault.getAbstractFileByPath(t.state.state.file) instanceof TFile)
      )
        throw Error();
      const first = w.openPopoutLeaf();
      // Electron creates the leaf in the main document and adopts it once the
      // pop-out is ready. Never write a note to a leaf still in the main window.
      for (let i = 0; i < 100 && first.containerEl.ownerDocument === w.containerEl.ownerDocument; i++) {
        await new Promise((resolve) => setTimeout(resolve, 50));
      }
      const doc = first.containerEl.ownerDocument;
      if (doc === w.containerEl.ownerDocument) throw Error();
      const check = (leaf) => {
        if (leaf?.containerEl?.ownerDocument !== doc) throw Error();
        return leaf;
      };
      let focus;
      const populate = async (node, anchor) => {
        check(anchor);
        if (node.type === "leaf") {
          await anchor.setViewState(node.state);
          if (node.id === plan.active) focus = anchor;
          return;
        }
        const split = node.type === "split";
        const slots = [anchor];
        for (let i = 1; i < node.children.length; i++) {
          check(anchor);
          const next = split
            ? w.createLeafBySplit(check(slots[i - 1]), node.direction, false)
            : w.createLeafInParent(anchor.parent, -1);
          for (let retry = 0; retry < 40 && next.containerEl.ownerDocument !== doc; retry++)
            await new Promise((resolve) => setTimeout(resolve, 25));
          slots.push(check(next));
        }
        for (const [i, child] of node.children.entries()) {
          await populate(child, slots[i]);
          if (
            split &&
            child.dimension > 0 &&
            child.dimension <= 100 &&
            slots[i].parent?.containerEl?.ownerDocument === doc
          ) {
            slots[i].parent.containerEl.style.flexGrow = String(child.dimension);
          }
        }
        if (!split) w.setActiveLeaf(check(slots[node.currentTab || 0]), { focus: false });
      };
      await populate(flat ? { type: "tabs", children: tabs } : plan.root, first);
      w.setActiveLeaf(check(focus || first), { focus: true });
      // Give the native helper an explicit, short-lived acknowledgement for this pop-out.
      const marker = " [Profile " + p.item + "]";
      const announce = (remaining) => {
        if (!doc.defaultView || doc.defaultView.closed) return;
        if (!remaining) {
          if (doc.title.endsWith(marker)) doc.title = doc.title.slice(0, -marker.length);
          return;
        }
        if (!doc.title.endsWith(marker)) doc.title += marker;
        setTimeout(() => announce(remaining - 1), 250);
      };
      announce(18);
      if (!flat) {
        this.bound.set(p.item, { name: p.name, doc, id: first.getContainer()?.id });
        this.capture();
      }
    } finally {
      this.pending.delete(p.item);
    }
  }
  capture() {
    if (!this.bound.size) return;
    const layout = this.app.workspace.getLayout();
    let changed = false;
    for (const [item, ref] of this.bound) {
      if (!ref.doc.defaultView || ref.doc.defaultView.closed) {
        this.bound.delete(item);
        continue;
      }
      if (!ref.id) continue;
      const window = layout.floating?.children?.find((n) => n.id === ref.id);
      const root = clean(window);
      const notes = leaves(root);
      if (!notes.length || notes.length > 100) continue;
      measure(root, ref.doc, this.app.workspace);
      const active = notes.some((n) => n.id === layout.active)
        ? layout.active
        : this.records[item]?.active;
      const record = { name: ref.name, root, active };
      if (JSON.stringify(record) !== JSON.stringify(this.records[item])) {
        this.records[item] = record;
        changed = true;
      }
    }
    if (changed)
      this.writes = this.writes
        .then(() => this.saveData({ records: this.records }))
        .catch(() => new Notice("Profile could not save this layout."));
  }
}
module.exports = ProfileWorkspace;
module.exports.clean = clean;
module.exports.leaves = leaves;
