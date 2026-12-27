# Kick Shockwave v1.2.0

**Make one kick hit the whole room.**

A kick normally only touches the one enemy standing in front of you. Kick Shockwave turns that kick into a shockwave: every other enemy standing nearby gets hit too — damaged, knocked back and knocked down, exactly like you kicked them yourself.

Works out of the box with **Leon**, and with **Grace** if you use **Competent Grace** (the mod that ports Leon's moveset to Grace). No character-specific setup needed.

## Requirements
- Resident Evil Requiem (RE9)
- [REFramework](https://github.com/praydog/REFramework) (RE9 nightly build)

## Installation
1. Install REFramework.
2. Download `Kick_Shockwave_v1.2.0.zip`.
3. Fluffy Mod Manager: drop the ZIP into Fluffy (or into `Games/RE9/Mods`) and enable **Kick Shockwave**.
4. Manual: extract the `reframework` folder into your game folder (where `re9.exe` is), merging with the existing one.

## Settings
Press `Insert` in-game → **Script Generated UI** → **Kick Shockwave v1.2.0**.

| Setting | Default | Notes |
|---|---|---|
| Enabled | On | Master switch |
| Radius | 4.0 m | How far the shockwave reaches |
| Cone angle | 150° | 360° = all around |
| Damage | 250 | HP per extra enemy |
| Stagger | 400 | ReactionHP per extra enemy |
| Max enemies | 15 | Cap on extra targets per kick |
| Delay | 0 frames | Extra wait before it triggers |
| Debug log | Off | Writes `reframework/data/KickShockwave.log` |

Settings are saved to `reframework/data/KickShockwave.json`.

## Good to know
- The kick has to actually **hit** an enemy for the shockwave to trigger. Whiffed kicks do nothing.
- Covers the regular kicks (low / strong / up-down / target-down). Execution and axe finishers are not included.
- Enemies killed by the shockwave use their normal death animation.
- Don't stack it with other melee AoE mods, or you'll take double damage.

## Source
Pure REFramework Lua, MIT License. Full source in this repository — read it, tweak it, or see exactly how it works.

## Credits
Made by AureliaRen.
