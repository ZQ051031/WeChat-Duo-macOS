<p align="center">
  <img src="assets/WeChat2-Gray.png" width="116" alt="WeChat2 高级灰图标">
</p>

<h1 align="center">WeChat Duo for macOS</h1>
<p align="center">绿色留给主微信，灰色留给 WeChat2。</p>
<p align="center">
  <a href="#快速开始">快速开始</a> ·
  <a href="#更新和回滚">更新和回滚</a> ·
  <a href="https://raw.githubusercontent.com/ZQ051031/WeChat-Duo-macOS/main/assets/WeChat2-Gray.icns">下载灰色 ICNS</a> ·
  <a href="assets/WeChat2-Gray.png">PNG 预览</a>
</p>

在 Mac 上给第二个微信账号做一个有独立名称、图标和 Bundle ID 的应用副本。主微信保持原样，第二份在 Dock 里显示为 **WeChat2**。只创建一个副本，不需要管理员权限，也不安装后台服务。

> 这是非官方工具，不包含微信客户端。它会修改副本并在本机重新签名，副本不再持有腾讯原始签名。系统权限、更新、登录和账号风控可能受影响。建议先用微信自带功能备份重要聊天记录。不要把程序回滚当作聊天记录备份。

## 快速开始

需要 Mac、[官方微信](https://mac.weixin.qq.com/) 和 Xcode 命令行工具。先确认主微信能正常登录。终端执行 `swift --version`，若缺少工具，可运行 `xcode-select --install` 并完成安装。

**1. 获取代码并检查安装位置**

```sh
git clone https://github.com/ZQ051031/WeChat-Duo-macOS.git
cd WeChat-Duo-macOS
swift duo.swift check
```

也可以[下载 ZIP](https://github.com/ZQ051031/WeChat-Duo-macOS/archive/refs/heads/main.zip)，解压后在终端进入包含 `duo.swift` 的目录。下文命令都在这个目录执行。

**2. 创建副本**

```sh
swift duo.swift install
```

**3. 打开灰色微信，扫码登录另一个账号**

```sh
open "$HOME/Applications/Wechat2.app"
```

默认从 `/Applications/WeChat.app` 读取主微信，在个人应用程序目录 `~/Applications` 创建 `Wechat2.app`。也可以在访达按下 `Command + Shift + G`，输入 `~/Applications`，将灰色图标拖到 Dock。程序不会自动启动或登录。

| 命令 | 作用 |
| --- | --- |
| `swift duo.swift check` | 只读显示路径、版本、Bundle ID，并检查签名 |
| `swift duo.swift install` | 首次创建；发现同名应用会停止 |
| `swift duo.swift update` | 用主微信重建副本，保留原副本 ID 和一份程序备份 |
| `swift duo.swift rollback "备份路径"` | 与指定备份交换，再执行一次可换回来 |

## 更新和回滚

先更新主微信，确认它可以登录。正常退出 WeChat2 后运行：

```sh
swift duo.swift update
```

新副本先在安装目录下的隐藏文件夹 `.wechat-duo` 中完成构建、签名和检查。检查通过后，工具用同卷原子交换将旧程序保存为 `UUID.backup`，打印完整路径。每次成功更新都会保留一份，建议定期检查占用的空间。

需要回滚时，退出 WeChat2，使用更新时打印的**具体备份路径**。也可以拖入访达中的备份文件夹，按 `Command + Shift + .` 可显示隐藏文件。

```sh
ls -d "$HOME"/Applications/.wechat-duo/*.backup
# 把下面的 UUID.backup 替换成实际文件名
swift duo.swift rollback "$HOME/Applications/.wechat-duo/UUID.backup"
```

**已经在系统应用程序目录双开？** 先运行 `swift duo.swift check --dir /Applications`。本工具只接管自己创建的副本和 ID 形如 `com.tencent.xinWeChat.dual.数字` 的旧版 `Wechat2.app`。确认路径、版本和来源后，用 `swift duo.swift update --dir /Applications`。回滚时也要加同一个 `--dir`。没有目录写权限时请停止，不要用 sudo。

主微信版本低于副本时，工具拒绝重建。可以先更新主微信，也可以用 `--source "/实际路径/WeChat.app"` 指定一份可信的新版主程序。请勿使用他人重新打包的客户端。严格验签只检查签名完整性，不代表签名者一定是腾讯。

**卸载**：退出 WeChat2，在访达里只把 `Wechat2.app` 移到废纸篓。程序备份、账号数据与主微信是不同的东西，不要为了清理图标删除 `~/Library/Containers`。

## 灰色图标

[下载 ICNS](https://raw.githubusercontent.com/ZQ051031/WeChat-Duo-macOS/main/assets/WeChat2-Gray.icns) · [查看 PNG](assets/WeChat2-Gray.png) · [调色源码](tools/gray.swift) · [图标说明](assets/NOTICE.md)

安装时默认使用仓库内的灰色 ICNS，无需另外运行生成器。如果想用自己安装的微信图标重新生成，可以执行：

```sh
swift tools/gray.swift /Applications/WeChat.app/Contents/Resources/AppIcon.icns "$HOME/Desktop/WeChat2-Gray.icns"
```

工具用 `iconutil` 拆出每个尺寸，保留白色气泡和透明边缘，按亮度映射成略偏冷的灰色，再打包。不会改动源图标或覆盖已有输出。直接替换已签名应用包里的图标会破坏资源签名，因此双开脚本在签名前完成换图标。

## 原理和兼容性

1. 复制本机微信，修改副本的 Bundle ID、应用名和各语言的 `InfoPlist.strings`。默认 ID 是 `com.tencent.xinWeChat.dual.gray`，重建时沿用旧值。
2. 写入灰色图标并移除副本的 `CFBundleIconName`，让它使用 `AppIcon.icns`。
3. 使用 `codesign` 本地临时签名并严格验证；有 `dyld_info` 时额外读取主程序和已知位置的 `wechat.dylib` 的链接信息。工具不修改动态库逻辑，不关闭 Gatekeeper 或 SIP，不读取聊天数据库。

**测试范围**：在 Apple Silicon、macOS 27.2.1 上，以本机已有的 4.1.8.100 主程序为来源，在临时目录完成创建、验签、重建和回滚；另确认现有 4.1.8.100 和 4.1.12.25 两份主进程能同时运行。公开脚本构建的新副本未在全新账号上做登录测试，不代表所有微信或系统版本都兼容。独立 Bundle ID 也不是完整的数据隔离保证。

| 遇到的问题 | 建议 |
| --- | --- |
| 重复安装或错误的目标位置 | 先用 `check`，核对 `/Applications` 和 `~/Applications`。不要在两个位置各装一份。 |
| 图标还是绿色，名字没变 | 确认打开的是新路径。把旧的 Dock 快捷方式移除，再从访达拖入新副本。 |
| 报签名无效、闪退或出现 `dyld` 错误 | 先检查官方主微信。早期 macOS 27 测试版曾遇到特定版本的动态链接问题，优先使用更新的官方客户端。不要关闭系统安全保护。 |
| 提示版本太低或不能登录 | 先确认官方新版可登录，再重建副本。此工具不能解除服务端登录限制。 |

开发者可运行 `zsh tests/smoke.zsh`。测试只构造一个临时应用，覆盖中文路径、本地化、图标、签名、重复安装、错误来源、版本保护、旧 ID 保留和回滚，不会打开微信。

## 致谢与许可

双开思路参考 [MaoTouHU/WeChatMulti-macOS](https://github.com/MaoTouHU/WeChatMulti-macOS)。本仓库使用独立编写的 Swift 实现，不包含上游脚本。

原创代码和文档采用 [MIT 许可证](LICENSE)。微信、WeChat 及原图形的相关权利归相应权利人所有。[灰色图标和预览](assets/NOTICE.md)不在 MIT 授权范围内。本项目与腾讯或微信团队没有隶属关系。
