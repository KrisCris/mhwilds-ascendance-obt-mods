[English](README.md) | **简体中文**

# 存档导入 Save Importer (Ascendance OBT)

![存档导入](images/cover.jpg)

这是一个用于《怪物猎人 荒野》"Ascendance" 公开测试版（OBT）的 REFramework Lua 模组，附带一个小的 REFramework 插件。
它分四步把正式版存档里的猎人复制到测试版，并且先备份测试版的存档。

**下载：** [SaveImporterOBT-v1.0.0.zip](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/SaveImporterOBT-v1.0.0)

> [!WARNING]
> 第 2 步时游戏可能会无响应，最长约两分钟。请让它继续运行。导入前请先看[已知问题](#已知问题)。

## 功能

- **从正式版复制猎人。** 你勾选的每个正式版存档位会放进测试版里编号相同的存档位。这个测试版存档位里必须已经有猎人。
  没勾选的测试版存档位保留原来的猎人。可以给导入的猎人改名。
- **保留测试版自己的在线 ID。** 导入的猎人沿用测试版猎人的 ID，测试版服务器不会看到正式版的 ID。
- **清除正式版的在线和社交数据：** 最近遇到的猎人、看过的名片、关注和屏蔽列表、任务记录和排行榜里的其他玩家、
  猎团 ID 等服务器数据。你的进度、名片、设置和你自己的任务时间记录都会保留。
- **重置护石引用。** 测试版没有武器护石，遇到不认识的护石会崩溃，所以护石会设为"无护石"。
  测试版画不出来的幻化防具也会重置。
- **先备份。** 第 2 步在改动任何东西之前，把测试版存档复制到
  `reframework/data/beta_save_backup/auto_<日期>_<时间>`，"Cancel and restore my beta saves"可以把它们恢复回去。
- **内容保护。** 安装期间，每次读取存档后都会修复测试版用不了的正式版数据，比如武器护石，
  以及测试版缺少的赛克雷特外观（它们会让测试版在标题画面崩溃）。

导入器只读取正式版的存档文件夹，从不往里面写入。

## 需要

- Steam 上的《怪物猎人 荒野》"Ascendance" 测试版，以及你的正式版存档
  （`Steam\userdata\<你的 Steam ID>\2246340\remote\win64_save` 里的 `data00-1.bin` 和 `data001Slot.bin`）。
- [REFramework](https://github.com/praydog/REFramework)。已在 v1.5.9.1（build 725）上测试。
- 辅助插件 `reframework/plugins/BetaSaveImportHelper.dll`，压缩包里已经带了。它负责打开文件夹选择器、复制存档和备份。
  想从源码编译的话，运行 `reframework/plugins_src/BetaSaveImportHelper/build.cmd`（需要装有 C++ 工作负载的
  Visual Studio 2022 或更新版本；编译时要关闭游戏）。

## 安装

把压缩包里的 `reframework` 文件夹复制到测试版的游戏目录（`...\steamapps\common\MonsterHunterWildsBetatest`）。
压缩包里是 `reframework/autorun/SaveImporterOBT.lua`、`reframework/autorun/SaveImporterOBT/` 文件夹和
`reframework/plugins/BetaSaveImportHelper.dll`。

## 使用方法

![存档导入的使用方法](images/how-to.jpg)

1. 启动测试版，停在标题画面。打开 REFramework 菜单（默认按 **Insert**）→ **Script Generated UI** →
   **Save Importer (Ascendance OBT)** → **Open the window**。
2. **找到存档：** 使用默认的 Steam 文件夹，或者选择其他文件夹。

   ![第 1 步：找到存档](images/step1.jpg)

3. **备份并读取：** 备份测试版存档，导入你的游戏设置并读取猎人。这一步游戏可能会无响应，最长约两分钟，
   见[已知问题](#已知问题)。

   ![第 2 步：备份并读取](images/step2.jpg)

4. **选择猎人**并**导入**。提示导入完成后，退出并重新启动测试版。

   ![第 3 步：选择猎人](images/step3.jpg)

截图里的 Steam 账号数字以及猎人和随从的名字都已打码。

窗口底部的 **Details and log** 列出了每一项改动。日志不包含在线 ID 和 Steam 账号数字，可以放心分享。

## 已知问题

- 第 2 步时游戏可能会无响应，最长约两分钟。请让它继续运行，卡住期间不要点击或拖动导入窗口。
- 如果 Windows 提示要结束程序，不要结束，点那个提示框右上角的 X 关掉它。
- 有一次测试中，游戏在卡住后不久崩溃了（是游戏自带的卡死检测触发的）。猎人数据没有问题。
- 导入器在写入任何东西之前，会把测试版存档备份到 `reframework/data/beta_save_backup/auto_<日期>_<时间>`。
  手动恢复的方法：关闭测试版，把这些文件（`remotecache.vdf` 除外）复制到
  `Steam\userdata\<你的 Steam ID>\3065170\remote\win64_save`。下次启动时 Steam 会上传它们。
- 导入器只读取正式版的存档文件夹，从不往里面写入。
- 它需要辅助 DLL，并且测试版必须停在标题画面。

## 原理

`SaveImporterOBT/import.lua` 开头有完整说明。简单来说：在测试版自带的"旧存档转换为角色存档位"转换器读取存档时，
模组把存档服务指向 `reframework/data/save_import`，从而直接从磁盘读取正式版文件。它会暂停存档位写入直到你做出选择，
跳过你没勾选的存档位，并在每次写入前修改读到的数据（ID、名字、清理）。测试版再通过正常的存档流程写入结果。

## 许可证

[MIT](../LICENSE)
