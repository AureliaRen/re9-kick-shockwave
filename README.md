# Kick Shockwave v1.3.0

**Make one kick hit the whole room.**

A kick normally only touches the one enemy standing in front of you. Kick Shockwave turns that kick into a shockwave: every other enemy standing nearby gets hit too — damaged and knocked back or launched with the game's own hit reaction.

Works out of the box with **Leon**, and with **Grace** if you use **Competent Grace** (the mod that ports Leon's moveset to Grace). No character-specific setup needed.

## Requirements
- Resident Evil Requiem (RE9)
- [REFramework](https://github.com/praydog/REFramework) (RE9 nightly build)

## Installation
1. Install REFramework.
2. Download `Kick_Shockwave_v1.3.0.zip`.
3. Fluffy Mod Manager: drop the ZIP into Fluffy (or into `Games/RE9/Mods`) and enable **Kick Shockwave**.
4. Manual: extract the `reframework` folder into your game folder (where `re9.exe` is), merging with the existing one.

## Settings
Press `Insert` in-game → **Script Generated UI** → **Kick Shockwave v1.3.0**.

The interface is bilingual: it starts in Chinese, and you can uncheck **中文界面 / Chinese UI** for English. Settings are saved to `reframework/data/KickShockwave.json`; existing values from v1.2.x are kept.

| Setting | Default | Notes |
|---|---|---|
| 中文界面 / Chinese UI | On | Checked = Chinese, unchecked = English |
| Standalone window | Off | Off = inside the REFramework dropdown, On = separate window |
| Enabled | On | Master switch |
| Native hit reactions | On | Launch if possible, otherwise Push_Down knockback |
| Prefer launch | On | Try a native launch action first; if none is available, fall back to Push_Down |
| Fallback shove distance | 1.5 m | Only used when every native reaction request fails; 0 disables it |
| Fallback shove frames | 12 | Duration of the fallback shove |
| Radius | 4.0 m | How far the shockwave reaches |
| Cone angle | 150° | 360° = all around |
| Damage | 250 | HP per extra enemy |
| Stagger | 400 | ReactionHP per extra enemy |
| Max enemies | 15 | Cap on extra targets per kick |
| Delay | 0 frames | Extra wait before the shockwave triggers |
| Death delay after lethal hit | 24 frames | How long a lethally hit enemy stays at 1 HP to play the reaction before the finishing hit lands; 0 = instant death, no reaction |
| Debug log | Off | Writes `reframework/data/KickShockwave.log` |

## Good to know
- The kick has to actually **hit** an enemy for the shockwave to trigger. Whiffed kicks do nothing.
- Covers the regular kicks (low / strong / up-down / target-down). Execution and axe finishers are not included.
- Extra enemies caught by a lethal shockwave are left at **1 HP** so they can play the full hit reaction — launched when the game offers a launch action, otherwise knocked down with Push_Down — and are finished after the death delay (default 24 frames). If they die or disappear in the meantime, the finishing hit is skipped.
- If every native reaction request fails, the fallback shove pushes the enemy back automatically (default 1.5 m over 12 frames). Set the fallback shove distance to 0 to turn it off.
- Turn off **Native hit reactions** for plain damage only: no launch, no knockback, no shove; lethal damage kills immediately.
- Verified in-game with Leon's regular kicks: extra enemies take the native Push_Down knockback and then the delayed finishing hit lands. If the game exposes a launch action it is tried first; the fallback shove only runs when every native reaction request fails.
- Don't stack it with other melee AoE mods, or you'll take double damage.

## Source
Pure REFramework Lua, MIT License. Full source in this repository — read it, tweak it, or see exactly how it works.

## Credits
Made by AureliaRen.
