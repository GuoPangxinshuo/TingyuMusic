import SwiftUI

struct SoundBoard:View {
    @ObservedObject var m:Home
    private var profile:SoundProfile {m.data.extras.sound}
    private var compact:Bool {m.parentSize.height<590}

    var body:some View {
        VStack(alignment:.leading,spacing:compact ? 10:18) {
            HStack(spacing:12) {
                LagoonHeading(title:"均衡器")
                Toggle("启用均衡器",isOn:m.setting(\.sound.enabled)).toggleStyle(.switch)
                    .labelsHidden().controlSize(.small).musicTarget("sound.eq")
                Spacer()
                if profile.headphones != nil {
                    Button("载入耳机曲线") {if let saved=profile.headphones {apply(saved)}}
                        .buttonStyle(LagoonChip())
                        .musicTarget("sound.recall")
                }
                Button {
                    m.configure {$0.sound.headphones=$0.sound.bands}
                    m.toast("已保存这条耳机曲线")
                } label:{Label("保存耳机曲线",systemImage:"headphones")}
                    .buttonStyle(LagoonChip()).musicTarget("sound.save")
            }
            HStack(spacing:7) {
                ForEach(SoundProfile.curves.indices,id:\.self) { index in
                    let preset=SoundProfile.curves[index]
                    Button(preset.0) {apply(preset.1)}
                        .buttonStyle(LagoonChip(selected:preset.1 == profile.bands))
                        .musicTarget("sound.preset.\(index)")
                }
                Spacer()
                Text(profile.enabled ? "双击滑块归零":"选择预设或拖动滑块即可开启")
                    .font(.system(size:12)).foregroundColor(Lagoon.dim)
            }
            FaderBank(m:m)
                .frame(minHeight:158,maxHeight:380)
                .padding(.vertical,compact ? 0:4)
            Rectangle().fill(Lagoon.line).frame(height:1)
            HStack(spacing:32) {
                VStack(spacing:10) {
                    HStack {
                        Text("渐变切歌").font(.system(size:15,weight:.semibold))
                        Spacer()
                        Text(profile.fade==0 ? "关闭":String(format:"%.1f 秒",profile.fade))
                            .font(.system(size:13,weight:.semibold)).monospacedDigit().foregroundColor(Lagoon.sea)
                    }
                    Slider(value:m.setting(\.sound.fade),in:0...8,step:0.5)
                        .accessibilityLabel("自动切歌过渡秒数").musicTarget("sound.fade")
                }
                Rectangle().fill(Lagoon.line).frame(width:1,height:62)
                LagoonToggle(title:"自动音量平衡",detail:"在本机取样，适当调低偏响的歌曲。",value:m.setting(\.sound.leveling))
                    .musicTarget("sound.level")
            }.padding(.vertical,compact ? 1:10)
        }.padding(.horizontal,compact ? 7:22)
    }
    private func apply(_ curve:[Double]) {
        m.configure {
            $0.sound.enabled=true
            $0.sound.bands=curve
        }
    }
}

private struct FaderBank:View {
    @ObservedObject var m:Home
    var body:some View {
        HStack(spacing:0) {
            VStack(spacing:0) {
                Text("+9")
                Spacer()
                Text("0")
                Spacer()
                Text("−9")
            }.frame(width:29).padding(.top,22).padding(.bottom,31)
            GeometryReader { box in
                let count=SoundProfile.names.count
                let width=box.size.width/CGFloat(count)
                let travel=max(18,box.size.height-66)
                ZStack(alignment:.topLeading) {
                    Path { path in
                        for i in 0...6 {
                            let y=29+CGFloat(i)*travel/6
                            path.move(to:CGPoint(x:1,y:y))
                            path.addLine(to:CGPoint(x:box.size.width,y:y))
                        }
                    }.stroke(Lagoon.line,style:StrokeStyle(lineWidth:0.65,dash:[3,4]))
                    response(width:width,travel:travel)
                    HStack(spacing:0) {
                        ForEach(SoundProfile.hertz.indices,id:\.self) { i in
                            fader(i,width:width,travel:travel)
                        }
                    }
                }
            }
            Text("dB").frame(width:30)
        }.font(.system(size:12,weight:.medium)).monospacedDigit().foregroundColor(Lagoon.dim)
    }

    private func response(width:CGFloat,travel:CGFloat)->some View {
        let db=m.data.extras.sound.bands
        return Path { path in
            var previous=CGPoint.zero
            for i in db.indices {
                let p=CGPoint(x:width*(CGFloat(i)+0.5),y:29+travel*CGFloat(9-db[i])/18)
                if i==0 {path.move(to:p)}
                else {
                    let middle=(p.x+previous.x)*0.5
                    path.addCurve(to:p,control1:CGPoint(x:middle,y:previous.y),control2:CGPoint(x:middle,y:p.y))
                }
                previous=p
            }
        }.stroke(Lagoon.sea.opacity(m.data.extras.sound.enabled ? 0.56:0.25),lineWidth:2)
            .allowsHitTesting(false)
    }

    private func fader(_ i:Int,width:CGFloat,travel:CGFloat)->some View {
        let db=m.data.extras.sound.bands[i]
        let y=travel*CGFloat(9-db)/18
        let label=String(format:"%+.1f",db)
        return VStack(spacing:0) {
            Text(db==0 ? "0":label).foregroundColor(Lagoon.sea).frame(height:19)
            ZStack(alignment:.top) {
                Capsule().fill(Lagoon.line).frame(width:4,height:travel+2).padding(.top,9)
                Capsule().fill(Lagoon.sea).frame(width:4,height:abs(y-travel/2)+1)
                    .padding(.top,10+min(y,travel/2))
                Capsule().fill(Color(0xfafffd))
                    .overlay(Capsule().strokeBorder(Lagoon.sea,lineWidth:1.7))
                    .frame(width:26,height:16)
                    .shadow(color:Lagoon.ink.opacity(0.13),radius:2,y:2)
                    .offset(y:y+2)
            }.frame(width:width,height:travel+20,alignment:.top)
             .contentShape(Rectangle())
             .onTapGesture(count:2) {set(i,0)}
             .gesture(DragGesture(minimumDistance:1).onChanged { drag in
                let raw=9-18*(drag.location.y-10)/travel
                set(i,Double((raw*2).rounded())/2)
             })
            Text(SoundProfile.names[i]+" Hz").frame(height:27).foregroundColor(Lagoon.ink)
        }.frame(width:width)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(Text(SoundProfile.names[i]+" Hz"))
        .accessibilityValue(Text(label+" dB"))
        .accessibilityAdjustableAction {step in set(i,db+(step == .increment ? 0.5:-0.5))}
    }
    private func set(_ index:Int,_ db:Double) {
        m.configure {
            $0.sound.bands[index]=max(-9,min(9,db))
            $0.sound.enabled=true
        }
    }
}
