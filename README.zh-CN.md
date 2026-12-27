# Kick Shockwave v1.2.0

**一脚清场，不用挨个点名。**

原本一脚只打中面前那一个敌人。Kick Shockwave 把这一脚变成冲击波：周围其他敌人一并挨打——掉血、被击退、被放倒，跟你自己踢出去的效果一样。

**Leon** 开箱即用；**Grace** 配合 Competent Grace（把 Leon 体术移植给 Grace 的模组）同样生效。不需要针对角色做任何额外设置。

## 需求
- 生化危机 9：安魂曲（RE9）
- [REFramework](https://github.com/praydog/REFramework)（RE9 nightly 版）

## 安装
1. 装好 REFramework。
2. 下载 `Kick_Shockwave_v1.2.0.zip`。
3. Fluffy 模组管理器：把 ZIP 拖进 Fluffy（或放进 `Games/RE9/Mods`），启用 **Kick Shockwave**。
4. 手动安装：把 `reframework` 文件夹解压到游戏目录（`re9.exe` 所在处），与已有文件夹合并。

## 参数
游戏内按 `Insert` → **Script Generated UI** → **Kick Shockwave v1.2.0**。

| 参数 | 默认 | 说明 |
|---|---|---|
| 启用 | 开 | 总开关 |
| 半径 | 4.0 m | 冲击波波及范围 |
| 扇形角度 | 150° | 360° = 四周全中 |
| 伤害 | 250 | 每个额外敌人的掉血 |
| 僵直 | 400 | 每个额外敌人的硬直量 |
| 目标上限 | 15 | 单次最多波及几个敌人 |
| 延迟 | 0 帧 | 触发前的额外等待 |
| 调试日志 | 关 | 开启后写入 `reframework/data/KickShockwave.log` |

配置保存在 `reframework/data/KickShockwave.json`，可以手动编辑。

## 须知
- 踢击必须**打中**敌人才会触发冲击波，打空无效。
- 覆盖常规踢击（低踢 / 强踢 / 上下 / 压制处决），不含处决与斧头终结技。
- 被冲击波打死的敌人走正常死亡动画。
- 不要和其他近战 AoE 模组叠加，否则会双重伤害。

## 源码
纯 REFramework Lua，MIT License。完整源码在本仓库，想看实现、改参数、或者单纯好奇，都欢迎直接翻。

## 制作
AureliaRen
