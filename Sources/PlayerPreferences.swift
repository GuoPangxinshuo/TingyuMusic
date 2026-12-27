import SwiftUI
import AppKit

struct PlayerPreferences:View {
    @ObservedObject var m:Home
    @AppStorage("navigation.depth") private var tone = 1
    private let accent=Color(0xb9f2ff)
    private var fixed:Binding<Bool> {
        Binding(get:{m.pinned},set:{ on in
            m.pinned=on
            m.scene?.window?.level=on ? .floating:.normal
        })
    }
    private var web:Binding<Bool> {
        Binding(get:{m.automaticMatching},set:{m.setAutomaticMatching($0)})
    }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Glyph("gearshape",20).foregroundColor(accent)
                Text("播放设置").font(.system(size:20,weight:.semibold))
                Spacer()
                Tool("xmark","返回首页",15){m.open(nil)}.musicTarget("preferences.close")
            }.padding(.bottom,14)
            line("photo","首页背景") {HomeStyleMenu(m:m)}
            line("sidebar.left","侧栏玻璃") {
                HStack(spacing:4) {
                    ForEach(0..<3,id:\.self){option in
                        Button {tone=option} label:{
                            Text(["清透","适中","深色"][option])
                                .font(.system(size:13,weight:tone == option ? .semibold:.regular))
                                .foregroundColor(tone == option ? accent:.white)
                                .frame(width:56,height:28)
                                .background(Capsule().fill(.white.opacity(tone == option ? 0.16:0)))
                        }.musicTarget("tint."+String(option))
                    }
                }.padding(3).overlay(Capsule().strokeBorder(.white.opacity(0.27)))
            }
            divider
            line("battery.75","省电模式") {control($m.data.low,"省电模式")}
            line("pin","窗口置顶") {control(fixed,"窗口置顶")}
            line("network","导入时联网匹配封面和歌词") {control(web,"联网匹配")}
            divider
            HStack {
                jump("slider.horizontal.3","调音台",.sound)
                Spacer()
                jump("macwindow","桌面与全屏",.desktop)
                Spacer()
                jump("photo.on.rectangle","听歌背景",.scene)
            }.padding(.vertical,8)
            HStack {
                Text("听屿音乐  2.3").foregroundColor(.paperDim)
                Spacer()
                Menu("音乐库备份") {
                    Button("打开存档文件夹",action:m.showSaves)
                    Button("导出备份…",action:m.exportBackup)
                    Button("恢复备份…",action:m.chooseBackup).disabled(!m.canRestore)
                }.menuStyle(.borderlessButton).fixedSize()
            }.font(.system(size:12)).padding(.top,10)
        }
        .padding(.horizontal,24).padding(.vertical,20).frame(width:476)
        .background(RoundedRectangle(cornerRadius:23,style:.continuous).fill(Color(0x031e36).opacity(0.51)))
        .sheetSurface(23)
    }

    private var divider:some View {
        Rectangle().fill(.white.opacity(0.20)).frame(height:1).padding(.vertical,8)
    }
    private func control(_ setting:Binding<Bool>,_ name:String)->some View {
        Toggle(name,isOn:setting).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Color(0x008590))
    }
    private func line<T:View>(_ icon:String,_ name:String,@ViewBuilder content:()->T)->some View {
        HStack(spacing:10) {
            Glyph(icon,15).foregroundColor(accent).frame(width:21)
            Text(name).font(.system(size:14,weight:.medium))
            Spacer()
            content()
        }.frame(height:42)
    }
    private func jump(_ icon:String,_ name:String,_ target:DirectoryItem)->some View {
        Button {m.visit(target)} label:{
            HStack(spacing:6) {
                Glyph(icon,14)
                Text(name).font(.system(size:13,weight:.medium))
            }.foregroundColor(accent).padding(.horizontal,4).frame(height:30)
        }.disabled(m.directoryRestriction(target) != nil)
    }
}

