// Runs before the app paints. Keep appearance local and separate from profile exports.
(() => {
  const root = document.documentElement;
  const system = matchMedia("(prefers-color-scheme: dark)");
  const key = "profile.appearance";
  function apply(value) {
    const mode = value === "dark" || value === "light" ? value : "system";
    root.dataset.appearance = mode;
    root.dataset.theme = mode === "system" ? (system.matches ? "dark" : "light") : mode;
    root.style.colorScheme = root.dataset.theme;
  }
  try {
    apply(localStorage.getItem(key));
  } catch {
    apply("system");
  }
  system.addEventListener("change", () => apply(root.dataset.appearance));
  window.addEventListener("profile-appearance", ({ detail }) => {
    apply(detail);
    try {
      localStorage.setItem(key, root.dataset.appearance);
    } catch {
      // A WebView with storage disabled can still change appearance until it closes.
    }
  });
})();
