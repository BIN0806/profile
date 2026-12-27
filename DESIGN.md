---
colors:
  bg-canvas: "#fafbf9"
  bg-surface: "#ffffff"
  bg-sidebar: "#f0f3f1"
  text-primary: "#172622"
  text-secondary: "#3d504a"
  text-muted: "#556660"
  border-hairline: "#d8e0dc"
  accent-primary: "#14634e"
  accent-ink: "#ffffff"
  status-error: "#9a322d"
typography:
  display:
    fontFamily: "-apple-system, BlinkMacSystemFont, Segoe UI, system-ui, sans-serif"
    fontWeight: 600
    lineHeight: 1.2
    letterSpacing: "-0.03em"
  body:
    fontFamily: "-apple-system, BlinkMacSystemFont, Segoe UI, system-ui, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.45
rounded:
  control: "8px"
  panel: "16px"
spacing:
  unit: "4px"
  group-inner: "8px"
  group-outer: "24px"
components:
  button-primary:
    backgroundColor: "{colors.accent-primary}"
    textColor: "{colors.accent-ink}"
    rounded: "{rounded.control}"
    height: "44px"
---

# Profile interface

Profile is a quiet, precise desktop utility. Make the spatial relationship between each window and its saved position easy to see. The two things to notice first are Resume and the desktop preview.

## Color and type

Use the role names in [the stylesheet](ui/style.css) for all surfaces, fields, status messages and dialogs. System follows the device. Light and Dark stay local to this installation.

| Role | Light | Dark |
| --- | --- | --- |
| Canvas / surface | `#fafbf9` / `#ffffff` | `#171b1d` / `#202528` |
| Primary text | `#172622` | `#f0f5f3` |
| Secondary / muted | `#3d504a` / `#556660` | `#cfdbd6` / `#abbab6` |
| Action / ink | `#14634e` / `#ffffff` | `#91e4be` / `#0c3529` |
| Selected | `#d7ebe1` | `#204137` |
| Keyboard focus | `#007156` | `#9ef3c9` |

Reserve pine and mint for primary actions, selections and focus. Pair color with a label, checkmark, outline or underline. Keep normal text at 4.5:1 and control indicators at 3:1 or higher. Use native system type, tabular numbers and sentence case. Profile names are 32px and section headings are 18px. Use Lucide line icons at 16–18px.

## Layout and behavior

- Keep global profile actions, connections and appearance in the sidebar. At widths below 840px, Menu reveals the same controls. At 680px and below use a single column and 16px body text.
- Use 4px spacing increments, 44px minimum action targets and a visible keyboard focus outline. Separate sections with space or a hairline. Reserve elevation for the monitor and dialogs.
- Use the same coordinates for the placement indicator and preview. Focus or hover links them. Selecting a placement pins its highlight. Keep automatic placements out of the drawing until coordinates exist.
- Render the template through the same diagram as saved sessions. Use generic app categories on the home screen and identify the actual integrations in the editor.
- Give each pending action its own feedback. Keep launch decisions scoped to the profile, clear one-time approvals on use and keep confirmation dialogs keyboard accessible.
- Use a single 140ms ease-out for color feedback. Disable transitions when the operating system requests reduced motion.

Check the first run, latest session, saved setup, history, launch preview, editor, recovery actions and connections at 1440 × 900 and 390 × 844. Also check the Mac window sizes of 1136 × 786 and 860 × 620. Verify both appearances, keyboard focus and automatic theme updates.
