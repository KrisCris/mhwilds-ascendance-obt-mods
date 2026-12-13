[English](README.md) | **简体中文**

# 地图快速移动 Map Travel (Ascendance OBT)

![地图快速移动](images/cover.jpg)

这是一个用于《怪物猎人 荒野》"Ascendance" 公开测试版（OBT）的 REFramework Lua 模组。测试版在任务外封锁了世界地图。
本模组让世界地图随处都能打开（包括大集会所），并像正式版一样从地图移动到某个地区和营地。

**下载：** [MapTravelOBT-v1.0.0.zip](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/MapTravelOBT-v1.0.0)

## 功能

- **在任务外从世界地图快速移动**，随处可用，包括大集会所。按 **M** 打开地图，再按 **R** 切到世界地图，
  然后选择地区和营地。
- **只显示能用的地区。** 地图上只有涌油山谷（Oilwell Basin）、测试版新地区（云居遗迹群）、大集会所和训练场。
  正式版的其他地区在测试版里缺失，或者会让测试版崩溃，所以不显示。即使你的剧情进度还没开放新地区
  （比如从正式版导入的猎人），也能选它。
- **上下键切换地区**（W/S、方向键或十字键）。

![带英文标注的世界地图](images/world-map.jpg)

![带英文标注的营地列表](images/camp-list.jpg)

## 需要

- Steam 上的《怪物猎人 荒野》"Ascendance" 测试版。
- [REFramework](https://github.com/praydog/REFramework)。已在 v1.5.9.1（build 725）上测试。

## 安装

- **模组管理器：** 压缩包是 Nexus 的常见结构（根目录下是 `modinfo.ini` 和 `reframework/`），
  可以用 Fluffy Mod Manager 安装。
- **手动安装：** 把压缩包里的 `reframework` 文件夹复制到测试版的游戏目录
  （`...\steamapps\common\MonsterHunterWildsBetatest`）。

压缩包里是 `reframework/autorun/MapTravelOBT.lua` 和 `reframework/autorun/MapTravelOBT/` 文件夹。

**用过 VanillaExperience 或 BetaSaveImport？** 安装前先删除 `reframework\autorun\VanillaExperience.lua`
和 `reframework\autorun\VanillaExperience\` 文件夹（或 `reframework\autorun\BetaSaveImport.lua`）。
旧的合集和本模组会重复挂钩同一段游戏代码。

## 使用方法

![地图快速移动的使用方法](images/how-to.jpg)

1. 在任务外按 **M** 打开地图，再按 **R** 切到世界地图。
2. 选择地区（上下切换：W/S、方向键或十字键），再选营地，然后确定。
3. 要关闭快速移动，打开 REFramework 菜单（默认按 **Insert**）→ **Script Generated UI** →
   **Map Travel (Ascendance OBT)**。

设置保存在 `reframework/data/MapTravelOBT/settings.json`。

## 说明

- 模组只在内存里修改游戏数据。关闭快速移动或重置脚本后，测试版的原始数值就会恢复。
- 本模组可以单独使用，也可以和[铁匠铺解锁](../SmithyUnlockedOBT/README.zh-CN.md)、
  [存档导入](../SaveImporterOBT/README.zh-CN.md)一起使用。

## 原理

- `MapTravelOBT.lua`：不让测试版的菜单规则在任务外禁用世界地图，并显示设置。
- `MapTravelOBT/travel.lua`：决定地图列出并允许选择哪些地区，把地图的上下光标在这些地区之间连起来，
  并防止鼠标停在地区上时因为正式版怪物的奖励列表（测试版里没有）而崩溃。

每个文件开头都写明了它改了什么、为什么改。

## 许可证

[MIT](../LICENSE)
