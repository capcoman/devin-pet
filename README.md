# devin-pet

A floating plush companion for [Devin](https://devin.ai) — like Codex Pets, but for Devin sessions on macOS.

![Mini Devin: idle → working → done](assets/demo.gif)

He sits in a small always-on-top window while you work:

| Moment | Behavior |
|---|---|
| Session starts | Wakes up with a purr |
| Devin is working | Pulsing "typing dots" by his head + barely-there sway |
| Devin needs your approval | ❗ badge, urgent bounce + ping |
| Devin finishes a turn | Green ✓ pop + a small slow happy shake + chime |
| All sessions end | Waves 💤 and tucks himself away |

All motion eases between states (~0.5s) instead of snapping. Idle and working animations are intentionally minimal — they won't pull your attention.

## Install

```bash
devin plugins install <your-username>/devin-pet
```

Requires macOS. On first launch the pet compiles itself with `swiftc` (ships with Xcode Command Line Tools — `xcode-select --install` if needed). No other dependencies; sounds are macOS system sounds.

To uninstall: `devin plugins remove devin-pet`.

## Usage

- **Drag** him anywhere on screen; position is remembered
- **Right-click** → "Switch plush" cycles through the sprite pool (remembered), "Tuck away" dismisses
- Celebrate fires on every finished turn (the `Stop` hook)

## How it works

A Devin [plugin](https://docs.devin.ai/cli/extensibility/plugins) that ships only lifecycle hooks — no skills, no MCP servers:

```
hooks.json            → maps SessionStart / UserPromptSubmit / PermissionRequest / Stop / SessionEnd
bin/petctl.sh         → hook entrypoint; writes a state file, manages the pet process
bin/main.swift        → the pet (AppKit floating panel, compiled to bin/devinpet on first run)
bin/plush*.png        → sprite pool; right-click "Switch plush" cycles them
```

Hooks write to `state/` inside the plugin folder; the pet polls it ~3×/s. Each session leaves a marker file so the pet stays alive until every session ends — and self-exits if orphaned.

## Customizing

- **Sprites** — drop any `plush*.png` (transparent background, ~300px) into `bin/`. They join the random pool.
- **Sounds** — edit the `playSound(...)` calls in `main.swift` (`Purr`, `Hero`, `Ping`, `Bottle` from `/System/Library/Sounds/`), then delete `bin/devinpet` so it rebuilds.
- **Animation** — tune the amplitudes/frequencies in `PetController.tick()`.

## License

MIT
