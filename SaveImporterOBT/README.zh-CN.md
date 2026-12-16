[English](README.md) | **简体中文**

# 存档导入 Save Importer (Ascendance OBT)

![存档导入](images/cover.jpg)

这是一个用于《怪物猎人 荒野》"Ascendance" 公开测试版（OBT）的 REFramework Lua 模组，附带一个小的 REFramework 插件。
它分四步把正式版存档里的一名猎人复制到测试版，并且先备份测试版的存档。

**下载：** [SaveImporterOBT-v1.0.3.zip](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/SaveImporterOBT-v1.0.3)

## 功能

- **从正式版复制一名猎人。** 勾选一名正式版猎人，任意存档位都可以。它会放进测试版唯一的猎人存档位（存档位 1），
  替换那里的测试版猎人，所以要先在测试版里创建一名猎人。可以给导入的猎人改名。
- **可以导入其他 Steam 账号的存档。** 存档只能在保存它的 Steam 账号下读取。如果你的存档是另一个账号保存的，
  模组会把它的存档副本转换为运行测试版的账号所用，正式版存档不会被修改。在较慢的电脑上，查找存档属于哪个账号可能需要一些时间，
  进度条会显示进度。
- **保留测试版自己的在线 ID。** 导入的猎人沿用测试版猎人的 ID，测试版服务器不会看到正式版的 ID。
- **清除正式版的在线和社交数据：** 最近遇到的猎人、看过的猎人简介、关注和屏蔽列表、任务记录和排行榜里的其他玩家、
  猎团 ID 等服务器数据。你的进度、猎人简介、设置和你自己的任务时间记录都会保留。
- **重置武器挂饰引用。** 测试版没有武器挂饰，遇到不认识的挂饰会崩溃，所以挂饰会设为"无挂饰"。
  测试版显示不了的外观装备也会重置。
- **移除猎人简介里的照片。** 猎人简介上的照片栏和照片背景指向导入器不会复制的照片文件，测试版读取不了，
  所以会把它们移除。可以在测试版里重新设置照片。
- **先备份。** 第 2 步在改动任何东西之前，把测试版存档复制到
  `reframework/data/beta_save_backup/auto_<日期>_<时间>`，"Cancel and restore my beta saves"可以把它们恢复回去。
  模组会向游戏询问测试版存档所在的位置。如果存档不在 Steam 的默认位置，而游戏也没有给出位置，第 2 步可以让你选择该文件夹，
  或者在二次确认后不备份直接导入。
- **每次读取存档时修复。** 安装期间，模组每次读取存档后都会修复测试版用不了的正式版数据，比如武器挂饰，
  以及测试版缺少的鹭鹰龙外观（它们会让测试版在标题画面崩溃）。
  在游戏联网之前，它还会移除照片文件不在测试版存档文件夹里的猎人简介照片，这样可以修复用 1.0.0 或 1.0.1 导入的猎人。

导入器只读取正式版的存档文件夹，从不往里面写入。

![导入后的猎人出现在测试版的存档选择画面](images/result.jpg)

## 需要

- Steam 上的《怪物猎人 荒野》"Ascendance" 测试版，以及你的正式版存档
  （`Steam\userdata\<你的 Steam ID>\2246340\remote\win64_save` 里的 `data00-1.bin` 和 `data001Slot.bin`）。
- [REFramework](https://github.com/praydog/REFramework)。已在 v1.5.9.1（build 725）上测试。
- 辅助插件 `reframework/plugins/BetaSaveImportHelper.dll`，压缩包里已经带了。它负责打开文件夹选择器、复制存档、转换其他 Steam 账号的存档和备份，并列出测试版的存档文件，供模组检查猎人简介照片。
  想从源码编译的话，运行 `reframework/plugins_src/BetaSaveImportHelper/build.cmd`（需要装有 C++ 工作负载的
  Visual Studio 2022 或更新版本；编译时要关闭游戏）。

## 安装

把压缩包里的 `reframework` 文件夹复制到测试版的游戏目录（`...\steamapps\common\MonsterHunterWildsBetatest`）。
压缩包里是 `reframework/autorun/SaveImporterOBT.lua`、`reframework/autorun/SaveImporterOBT/` 文件夹、
`reframework/plugins/BetaSaveImportHelper.dll` 及其许可证声明。

## 使用方法

![存档导入的使用方法](images/how-to.jpg)

1. 启动测试版，停在标题画面。打开 REFramework 菜单（默认按 **Insert**）→ **Script Generated UI** →
   **Save Importer (Ascendance OBT)** → **Open the window**。
2. **找到存档：** 使用默认的 Steam 文件夹，或者选择其他文件夹。这一步会显示存档是否由运行测试版的 Steam 账号保存；如果是另一个账号保存的，模组会转换它的副本。

   ![第 1 步：找到存档](images/step1.jpg)

3. **备份并读取：** 备份测试版存档，导入你的游戏设置并读取猎人。这一步可能需要一两分钟。如果找不到测试版的存档文件夹，请在这里选择。

   ![第 2 步：备份并读取](images/step2.jpg)

4. **选择一名猎人**并**导入**，它会放进测试版存档位 1。提示导入完成后，在标题画面开始游戏就能玩这名猎人。要再导入另一名猎人，请先重新启动测试版。

   ![第 3 步：选择猎人](images/step3.jpg)

截图里猎人和随从的名字都已打码。从 1.0.3 起，窗口不再显示 Steam 账号数字。

窗口底部的 **Details and log** 列出了每一项改动。日志不包含在线 ID 和 Steam 账号数字，可以放心分享。

**手动恢复备份：** 关闭测试版，把 `reframework/data/beta_save_backup/auto_<日期>_<时间>` 里的文件（`remotecache.vdf` 和 `beta_save_folder.txt` 除外）
复制到测试版的存档文件夹。备份里的 `beta_save_folder.txt` 写明了这个文件夹，通常是 `Steam\userdata\<你的 Steam ID>\3065170\remote\win64_save`。

## 已知问题

- 第 2 步可能需要一两分钟，完成之前游戏不会响应。等它完成即可，期间不要点击窗口。
- 用 1.0.0 或 1.0.1 导入后，测试版提示"无法读取猎人简介设定的照片"、进入大厅时崩溃，或者启动时一直黑屏：更新到 1.0.2。
- 如果用 1.0.2 后仍然黑屏，请按上面的方法手动恢复备份，然后用 1.0.2 重新导入。

## 原理

`SaveImporterOBT/import.lua` 开头有完整说明。简单来说：在测试版自带的"旧存档转换为角色存档位"转换器读取存档时，
模组把存档服务指向 `reframework/data/save_import`，从而直接从磁盘读取正式版文件。如果这些文件是另一个 Steam 账号保存的，插件会先把这些副本重新加密为运行测试版的账号所用，并在使用前检查结果。它会暂停存档位写入直到你做出选择，
把你勾选的猎人移到写入测试版存档位 1 时读取的位置，跳过其他存档位，并在写入前修改读到的数据（ID、名字、清理）。测试版再通过正常的存档流程写入结果。

## 更新记录

- **1.0.3：**
  - 可以导入其他 Steam ID 创建的存档。模组会把存档副本转换为运行测试版的 Steam ID 所用，这样就能读取。
  - 测试版存档存放在 Steam 之外时也能使用，例如在 Capcom 关闭 OBT 之后继续游玩。模组会使用游戏实际保存存档的文件夹，或让你选择该文件夹。
    无法备份时，可在二次确认后不备份直接导入。
- **1.0.2：** 移除导入的猎人简介里的照片栏和照片背景。照片不会被复制，所以测试版会提示"无法读取猎人简介设定的照片"，
  也有玩家遇到启动时黑屏或进入大厅时崩溃。模组会在读取存档时，从用 1.0.0 或 1.0.1 导入的猎人身上移除这些照片。
  第 2 步在部分 REFramework 版本上不再因"could not take a reference on a new string"而失败。
  导入完成后可以直接在标题画面开始游戏，不需要重新启动。
- **1.0.1：** 只导入一名猎人，可以来自正式版的任意存档位，放进测试版存档位 1（测试版只有一个猎人存档位）。
  之前是每个勾选的存档位放进测试版里编号相同的存档位。
- **1.0.0：** 首个版本。

## 许可证

[MIT](../LICENSE)。辅助插件的存档转换移植自 Michał Gębicki 的 [MandarinJuice](https://github.com/mi5hmash/MandarinJuice)（MIT 许可证），
插件还使用了 REFramework 的插件 API 头文件（MIT 许可证）。详见 [NOTICE.md](reframework/plugins_src/BetaSaveImportHelper/NOTICE.md)。
