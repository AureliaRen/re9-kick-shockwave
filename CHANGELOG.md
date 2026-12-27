# Changelog

All notable changes to Kick Shockwave.

## [1.3.0] — 2026-12-28
- Lethal shockwave damage now lets extra enemies play their native hit reaction first: they are left at 1 HP, launched or knocked down, then finished after a configurable death delay (default 24 frames).
- Native reactions are limited to real launch actions (when the game offers one) and the built-in Push_Down knockback; arbitrary hurt reactions are no longer requested.
- If every native reaction request fails, the positional shove now runs automatically as a fallback (configurable distance and duration).
- New settings: Native hit reactions, Prefer launch, Fallback shove distance / frames, Death delay after lethal hit.
- Settings UI is bilingual (Chinese / English, one toggle) and can be shown as a standalone REFramework window.
- Cleaned up the legacy shove toggle; existing KickShockwave.json values are preserved.

## [1.2.0] — 2026-12-27
- Extra enemies now get the game's native knockback and knockdown instead of only taking damage: they stagger and go down like a proper hit.
- The scripted shove is now just a backup and is off by default, so the game handles the motion.
- The reaction triggers on the next tick, right with your kick.
- Verified with Leon's kicks and with Grace via Competent Grace.

## [1.0.0]
- Initial release: melee kick AoE with configurable radius, cone, damage and stagger.
