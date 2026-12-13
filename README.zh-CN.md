[English](README.md) | **简体中文**

# mhwilds-ascendance-obt-mods

用于《怪物猎人 荒野》"Ascendance" 公开测试版（OBT）的 REFramework Lua 模组。每个模组有自己的文件夹，都可以单独使用。

| 模组 | 功能 | 状态 |
| --- | --- | --- |
| [<img src="SmithyUnlockedOBT/images/cover.jpg" width="240" alt="铁匠铺解锁"><br>**铁匠铺解锁 Smithy Unlocked**](SmithyUnlockedOBT/README.zh-CN.md) | 开放测试版关闭的铁匠铺。像正式版一样生产和强化装备；大师级演示装备免费生产，也可以让全部生产免费。 | [v1.0.0](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/SmithyUnlockedOBT-v1.0.0) |
| [<img src="MapTravelOBT/images/cover.jpg" width="240" alt="地图快速移动"><br>**地图快速移动 Map Travel**](MapTravelOBT/README.zh-CN.md) | 在任务外从世界地图快速移动，随处可用，包括大集会所。只显示测试版里能用的地区。 | [v1.0.0](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/MapTravelOBT-v1.0.0) |
| [<img src="SaveImporterOBT/images/cover.jpg" width="240" alt="存档导入"><br>**存档导入 Save Importer**](SaveImporterOBT/README.zh-CN.md) | 把正式版存档里的猎人复制到测试版，保留测试版的在线 ID。 | 尚未发布：第 2 步会让游戏卡住 1 到 2.5 分钟，并可能崩溃。正在修复。 |

## 需要

- Steam 上的《怪物猎人 荒野》"Ascendance" 测试版。
- [REFramework](https://github.com/praydog/REFramework)。已在 v1.5.9.1（build 725）上测试。

每个模组的设置都在 REFramework 菜单（默认按 **Insert**）→ **Script Generated UI** 里。

## 下载和安装

在 [Releases](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases) 下载压缩包。
每个压缩包的根目录下是 `modinfo.ini` 和 `reframework` 文件夹，可以用 Fluffy Mod Manager 安装。
手动安装时，把 `reframework` 文件夹复制到测试版的游戏目录（`...\steamapps\common\MonsterHunterWildsBetatest`）。

## 从 VanillaExperience 升级

这三个模组取代了之前的 **VanillaExperience** 合集（以及更早的 **BetaSaveImport**）。安装前先删除
`reframework\autorun\VanillaExperience.lua` 和 `reframework\autorun\VanillaExperience\` 文件夹
（或 `reframework\autorun\BetaSaveImport.lua`）。

合集里其他设施的开关已经去掉：游戏里只验证过铁匠铺，餐厅没法用，道具店在测试版里本来就没有被锁。

## 许可证

[MIT](LICENSE)
