import SwiftUI
import AppKit

struct SongMapPage:View {
    @EnvironmentObject var m:Home
    @State private var request=StarMapRequest()

    private func tool(_ icon:String,_ title:String,_ action:StarMapRequest.Action,
                      showLabel:Bool=false,available:Bool=true)->some View {
        Button {
            request=StarMapRequest(action:action,number:request.number+1)
        } label:{
            HStack(spacing:6) {
                Image(systemName:icon).font(.system(size:13,weight:.medium))
                if showLabel {Text(title).font(.system(size:13,weight:.medium))}
            }
            .padding(.horizontal,showLabel ? 11:0).frame(minWidth:31,minHeight:31)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).fixedSize().disabled(!available).opacity(available ? 1:0.4)
            .help(title).accessibilityLabel(title).musicTarget("map."+action.rawValue)
    }

    var body:some View {
        let count=m.library.local.count
        VStack(spacing:0) {
            HStack(spacing:10) {
                Image(systemName:"sparkle").foregroundColor(Color(0x82ebe1))
                Text("\(count) 首").font(.system(size:17,weight:.semibold))
                Text("本地可播").font(.system(size:12.5)).foregroundColor(Color(0xb4cbda))
                Spacer(minLength:0)
                if count>0 {
                    tool("scope","定位当前",.locate,showLabel:true,available:m.library.rows[m.currentTrack.id]?.canPlay == true)
                        .foregroundColor(Color(0xa6f1e7))
                        .background(Capsule().fill(Color(0x66eadd).opacity(0.10)))
                    HStack(spacing:3) {
                        tool("minus","缩小",.shrink)
                        tool("plus","放大",.grow)
                        Rectangle().fill(Color.white.opacity(0.23)).frame(width:1,height:14)
                        tool("arrow.up.left.and.arrow.down.right","全图",.reset,showLabel:true)
                    }.padding(.horizontal,4)
                    .background(Capsule().fill(Color.white.opacity(0.075)))
                }
            }.padding(.horizontal,18).frame(height:51)
            if count>0 {
                StarMapHost(m:m,request:request).frame(maxWidth:.infinity,maxHeight:.infinity)
                    .musicTarget("map.sky")
                HStack(spacing:9) {
                    HStack(spacing:5) {
                        ForEach(0..<3,id:\.self) { number in
                            Circle().fill(Color(0x96ede8).opacity(0.55+Double(number)*0.22))
                                .frame(width:CGFloat(4+2*number),height:CGFloat(4+2*number))
                        }
                    }.accessibilityHidden(true)
                    Text("听得越久，星星越亮")
                    Spacer(minLength:4)
                    Text("双指缩放  ·  拖动平移  ·  点星星播放")
                }
                .font(.system(size:12.5)).foregroundColor(Color(0xc5dce9)).lineLimit(1)
                .padding(.horizontal,19).frame(height:37)
            } else {
                VStack(spacing:14) {
                    Text("导入音乐，点亮第一颗星").font(.system(size:17,weight:.medium))
                    Button("导入音乐") {m.pickMusic()}
                        .padding(.horizontal,16).frame(height:34)
                        .background(Capsule().fill(Color.white.opacity(0.13)))
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .foregroundColor(Color(0xf1f9ff))
        .background {
            ZStack {
                LinearGradient(colors:[Color(0x091b35),Color(0x0d2541),Color(0x0b2634)],startPoint:.topLeading,endPoint:.bottomTrailing)
                Image(decorative:Self.nebula,scale:1).resizable().interpolation(.high)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius:20,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:20,style:.continuous)
            .strokeBorder(Color(0x7fa8c1).opacity(0.46),lineWidth:1).allowsHitTesting(false))
    }

    // Painted once. The far field never moves or redraws with a gesture.
    private static let nebula=bitmap(1100,640) { p in
        let c=p.c
        c.setShouldAntialias(true)
        for (x,y,color) in [(200,410,0x146481),(655,230,0x454982),(885,360,0x147077)] {
            let center=CGPoint(x:x,y:y)
            if let light=CGGradient(colorsSpace:pixelSpace,colors:[rgb(color,0.39),rgb(color,0)] as CFArray,locations:[0,1]) {
                c.drawRadialGradient(light,startCenter:center,startRadius:0,endCenter:center,endRadius:292,options:[])
            }
        }
        for i in 1...505 {
            let x=(i*389+i*i*7)%1103, y=(i*41+i*i*29)%641
            let r=i%6==0 ? 1.6:1.1
            p.oval(0xafdefd,Double(x),Double(y),r,r,Double(i%4+1)*0.08)
        }
        c.setLineWidth(0.8)
        c.setStrokeColor(rgb(0x98c5da,0.12))
        c.translateBy(x:560,y:318)
        c.rotate(by:-0.25)
        for radius:CGFloat in [220,236,336] {
            c.strokeEllipse(in:CGRect(x:-660,y:-radius,width:1320,height:2*radius))
        }
    }
}

struct StarMapRequest {
    enum Action:String {case locate,reset,grow,shrink}
    var action:Action = .reset
    var number=0
}

private struct StarMapHost:NSViewRepresentable {
    let m:Home
    let request:StarMapRequest
    func makeNSView(context:Context)->StarMapSurface {StarMapSurface(frame:.zero)}
    func updateNSView(_ view:StarMapSurface,context:Context) {
        view.update(m,request:request)
    }
}
