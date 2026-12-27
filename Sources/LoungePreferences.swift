import SwiftUI

struct DesktopPreferences:View {
    @ObservedObject var m:Home
    private var compact:Bool {m.parentSize.height<590}
    var body:some View {
        HStack(alignment:.top,spacing:compact ? 24:36) {
            VStack(alignment:.leading,spacing:compact ? 10:16) {
                LagoonHeading(title:"桌面")
                LagoonToggle(title:"灵动岛 · 顶部迷你播放器",detail:"切出应用后，点放大镜或按 ⌃⌥⌘F 搜歌。",value:m.setting(\.island))
                    .musicTarget("prefs.island")
                Divider()
                LagoonToggle(title:"桌面逐字歌词",value:m.setting(\.captions)).musicTarget("prefs.captions")
                Group {
                    LagoonToggle(title:"鼠标穿透",detail:"关闭后可拖动歌词，双击锁定位置。",value:m.setting(\.passClicks))
                    HStack {
                        Text("字号")
                        Slider(value:m.setting(\.captionSize),in:18...42,step:1).accessibilityLabel("桌面歌词字号")
                        Text("\(Int(m.data.extras.captionSize)) pt").monospacedDigit()
                    }
                    HStack {
                        Text("高度")
                        Slider(value:m.setting(\.captionHeight),in:0...1).accessibilityLabel("桌面歌词高度")
                        Button("位置复原") {
                            m.configure {$0.captionX=0.5;$0.captionHeight=0.14}
                        }.buttonStyle(LagoonChip())
                    }
                }.disabled(!m.data.extras.captions).opacity(m.data.extras.captions ? 1:0.6)
                Spacer(minLength:0)
                Text("可在菜单栏的「听歌室」中开关桌面歌词和鼠标穿透。")
                    .font(.system(size:12.5)).foregroundColor(Lagoon.dim)
            }.frame(maxWidth:.infinity)
            Rectangle().fill(Lagoon.line).frame(width:1)
            VStack(alignment:.leading,spacing:compact ? 9:16) {
                LagoonHeading(title:"风景与光线")
                LagoonToggle(title:"歌词影院",detail:"全屏时保留两行歌词，逐字点亮当前句。",value:m.setting(\.cinema))
                LagoonToggle(title:"封面取色",detail:"让玻璃边缘随当前封面变换颜色。",value:m.setting(\.coverLight))
                Divider()
                LagoonToggle(title:"音乐壁纸",detail:"在桌面图标后显示播放背景，退出后恢复。",value:m.setting(\.wallpaper))
                LagoonToggle(title:"切歌换景",detail:"轮换九种内置风景，保留你的动静设置。",value:m.setting(\.autoScene))
                HStack {
                    Text("当前背景").foregroundColor(Lagoon.dim)
                    Spacer()
                    Menu {
                        ForEach(Landscape.allCases) { item in
                            Button(item.title) {m.selectLandscape(item)}
                        }
                    } label:{Text(m.scenery.scene.title)}.frame(width:150)
                }
                Spacer(minLength:0)
                let status=m.quietGraphics ? "省电模式 · 动态背景已暂停":"在全屏和音乐壁纸中随播放轻动"
                Text(status).font(.system(size:12.5)).foregroundColor(Lagoon.dim)
            }.frame(maxWidth:.infinity)
        }.padding(.horizontal,compact ? 6:18).padding(.vertical,compact ? 4:12)
    }
}
