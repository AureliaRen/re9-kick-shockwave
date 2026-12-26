# Kick Shockwave (Melee AoE) — 生化危机9：安魂曲 踢击范围伤害 Mod

REFramework Lua 脚本，让近战踢击附带**范围伤害（AoE）与群体硬直**：一脚踢中敌人时，前方扇形范围内的其他敌人也会同时掉血、硬直。

## 特性

- **一脚扫一片**：主目标吃原版踢击伤害，周围敌人同时受到 AoE 伤害和硬直。
- **扇形角度可调**：默认 150°（只打前方，不打背后）；调到 360° 变成周身一圈。
- **伤害/硬直独立可调**：在 REFramework 菜单里实时拖动滑块，自动保存配置。
- **走游戏原生结算**：在主线程调用游戏自己的 `addDamageHitPoint` / `addDamageReactionHP`，敌人正常进入受击硬直与死亡流程。
- **纯 Lua 轻量**：无需 `_ScriptCore` 前置，不替换任何游戏文件。

## 安装

1. 安装 [REFramework](https://github.com/praydog/REFramework)（RE9 nightly 版）。
2. 从 [Releases](https://github.com/AureliaRen/re9-kick-shockwave/releases/latest) 下载 `Kick_Shockwave_v1.0.0.zip`，拖入 Fluffy Mod Manager 启用，或手动解压到游戏根目录（合并 `reframework` 文件夹）。

## 设置

按 `Insert` 打开 REFramework → `Script Generated UI` → `Kick Shockwave v1.0.0`。默认参数：半径 4.0 m、角度 150°、额外伤害 250、硬直 400、延迟 1 帧。

## 已知限制

- 踢空不触发，需要先踢中一个敌人。
- 仅覆盖普通踢、重踢、上下踢、倒地踢四种动作；不含踩头处决与斧头终结。

## License

MIT