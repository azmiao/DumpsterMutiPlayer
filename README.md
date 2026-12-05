# DumpsterMultiplayer

《[浣熊模拟器 / Dumpster Gang](https://store.steampowered.com/app/2870790)》Steam Windows 版的 UE4SS Lua Mod。原版支持 1–4 人；本 Mod 让房主按配置创建更大的房间，默认 **16 人，含房主**。

## 安装与使用

1. 退出游戏。若尚未安装 [RE-UE4SS v4.0.0](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0)，按其 [安装文档](https://docs.ue4ss.com/installation-guide.html)把运行时安装到游戏目录下的 `RaccoonGame\Binaries\Win64`。已有 UE4SS 时不要覆盖现有配置。
2. 把本仓库的 `Mods\DumpsterMultiplayer` 文件夹复制到 UE4SS 的 `Mods` 目录（通常是 `RaccoonGame\Binaries\Win64\ue4ss\Mods`）。在现有的 `Mods\mods.txt` 中加入 `DumpsterMultiplayer : 1`。如已装 `Raccoon8` 或 `RaccoonLobbyCap`，先禁用，避免同时修改房间容量或抢占 F8。
3. 按需修改已安装的 `Mods\DumpsterMultiplayer\scripts\config.lua` 中的 `MaxPlayers`，再启动游戏。接受 **4–250** 的整数；`4` 表示原版容量，非法配置会禁用 Mod 并写入日志，不会静默改成其他人数。
4. 从 Steam 启动游戏，停在主菜单按 **F8**。进入大厅后用游戏内的邀请或邀请码邀请朋友。按仅房主安装设计；原版「开始游戏 → 与好友游戏 → 创建」不是本 Mod 的建房入口。

卸载只需退出游戏、移除 `DumpsterMultiplayer` 目录及其 `mods.txt` 条目，无需删除 UE4SS 或其他 Mod。

## 自测

- 先设 `MaxPlayers = 5`。在 `UE4SS.log` 中看 `[DumpsterMultiplayer] CreateLobby(MaxPlayers=...)`，这是游戏实际传给建房函数的人数；如果和请求值不同，日志会同时打印两者。确认 Steam/EOS 对外公布的值仍要看游戏 `OnlineDebug.log` 的 `pub` 和 `MaxPlayers_s`（如果当前构建有输出）。
- 用原版客户端验证第 5 人是否能加入、满员后是否拒绝额外玩家，并一起跑一局，检查出生、任务、撤离、结算和返回大厅。高于 5 人按需逐步增加，实际性能以房主和队友实测为准。
- 房主的 `UE4SS.log` 会记录撤离人数变化（`ESCAPE escaped=… total=…`）和胜利事件发生后的快照（`SETTLEMENT event=win player_states=… escaped=… total=…`）。`player_states` 是服务端玩家状态数组的长度；其余两项是游戏撤离函数返回的已撤离和总人数。它们不代表结算面板行数、战绩写入或失败结算。
- **联机方式诊断：**房主和加入者都安装 Mod，进同一关后各按一次 **F7**。在各自的 `UE4SS.log` 查找 `[DumpsterMultiplayer] NET`。房主 `NM_ListenServer`、加入者 `NM_Client` 表示对局由房主进程运行；`driver` 是当前关卡实际使用的驱动类。若有 `eos_p2p_sockets`，它只表示驱动的 P2P socket 设置；`route=unknown` 表示此日志不能区分直连与中继。加装客户端 Mod 只为采集日志，不是加入房间的要求。
- **250 只是 [Steam 大厅 API](https://partner.steamgames.com/doc/api/ISteamMatchmaking#CreateLobby) 的上限**，不代表游戏或 EOS 能接受同样的人数。本 Mod 不修改任务数据、出生点或结算界面；这些内容可能仍按 4 人设计。
- 建房请求发出后，如果 30 秒内没有进入联机房主地图，Mod 会恢复原上限并允许重试。超时只清理 Mod 状态，不会取消 Steam/EOS 已经收到的请求。

## 开发

Mod 是 Lua 源码，无需编译。使用 [UE4SS Lua API](https://docs.ue4ss.com/guides/creating-a-lua-mod.html)，F8 调用游戏原有的建房事件，房主切换地图时设置 Unreal `GameSession.MaxPlayers`。`OtherMods/` 中两个参考包实际都带有 Lua 脚本；它们只用于核对入口和字段，不随本 Mod 分发。

本地回归：从仓库根目录运行 `lua tests/lobby.lua`（Lua 5.4）。测试覆盖配置、建房、结算与网络诊断，不连接 Steam/EOS。

推送分支会运行 Lua 语法检查和回归测试，并在 GitHub Actions 的 **Artifacts** 生成安装包。发布新版本时，将 tag 指向要发布的提交，例如 `git tag v1.0.0 && git push origin v1.0.0`。tag 构建通过后，同一次构建生成的 `DumpsterMultiplayer.zip` 会发布到对应的 GitHub Release；解压后按上面的步骤安装 `DumpsterMultiplayer` 文件夹。

[MIT 许可证](LICENSE)