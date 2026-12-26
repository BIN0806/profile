// Appended solely to the disposable copy by obsidian_lab.py.
const originalLoad = ProfileWorkspace.prototype.onload;
ProfileWorkspace.prototype.onload = async function () {
  const adapter = this.app.vault.adapter;
  if (adapter.getBasePath() !== VAULT_HERE) return;
  await adapter.write("started.json", "{}");
  await originalLoad.call(this);
  this.app.workspace.onLayoutReady(async () => {
    const observed = {};
    try {
      const w = this.app.workspace;
      const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
      await pause(900);
      const unchanged = () => {
        const { main, left, right } = w.getLayout();
        return JSON.stringify([main, left, right]);
      };
      const personal = unchanged();
      const request = {
        name: "Course",
        item: "11111111-1111-4111-8111-111111111111",
        vault: this.app.vault.getName(),
      };
      const file = JSON.parse(await adapter.read(".obsidian/workspaces.json"));
      const saved = file.workspaces.Course;
      const previous = this.records[request.item];
      observed.stage = previous ? "resume" : "saved";
      const plan = previous
        ? { root: clean(previous.root), active: previous.active }
        : { root: clean(saved.main), active: saved.active };
      observed.prepared = leaves(plan.root).length === 3;
      await this.resume(request, plan, false);
      await pause(1400);
      this.capture();
      await this.writes;
      const ref = this.bound.get(request.item);
      const names = [];
      let first;
      w.iterateAllLeaves((leaf) => {
        if (leaf.containerEl.ownerDocument === ref.doc) {
          const title = leaf.getViewState()?.state?.file;
          names.push(title);
          if (title === "A.md") first = leaf;
        }
      });
      const now = w.getLayout();
      observed.windowCount = now.floating?.children?.length || 0;
      observed.allTabs = names.join(",") === "A.md,B.md,C.md";
      observed.originalUnchanged = unchanged() === personal;
      observed.metadata = leaves(this.records[request.item]?.root).length;
      observed.focus = w.activeLeaf?.getViewState()?.state?.file === (previous ? "A.md" : "B.md");
      const widths = Array.from(
        ref.doc.querySelectorAll(".workspace-tabs"),
        (el) => el.getBoundingClientRect().width,
      );
      observed.percent = Math.round((100 * widths[0]) / (widths[0] + widths[1]));
      observed.title = ref.doc.title.includes("[Profile " + request.item + "]");
      observed.split =
        !!ref.doc.querySelector(".workspace-split.mod-vertical") &&
        ref.doc.querySelectorAll(".workspace-tabs").length === 2;
      await this.resume(request, plan, false);
      observed.reused = w.getLayout().floating?.children?.length === 1;
      await pause(5400);
      observed.cleared = !ref.doc.title.includes("[Profile " + request.item + "]");
      if (!previous && first) {
        w.setActiveLeaf(first, { focus: true });
        await pause(1700);
        await this.writes;
      }
      observed.passed = !!(
        observed.prepared &&
        observed.windowCount === 1 &&
        observed.allTabs &&
        observed.originalUnchanged &&
        observed.metadata === 3 &&
        observed.focus &&
        observed.title &&
        observed.cleared &&
        observed.reused &&
        observed.split &&
        Math.abs(observed.percent - 60) <= 3
      );
    } catch (e) {
      observed.failure = e.name;
      observed.step = String(e.stack || "")
        .split("\n")
        .slice(1, 4)
        .join("")
        .replace(/(\/.*\/)/g, "");
      observed.leaves = [];
      const ws = this.app.workspace;
      ws.iterateAllLeaves((leaf) => {
        const el = leaf.containerEl;
        observed.leaves.push({
          attached: el.isConnected,
          main: el.ownerDocument === ws.containerEl.ownerDocument,
          popout: leaf.getContainer() !== ws.rootSplit,
          view: leaf.getViewState().type,
        });
      });
    }
    await adapter.write("observed.json", JSON.stringify(observed));
  });
};
