import AppKit
import SwiftUI

struct SongQuizPage:View {
    @EnvironmentObject var m:Home
    @StateObject private var game:SongQuiz
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(quiz:SongQuiz?=nil) {
        _game=StateObject(wrappedValue:quiz ?? SongQuiz())
    }
    var body:some View {
        GeometryReader { area in
            let small=area.size.width<690 || area.size.height<395
            ScrollView(.vertical,showsIndicators:false) {
                VStack(alignment:.leading,spacing:small ? 12:22) {
                    heading
                    if let round=game.round {
                        prompt(round,small:small)
                        choices(round,small:small)
                        footer(round)
                    } else {
                        start(small:small)
                    }
                }
                .frame(maxWidth:810)
                .frame(maxWidth:.infinity,minHeight:area.size.height)
                .padding(.horizontal,2)
            }
        }
        .onChange(of:m.data.volume) {_ in game.updateVolume(m)}
        .onChange(of:m.data.isMuted) {_ in game.updateVolume(m)}
        .onChange(of:m.playing) {if $0 {game.interrupt()}}
        .onChange(of:m.opening) {if $0 {game.interrupt()}}
        .onChange(of:m.currentTrack.id) {_ in game.interrupt()}
        .onChange(of:m.surfaceVisible) {if !$0 {game.stop()}}
        .onChange(of:m.musicDeadline) {game.updateDeadline($0)}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)) { _ in game.stop() }
        .onDisappear {game.finish(m)}
        .musicTarget("quiz.page")
    }

    private var heading:some View {
        HStack(spacing:14) {
            LagoonHeading(title:"猜歌挑战")
            if let round=game.round {
                Text(game.level.label+" · 连胜 \(game.streak[round.player])")
                    .font(.system(size:14,weight:.medium)).foregroundColor(Lagoon.sea)
            }
            Spacer(minLength:0)
            HStack(spacing:6) {
                Image(systemName:"trophy")
                Text("\(game.level.label)最佳连胜  \(game.best(m))")
            }
            .font(.system(size:13,weight:.medium)).foregroundColor(Lagoon.dim)
        }.monospacedDigit().lineLimit(1)
    }

    private var hint:String {
        if !game.message.isEmpty {return game.message}
        if m.opening {return "正在打开歌曲，稍后即可开始。"}
        if m.data.isMuted {return "已静音，按 M 恢复声音。"}
        if m.data.volume==0 {return "音量为零，按 ↑ 调高音量。"}
        return ""
    }

    private func start(small:Bool)->some View {
        HStack(spacing:small ? 20:44) {
            ZStack {
                ForEach(0..<5,id:\.self) { n in
                    Circle().stroke(Lagoon.sea.opacity(0.08+Double(n)*0.05),lineWidth:1)
                        .padding(CGFloat(n)*(small ? 8:11))
                }
                Circle().fill(Lagoon.sea).scaleEffect(0.48)
                Image(systemName:"headphones")
                    .font(.system(size:small ? 32:43,weight:.medium))
                    .foregroundColor(.white)
                Circle().fill(Lagoon.sea).frame(width:8,height:8)
                    .offset(x:small ? 44:65,y:small ? -58:-75)
            }
            .frame(width:small ? 146:198,height:small ? 146:198)
            .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:small ? 14:20) {
                HStack(spacing:8) {
                    ForEach([false,true],id:\.self) { pair in
                        Button(pair ? "双人轮流":"单人挑战") {game.choose(game.level,doubles:pair)}
                            .buttonStyle(LagoonChip(selected:pair==game.doubles))
                            .accessibilityAddTraits(pair==game.doubles ? .isSelected:[])
                    }
                }.disabled(game.loading)
                VStack(alignment:.leading,spacing:7) {
                    Text("听几秒，猜歌名")
                        .font(.system(size:small ? 21:26,weight:.semibold))
                    Text(game.doubles ? "两人交替答题，一题一分，各自累计连胜。":"随机播放本地歌曲片段，从四个歌名中选一个。")
                        .foregroundColor(Lagoon.dim).font(.system(size:13))
                        .fixedSize(horizontal:false,vertical:true)
                }
                HStack(spacing:6) {
                    ForEach(QuizLevel.allCases,id:\.self) { level in
                        Button(level.label) {game.choose(level,doubles:game.doubles)}
                            .buttonStyle(LagoonChip(selected:level==game.level))
                            .accessibilityAddTraits(level==game.level ? .isSelected:[])
                            .musicTarget("quiz.level."+level.rawValue)
                    }
                }.fixedSize().disabled(game.loading)
                HStack(spacing:12) {
                    action(game.loading ? "准备中…":"开始挑战",symbol:"play.fill") {game.next(m)}
                        .disabled(game.loading || m.opening).musicTarget("quiz.start")
                    if game.loading {
                        Button("取消") {game.finish(m)}
                    } else {
                        Text(hint.isEmpty ? "片段不计入听歌记录":hint)
                            .font(.system(size:12.5)).foregroundColor(Lagoon.dim)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
        .padding(.horizontal,small ? 15:32)
        .padding(.vertical,small ? 20:34)
        .background(Color.white.opacity(0.40),in:RoundedRectangle(cornerRadius:22))
        .overlay(RoundedRectangle(cornerRadius:22).strokeBorder(Lagoon.line))
    }

    private func action(_ title:String,symbol:String,perform:@escaping ()->Void)->some View {
        Button(action:perform) {
            HStack(spacing:7) {
                Image(systemName:symbol).font(.system(size:12,weight:.medium))
                Text(title).font(.system(size:14,weight:.semibold))
            }
            .fixedSize().foregroundColor(.white)
            .padding(.horizontal,20).frame(height:38)
            .background(Lagoon.sea,in:Capsule())
        }
    }

    private func prompt(_ round:QuizRound,small:Bool)->some View {
        let revealed=round.picked != nil
        let number=game.answered+(revealed ? 0:1)
        let turn=game.doubles ? " · \(round.player+1) 号":""
        return HStack(spacing:small ? 13:18) {
            Button {
                if game.audible {game.stop()} else {game.replay(m)}
            } label:{
                ZStack {
                    Circle().fill(Lagoon.sea)
                    Image(systemName:game.audible ? "stop.fill":"arrow.counterclockwise")
                        .font(.system(size:20,weight:.semibold)).foregroundColor(.white)
                    if game.audible && !reduceMotion && !m.quietGraphics {
                        QuizSweep(seconds:game.level.seconds)
                    }
                }.frame(width:small ? 48:60,height:small ? 48:60)
            }.disabled(game.loading || m.opening)
                .accessibilityLabel(game.audible ? "停止片段":"重听片段")
                .help(game.audible ? "停止片段":"重听片段").musicTarget("quiz.replay")
            VStack(alignment:.leading,spacing:5) {
                Text("第 \(number) 题"+turn)
                    .font(.system(size:13,weight:.medium)).foregroundColor(Lagoon.dim)
                if revealed {
                    Text((round.correct ? "答对了  ·  ":"答案是  ·  ")+round.song.title)
                        .font(.system(size:small ? 18:21,weight:.semibold))
                        .lineLimit(1).help(round.song.title)
                    Text(round.song.artist).font(.system(size:13)).foregroundColor(Lagoon.dim).lineLimit(1)
                } else {
                    Text(game.audible ? "仔细听，是哪一首？":"选出歌名，或点左侧重听")
                        .font(.system(size:small ? 17:21,weight:.semibold)).lineLimit(1)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            if revealed {
                let label=game.doubles ? "换 \(2-round.player) 号":"下一题"
                action(game.loading ? "准备中…":label,symbol:"arrow.right") {game.next(m)}
                    .disabled(game.loading || m.opening).musicTarget("quiz.next")
            }
        }.frame(height:small ? 78:92)
    }
    private func choices(_ round:QuizRound,small:Bool)->some View {
        VStack(spacing:10) {
            ForEach(0..<2,id:\.self) { row in
                HStack(spacing:10) {
                    ForEach(0..<2,id:\.self) { column in
                        choice(round,at:row*2+column,small:small)
                    }
                }
            }
        }
    }
    private func choice(_ round:QuizRound,at index:Int,small:Bool)->some View {
        let song=round.options[index]
        let right=round.picked != nil && song.id==round.song.id
        let wrong=round.picked==song.id && !right
        let accent=right ? Lagoon.sea:(wrong ? Color(0x993e30):Lagoon.dim)
        let shape=RoundedRectangle(cornerRadius:14,style:.continuous)
        return Button {game.answer(song.id,in:m)} label:{
            HStack(spacing:12) {
                Group {
                    if right || wrong {
                        Image(systemName:right ? "checkmark":"xmark")
                    } else {
                        Text(["A","B","C","D"][index])
                    }
                }.font(.system(size:14,weight:.semibold)).foregroundColor(accent)
                    .frame(width:29,height:29).background(accent.opacity(0.1),in:Circle())
                Text(song.title).font(.system(size:small ? 14:16,weight:.medium))
                    .lineLimit(2).multilineTextAlignment(.leading).foregroundColor(Lagoon.ink)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }.padding(.horizontal,small ? 12:16).frame(height:small ? 64:79)
                .background(right || wrong ? accent.opacity(0.1):Color.white.opacity(0.57),in:shape)
                .overlay(shape.strokeBorder(right || wrong ? accent:Lagoon.line,lineWidth:right ? 1.5:1))
                .contentShape(shape)
        }.buttonStyle(QuizChoiceStyle())
            .allowsHitTesting(round.picked==nil && !game.loading)
            .help(song.title).musicTarget("quiz.answer.\(index)")
    }

    private func footer(_ round:QuizRound)->some View {
        HStack(spacing:12) {
            if game.doubles {
                Text("1 号  \(game.scores[0])   ·   2 号  \(game.scores[1])")
            } else {
                Text("答对 \(game.scores[0]) / \(game.answered) 题")
            }
            Spacer(minLength:4)
            Text(hint).lineLimit(1).foregroundColor(Lagoon.dim)
            Button("结束挑战") {game.finish(m)}.buttonStyle(LagoonChip())
                .musicTarget("quiz.end")
        }.monospacedDigit().font(.system(size:13,weight:.medium))
    }
}

private struct QuizChoiceStyle:ButtonStyle {
    func makeBody(configuration:Configuration)->some View {
        configuration.label.opacity(configuration.isPressed ? 0.63:1)
    }
}

// One finite animation, removed along with its audio source at the end.
private struct QuizSweep:View {
    let seconds:Double
    @State private var fraction:CGFloat=0
    var body:some View {
        Circle().trim(from:0,to:fraction)
            .stroke(Color(0x90e6cb),style:StrokeStyle(lineWidth:3,lineCap:.round))
            .rotationEffect(.degrees(-90)).padding(3)
            .onAppear {withAnimation(.linear(duration:seconds)) {fraction=1}}
    }
}
