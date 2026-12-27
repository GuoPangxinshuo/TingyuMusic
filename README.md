# 听屿音乐 · Tingyu Music

一款为 Intel Mac 设计的本地音乐播放器。用封面墙或横排唱片浏览专辑，点开封面就能看逐字歌词。切到其他应用时，可以通过屏幕顶部的小播放器切歌、搜索和显示桌面歌词。

![听屿音乐的晴海灯塔背景](Assets/Horizon.png)

## 快速开始

在 macOS 13 或更新系统上，安装带 Swift 和 macOS SDK 的 Xcode 命令行工具，在项目根目录执行以下命令。

```sh
bash build.command
open "build/听屿音乐.app"
```

当前版本为 **2.5.2**，构建目标是 `x86_64-apple-macosx13.0`。公开版不附带歌曲。首次使用请点「导入音乐」选择自己的音频。按空格播放或暂停，按左右方向键切歌，上下方向键调音量，按 ⇧⌘K 收放侧栏。

## 项目结构

| 路径 | 用途 |
| --- | --- |
| [Sources](Sources) | SwiftUI 和 AppKit 界面、播放器、曲库和导入逻辑 |
| [Assets](Assets) · [Artwork](Artwork) | 图标、插画、风景照片与无声背景片段 |
| [Tools](Tools) | 图标制作工具与离线风景渲染工具 |
| [Tests](Tests) | 曲库迁移、封面、侧栏、桌面歌词和动效等检查 |
| [Extras/Organizer](Extras/Organizer) | 独立的早期 Python 整理工具、测试与 Swift 启动器 |
| [Extras/FolderButton](Extras/FolderButton) | 双击打开桌面「2」文件夹的示例按钮 |

## 使用前须知

- 曲库保存在 `~/Library/Application Support/AfterSchool/`。旧版用户建议先备份这个目录。请勿同时运行两个版本。
- 设置里可关闭自动联网匹配。启用时会用歌曲名称、歌手或歌曲编号查询封面和歌词。
- 侧栏「整理音乐」会在副本核对及导入成功后将符合条件的下载原件移入废纸篓。首次使用建议先用普通导入熟悉曲库。
- `Extras/Organizer` 是独立旧工具。它会直接删除部分已核对的来源文件，启动器调用 `~/tingyu`。构建和运行主播放器均不需要执行它。
- 图像和视频的来源与制作方式见 [素材说明](Art.md) 和 [摄影署名](Assets/Scenery/Credits.txt)。

## 检查

运行 `bash test.command` 在独立目录检查存档迁移。部分交互测试依赖本地音频样本，脚本会标明跳过的检查。可通过 `TIDE_TEST_PROFILE` 指向单独准备的测试曲库副本。请勿提交测试曲库、个人歌曲、歌词或存档。

[完整使用说明与版本记录](Guide.md)
