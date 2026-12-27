# 听屿音乐 2.5.2 设计与素材

## 晴空与飞鸟

应用图标采用 ImageGen 创作的原创插画 `Artwork/Gull.png`。蓝色天空下是一只白色飞鸟，地平线附近留出云层与反光海面。运行下面的命令可从原图生成不同尺寸的 Dock 图标。

```sh
mkdir -p build
xcrun swift Tools/DockIcon.swift build/Tide.iconset
iconutil -c icns build/Tide.iconset -o Assets/Tide.icns
```

## 侧栏玻璃

首页把 `Assets/Horizon.png` 的整幅海景画在内容与侧栏下方，收放侧栏时照片保持原位。侧栏从已解码的小图左侧分段估算亮度，给亮云和海面施加不同深度的海蓝底色。强弱分为三档，只改变色层的透明度。圆角边缘的静态折射图由后台任务生成并缓存，不需要录屏、全屏模糊或逐帧采样。提高对比度或降低透明度时，改用深色实底。

`Horizon.png` 为 ImageGen 绘制的晴海灯塔。像素海湾和歌单备用封面分别来自项目保留的 `BayThemes.png`、`RecordSleeves.png`。

## 动态背景

海景以 `Artwork/CoastPlate.png` 为底图。海鸟的躯干由渐变的横截面构成，双翼有独立的肩、腕及外侧飞羽。离线渲染时，鸟群沿不同的空间轨迹振翅、滑翔，近岸有碎浪和浅水倒影。海景短片为 26 秒、每秒 30 帧，另外五段风景为 12 秒、每秒 20 帧。所有片段只含一条 H.264 画面轨。

播放用的文件已在 `Assets/Seabirds/Coast.mp4` 和 `Assets/Scenery/*.mp4`。普通编译直接打包。需要重新制作时，在项目根目录下运行以下命令。下列命令输出到新的临时目录，原资源保留。

```sh
out="$(mktemp -d)"
xcrun clang++ -std=c++17 -O1 -fobjc-arc Tools/CoastFlight.mm \
  -framework Foundation -framework AVFoundation -framework Metal -framework MetalKit \
  -framework ImageIO -framework CoreGraphics -framework CoreVideo -framework CoreMedia -o "$out/flight"
nice -n 18 "$out/flight" movie "$out/Coast.mp4" 0 shore
for scene in road meadow lake clouds sunset; do
  nice -n 18 "$out/flight" movie "$out/$scene.mp4" 0 "$scene"
done
```

星空、列车和像素海湾由 `SongWallpaper.swift` 里的 Core Animation 图层呈现。个人照片在 `SceneryViews.swift` 中只改变显示取景，不创建视频文件。

## 风景照片

摄影作品与出处见应用资源 `Scenery/Credits.txt`。原始摄影资料如下。


追着海风  /  Raimond Klavins  /  Unsplash
https://unsplash.com/photos/flock-of-birds-flying-over-the-sea-during-daytime-eOUnf2ENgbM

雪山公路  /  Andrew Maranta  /  Unsplash
https://unsplash.com/photos/gray-asphalt-road-in-front-of-snow-mountains-B2VX3_YEeos

夏日草坡  /  Se. Tsuchiya  /  Unsplash
https://unsplash.com/photos/green-grass-field-under-blue-sky-and-white-clouds-during-daytime-SVVKbAy5CDc

松林蓝湖  /  Andrew Svk  /  Unsplash
https://unsplash.com/photos/a-blue-lake-surrounded-by-mountains-and-trees-00VPCxkLBbo

山间云海  /  David Zieglgänsberger  /  Unsplash
https://unsplash.com/photos/mountain-peak-overlooks-a-sea-of-clouds-at-sunrise-RGb7etqEFbU

落日余温  /  Simon Infanger  /  Unsplash  /  使用 ImageGen 重新绘制暗部与光照
https://unsplash.com/photos/seashore-during-golden-hour-633LVGf42wg

银河来信  /  Dns Dgn  /  Unsplash
https://unsplash.com/photos/milky-way-on-mountains-9wH624ALFQA

Unsplash License
https://unsplash.com/license
