// Work only with complete, public web URLs. Preserve order and duplicate tabs.
export function safe(url) {
  try {
    const u = new URL(url);
    return (
      typeof url === "string" &&
      url.length <= 4096 &&
      ["http:", "https:"].includes(u.protocol) &&
      !u.username &&
      !u.password
    );
  } catch {
    return false;
  }
}
export function list(tabs) {
  if (!tabs.length || tabs.length > 100 || tabs.some((t) => t.incognito || !safe(t.pendingUrl || t.url)))
    return null;
  return [...tabs].sort((a, b) => a.index - b.index).map((t) => t.pendingUrl || t.url);
}
export function change(link, tabs, removed = []) {
  if (link.tracking === "fixed" || !tabs.length) return null;
  const selected = link.tracking === "window" ? tabs : tabs.filter((t) => t.groupId === link.group);
  const urls = list(selected);
  if (urls) return { urls, empty: false };
  // Distinguish one last explicit removal from a bulk close, an ungroup or a window teardown.
  if (!selected.length && link.ids.length === 1 && removed.length === 1 && removed[0] === link.ids[0])
    return { urls: [], empty: true };
  return null;
}
