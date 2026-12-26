# Kick Shockwave (Melee AoE) — Resident Evil Requiem

A lightweight REFramework Lua mod for **Resident Evil Requiem (RE9)** that turns melee kicks into crowd-control tools: landing a kick on an enemy also damages and staggers surrounding enemies in a cone in front of you.

[中文说明](README.zh-CN.md)

## Why

Grace's melee kicks in RE9 are single-target executions (`EnemyStunAction_Kick_*`), lacking the wide multi-enemy crowd control of RE4 Remake. Kick Shockwave restores that crowd-clearing feel without replacing animations or game files.

## Features

- **Multi-enemy kicks**: every connected kick damages and staggers nearby enemies, not just the primary target.
- **Configurable cone & range**: set a front cone (default 150°, won't hit enemies behind you) or 360° all-around.
- **Separate HP & stagger sliders**: tune HP damage and ReactionHP (stagger gauge) damage independently.
- **Native game logic**: uses the game's own `addDamageHitPoint` and `addDamageReactionHP` methods on the main thread so enemies enter normal hit/death reactions.
- **Safe design**: hook callback only sets a flag; zero writes inside the hook; debounced per kick.
- **Zero external dependencies beyond REFramework**: pure Lua, no `_ScriptCore` required, no file replacements.

## Requirements

- [REFramework](https://github.com/praydog/REFramework) (nightly build for Resident Evil Requiem)

## Installation

### Fluffy Mod Manager
1. Download `Kick_Shockwave_v1.0.0.zip` from [Releases](https://github.com/AureliaRen/re9-kick-shockwave/releases/latest).
2. Drag and drop the ZIP into Fluffy Mod Manager (or place it in `Games/RE9/Mods`) and enable **Kick Shockwave**.

### Manual
Extract `reframework` from the Release ZIP (or the source archive) into your game root folder (where `re9.exe` is located), merging with the existing `reframework` folder.

## Usage & Settings

Press `Insert` in-game → **Script Generated UI** → **Kick Shockwave v1.0.0**.

| Setting | Default | Description |
|---|---|---|
| Enabled | On | Master toggle |
| Radius (m) | 4.0 m | AoE radius centered on the player |
| Cone angle | 150° | Cone direction from player → kicked target. `360` = all around |
| Damage per extra enemy | 250 | HP damage per extra enemy (primary target still takes vanilla kick damage) |
| Stagger per extra enemy | 400 | Reaction HP (stagger gauge) damage per extra enemy |
| Max extra enemies | 15 | Max extra targets per kick, closest first |
| Delay after hit (frames) | 1 | Frames to wait after the kick lands before applying AoE (`0` = immediate) |
| Debug log | Off | Writes `reframework/data/KickShockwave.log` only when enabled |

Settings persist in `reframework/data/KickShockwave.json`.

## Known Limitations

- **A kick must connect**: whiffed kicks do not trigger the AoE.
- **Covered moves**: standard kick variants (`EnemyStunAction_Kick_Low`, `EnemyStunAction_Kick_Strong`, `EnemyStunAction_Kick_UpDown`, `EnemyStunAction_Kick_TargetDown`). Head-stomp executions and axe finishers are not covered.
- **Animation unchanged**: Grace's kick animation still targets one enemy; nearby enemies take damage and stagger simultaneously.
- Don't run alongside other melee AoE mods to avoid stacking damage.

## License

MIT License. See [LICENSE](LICENSE).
