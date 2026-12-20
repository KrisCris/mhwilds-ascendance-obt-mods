[English](README.md) | **简体中文**

# 地图快速移动 Map Travel (Ascendance OBT)

![地图快速移动](images/cover.jpg)

这是一个用于《怪物猎人 荒野》"Ascendance" 公开测试版（OBT）的 REFramework Lua 模组。测试版在任务外封锁了世界地图。
本模组让世界地图随处都能打开（包括大集会所），并像正式版一样从地图移动到某个地区和营地。炎王龙和喷冲鸟也会出现在各自的地区。

**下载：** [MapTravelOBT-v1.1.0.zip](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/MapTravelOBT-v1.1.0)

## 功能

- **在任务外从世界地图快速移动**，随处可用，包括大集会所。
- **只显示能用的地区。** 地图上只有涌油谷（Oilwell Basin）、测试版新地区（云居遗迹群）、大集会所和训练场。
  正式版的其他地区在测试版里缺失，或者会让测试版崩溃，所以不显示。即使你的剧情进度还没开放新地区
  （比如从正式版导入的猎人），也能选它。
- **炎王龙和喷冲鸟会出现在各自的地区**，和正式版一样，在原野攻击它们或者在地图上选择它们就能开始任务。

![带英文标注的世界地图](images/world-map.jpg)

![带英文标注的营地列表](images/camp-list.jpg)

## 需要

- Steam 上的《怪物猎人 荒野》"Ascendance" 测试版。
- [REFramework](https://github.com/praydog/REFramework)。已在 v1.5.9.1（build 725）上测试。

## 安装

把压缩包里的 `reframework` 文件夹复制到测试版的游戏目录（`...\steamapps\common\MonsterHunterWildsBetatest`）。
压缩包里是 `reframework/autorun/MapTravelOBT.lua` 和 `reframework/autorun/MapTravelOBT/` 文件夹。

## 使用方法

![地图快速移动的使用方法](images/how-to.jpg)

1. 在任务外，世界地图现在随处都能打开，像正式版一样从地图移动即可。
2. 要关闭快速移动或怪物，打开 REFramework 菜单（默认按 **Insert**）→ **Script Generated UI** →
   **Map Travel (Ascendance OBT)**。

设置保存在 `reframework/data/MapTravelOBT/settings.json`。

## 说明

- 模组只在内存里修改游戏数据。关闭快速移动或重置脚本后，测试版的原始数值就会恢复。
- 本模组可以单独使用，也可以和[加工屋解锁](../SmithyUnlockedOBT/README.zh-CN.md)、
  [存档导入](../SaveImporterOBT/README.zh-CN.md)一起使用。

## 原理

- `MapTravelOBT.lua`：不让测试版的菜单规则在任务外禁用世界地图，并显示设置。
- `MapTravelOBT/travel.lua`：决定地图列出并允许选择哪些地区，把地图的上下光标在这些地区之间连起来，
  并防止鼠标停在地区上时因为正式版怪物的奖励列表（测试版里没有）而崩溃。
- `MapTravelOBT/field.lua`：为地区加入测试版任务里的怪物，并让喷冲鸟群在狩猎后再次出现。
- `MapTravelOBT/quests.lua`：通过攻击、地图或环境概要开始这些怪物在测试版里的任务，并让你在任务结束后留在原野。

每个文件开头都写明了它改了什么、为什么改。

## 更新记录

- **1.1.0：** 炎王龙和喷冲鸟现在会出现在各自的地区，和正式版一样，在原野攻击它们就能开始任务。
- **1.0.0：** 首个版本。

## 许可证

[MIT](../LICENSE)
