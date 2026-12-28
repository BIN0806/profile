export type Edge = "left" | "right" | "top" | "bottom";
export const edges: Edge[] = ["left", "right", "top", "bottom"];
export const horizontal = (edge: Edge) => edge === "left" || edge === "right";

// Coordinates are fractions of the usable display, in the same order as the native helper.
export function resize(
  frames: (number[] | null)[],
  index: number,
  edge: Edge,
  delta: number,
  pixels: number,
  independent: boolean,
) {
  const start = horizontal(edge) ? 1 : 2;
  const across = start === 1 ? 2 : 1;
  const leading = edge === "left" || edge === "top";
  const origin = frames[index]!;
  const line = origin[start] + (leading ? 0 : origin[start + 2]);
  const minimum = Math.min(1, (start === 1 ? 160 : 100) / pixels);
  const sides = new Map([[index, leading]]);

  // A full-height pane can share its border with several stacked panes. Follow
  // overlapping edges across the divider, excluding panes that only touch a corner.
  if (!independent) {
    for (const [i, fromStart] of sides) {
      const a = frames[i]!;
      frames.forEach((b, j) => {
        if (!b || sides.has(j) || b[0] !== a[0]) return;
        const opposite = b[start] + (fromStart ? b[start + 2] : 0);
        if (Math.abs(opposite - line) > 0.0001) return;
        if (
          a[across] + a[across + 2] <= b[across] + 0.0001 ||
          b[across] + b[across + 2] <= a[across] + 0.0001
        )
          return;
        sides.set(j, !fromStart);
      });
    }
  }

  let low = 0,
    high = 1;
  for (const [i, fromStart] of sides) {
    const f = frames[i]!;
    if (fromStart) high = Math.min(high, f[start] + f[start + 2] - minimum);
    else low = Math.max(low, f[start] + minimum);
  }
  const next = Math.max(low, Math.min(high, line + delta));
  if (Math.abs(next - line) < 1e-8) return frames;
  return frames.map((f, i) => {
    if (!f || !sides.has(i)) return f;
    const result = [...f];
    if (sides.get(i)) {
      result[start] = next;
      result[start + 2] = f[start] + f[start + 2] - next;
    } else {
      result[start + 2] = next - f[start];
    }
    return result;
  });
}
