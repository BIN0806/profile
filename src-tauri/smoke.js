(async () => {
  let step = "startup";
  const trace = (step) => window.__TAURI_INTERNALS__.invoke("trace_step", { step });
  await trace("start");
  const wait = async (condition) => {
    for (let t = 0; t < 90; t++) {
      if (condition()) return;
      await new Promise((r) => setTimeout(r, 50));
    }
    throw new Error(step);
  };
  const button = (name) =>
    [...document.querySelectorAll("button")].find(
      (b) => b.innerText.trim() === name && !b.disabled,
    );
  const click = async (name) => {
    step = name;
    await trace(name);
    await wait(() => button(name));
    button(name).click();
    await new Promise((r) => setTimeout(r, 70));
  };
  const field = (el, value) => {
    const input = el.tagName === "INPUT";
    Object.getOwnPropertyDescriptor(
      input ? HTMLInputElement.prototype : HTMLSelectElement.prototype,
      "value",
    ).set.call(el, value);
    el.dispatchEvent(new Event(input ? "input" : "change", { bubbles: true }));
  };
  const finish = (success) => window.__TAURI_INTERNALS__.invoke("finish_smoke", { step, success });
  try {
    await wait(() => button("Use template") || button("Preview launch"));
    step = "beta label";
    if (
      !/^Profile Beta 0\.\d+$/.test(document.title) ||
      document.querySelector("footer")?.textContent.trim() !== "Stored locally"
    )
      throw Error(step);
    const appearance = document.querySelector("details.appearance");
    if (appearance.open) throw Error("Appearance should start collapsed");
    appearance.querySelector("summary").click();
    if (!appearance.open) throw Error("Appearance should expand");
    appearance.querySelector("summary").click();
    step = "appearance and keyboard import";
    const root = document.documentElement;
    const selected = document.querySelector(".appearance input:checked")?.value;
    const theme =
      selected === "system"
        ? matchMedia("(prefers-color-scheme: dark)").matches
          ? "dark"
          : "light"
        : selected;
    if (!selected || root.dataset.theme !== theme || !button("Import profile")) throw Error(step);
    for (const mode of ["dark", "light", "system", selected]) {
      await window.__TAURI_INTERNALS__.invoke("appearance", { mode });
    }
    if (button("Preview launch")) {
      step = "reopen from disk";
      await wait(
        () =>
          document.querySelector("main h1").textContent === "Study" &&
          document.querySelectorAll(".row").length === 3 &&
          document.querySelector(".row .where").innerText === "Upper left",
      );
    } else {
      step = "general template preview";
      const sample = document.querySelector(".sample");
      if (
        sample?.querySelector("h2")?.textContent !== "Template" ||
        sample.querySelectorAll(".screen b")[1]?.textContent !== "Chatbots" ||
        sample.querySelector("small")?.textContent !==
          "Web browser and AI chatbot on the left, note-taking software on the right."
      )
        throw Error(step);
      await click("Use template");
      if (!button("Import tabs JSON")) throw Error("Missing tab import");
      step = "three windows";
      const cards = [...document.querySelectorAll("form fieldset")];
      if (cards[1].querySelector("input").value !== "Chatbots") throw Error(step);
      field(
        cards[1].querySelectorAll("input")[1],
        "codex://threads/11111111-1111-4111-8111-111111111111",
      );
      field(cards[2].querySelectorAll("input")[1], "School/Notes.md");
      await click("Save setup");
      step = "resize shared edge";
      await wait(() => document.querySelector(".screen .edge.right"));
      document
        .querySelector(".screen .edge.right")
        .dispatchEvent(new KeyboardEvent("keydown", { bubbles: true, key: "ArrowRight" }));
      await wait(
        () =>
          document.querySelector(".row .where")?.innerText === "Custom" &&
          !!button("Update session"),
      );
      const [resized] = await window.__TAURI_INTERNALS__.invoke("profiles");
      const [top, bottom, side] = resized.current.items.map(
        (item) => Object.values(item.frames)[0],
      );
      if (
        top[3] <= 0.5 ||
        top[3] !== bottom[3] ||
        top[3] !== side[1] ||
        Object.keys(resized.setup.items[0].frames).length
      )
        throw Error(step);
      await click("Update session");
      field(document.querySelectorAll("form fieldset select")[1], "full");
      await click("Save session");
      step = "changed session";
      await wait(() => document.querySelector(".row .where")?.innerText === "Full area");
      await click("Saved setup");
      step = "unchanged setup";
      await wait(() => document.querySelector(".row .where")?.innerText === "Upper left");
      await click("History");
      field(document.querySelector(".field select"), "1");
      await click("Restore this session");
      if (!document.querySelector("dialog.confirm[open]")) throw Error("Missing confirmation");
      await click("Confirm restore");
      await click("Preview launch");
      step = "initial preview";
      await wait(() => document.body.innerText.includes("Request a new window"));
      field(document.querySelector(".field select"), "active");
      step = "active protection";
      await wait(() => document.body.innerText.includes("Protect running conversation"));
      await click("Done");
      step = "real controls";
      await wait(() => button("Resume") && button("Permissions"));
      const api = window.__TAURI_INTERNALS__.invoke;
      const [profile] = await api("profiles");
      const id = profile.setup.id;
      const raw = await api("export_setup", { id });
      if ((await api("read_setup", { raw })).id === id) throw Error(step);
      const chat = profile.current.items.find((x) => x.kind === "codex");
      await trace("launch protection");
      const result = await api("perform", {
        id,
        action: "launch",
        only: chat.id,
        here: true,
        approved: false,
      });
      if (result.rows?.[0]?.state !== "protected") throw Error(step);
      const layout = document.querySelector("details.layout");
      if (!layout?.open) throw Error("Missing initial preview");
      await wait(() => document.querySelectorAll(".screen span").length === 3);
      step = "linked preview";
      const placement = document.querySelector(".row .where");
      placement.click();
      await wait(
        () =>
          placement.getAttribute("aria-pressed") === "true" &&
          document.querySelector(".screen span.lit")?.title === "Course tabs",
      );
      step = "save, update, restore and preview";
    }
    await finish(true);
  } catch (err) {
    await finish(false);
  }
})();
