[English](README.md) | **简体中文**

# 铁匠铺解锁 Smithy Unlocked (Ascendance OBT)

![铁匠铺解锁](images/cover.jpg)

这是一个用于《怪物猎人 荒野》"Ascendance" 公开测试版（OBT）的 REFramework Lua 模组。测试版关闭了铁匠铺：
工匠只会说还没准备好。本模组在这句台词之后打开工匠菜单，并修好测试版里妨碍生产装备的问题。

**下载：** [SmithyUnlockedOBT-v1.0.0.zip](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/SmithyUnlockedOBT-v1.0.0)

## 功能

- **开放铁匠铺。** 像平常一样和工匠对话。测试版那句"还没准备好"的台词结束后，工匠菜单就会打开。
  生产和强化都和正式版一样。
- **生产时不卡死、不崩溃。** 测试版无法加载生产装备时的过场动画，模组会跳过它。测试版带着正式版的武器派生树，
  却缺了其中很多武器，打开这样的派生树会让游戏崩溃。模组隐藏了测试版里没有武器的 1650 个派生树格子，
  派生树就能正常打开。
- **大师级演示装备免费生产**（默认开启）。测试版里的大师级演示武器（每种武器一把）和 EX 防具（五套）
  没有生产配方，谁都做不出来，从正式版导入的猎人也没有它们。这个选项给每一件都加上免费配方。
  每把演示武器在它所属派生树第一行的末尾；防具在"大师"标签页里。
- **铁匠铺全部免费**（默认关闭）。武器、防具、随从装备、猎虫和防具强化都不需要素材，也不花钱。
  配方的解锁条件不变。

![带英文标注的工匠菜单](images/smith-menu.jpg)

![带英文标注的防具生产页面](images/forge.jpg)

## 需要

- Steam 上的《怪物猎人 荒野》"Ascendance" 测试版。
- [REFramework](https://github.com/praydog/REFramework)。已在 v1.5.9.1（build 725）上测试。

## 安装

- **模组管理器：** 压缩包是 Nexus 的常见结构（根目录下是 `modinfo.ini` 和 `reframework/`），
  可以用 Fluffy Mod Manager 安装。
- **手动安装：** 把压缩包里的 `reframework` 文件夹复制到测试版的游戏目录
  （`...\steamapps\common\MonsterHunterWildsBetatest`）。

压缩包里是 `reframework/autorun/SmithyUnlockedOBT.lua` 和 `reframework/autorun/SmithyUnlockedOBT/` 文件夹。

**用过 VanillaExperience 或 BetaSaveImport？** 安装前先删除 `reframework\autorun\VanillaExperience.lua`
和 `reframework\autorun\VanillaExperience\` 文件夹（或 `reframework\autorun\BetaSaveImport.lua`）。
旧的合集和本模组会重复挂钩同一段游戏代码。

## 使用方法

![铁匠铺解锁的使用方法](images/how-to.jpg)

1. 和工匠对话。"还没准备好"的台词结束后，工匠菜单就会打开。
2. 像正式版一样生产和强化装备。
3. 要修改选项，打开 REFramework 菜单（默认按 **Insert**）→ **Script Generated UI** →
   **Smithy Unlocked (Ascendance OBT)**。

设置保存在 `reframework/data/SmithyUnlockedOBT/settings.json`。

## 说明

- 模组只在内存里修改游戏数据，并保留原来的值。关闭"Unlock the smithy"或重置脚本后，测试版的原始数值就会恢复。
  已经做出来的装备和其他装备一样保存在存档里。
- 本模组可以单独使用，也可以和[地图快速移动](../MapTravelOBT/README.zh-CN.md)、
  [存档导入](../SaveImporterOBT/README.zh-CN.md)一起使用。
- 旧的 VanillaExperience 合集还有其他设施的开关，现在已经去掉了：游戏里只验证过铁匠铺。

## 原理

- `SmithyUnlockedOBT/unlock.lua`：清除铁匠铺"测试版关闭"的标记，让测试版的菜单规则像正式版一样对待它；
  在工匠的测试版台词之后打开工匠菜单；跳过生产过场动画；生产界面打开时关闭设施菜单。
- `SmithyUnlockedOBT/forge.lua`：隐藏游戏无法生成的武器派生树格子，添加演示装备的配方，并让生产免费。

每个文件开头都写明了它改了什么、为什么改。

## 许可证

[MIT](../LICENSE)
