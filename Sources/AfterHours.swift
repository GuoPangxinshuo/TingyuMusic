import SwiftUI

// New preferences are additive. A missing key means the original, quiet path.
struct SoundProfile: Codable, Equatable {
    static let hertz:[Float] = [32,64,125,250,500,1000,2000,4000,8000,16000]
    static let names = ["32","64","125","250","500","1k","2k","4k","8k","16k"]
    static let curves:[(String,[Double])] = [
        ("平直",Array(repeating:0,count:10)),
        ("人声",[-2,-1,0,-1,0,2,3,2,1,0]),
        ("低音",[4,5,3,1,0,-1,0,0,1,1]),
        ("清亮",[-1,0,0,-1,-1,0,1,2,3,2]),
        ("夜读",[-3,-2,-1,0,1,1,0,-1,-2,-3])
    ]
    var enabled=false
    var leveling=false
    var fade:Double=0
    var bands=curves[0].1
    var headphones:[Double]?
    static func valid(_ db:[Double])->[Double] {
        guard db.count==hertz.count else {return curves[0].1}
        return db.map { min(9,max(-9,$0)) }
    }
    mutating func normalize() {
        fade=min(8,max(0,fade))
        bands=Self.valid(bands)
        headphones=headphones.map(Self.valid)
    }
}

struct AfterHours:Codable,Equatable {
    var sound=SoundProfile()
    var island=false
    var captions=false
    var passClicks=true
    var captionSize:Double=27
    var captionX:Double=0.5
    var captionHeight:Double=0.14
    var cinema=false
    var wallpaper=false
    var autoScene=false
    var coverLight=false
    // Preserved for compatibility. These preferences never trigger audio or desktop actions.
    var musicForStudy=false
    var studyList:String?
    var petDance=false
    var keepsakes=false
    var freshmanYear:Int?
    mutating func normalize() {
        sound.normalize()
        captionX=max(0,min(1,captionX))
        captionHeight=max(0,min(1,captionHeight))
        captionSize=max(18,min(42,captionSize))
        if let y=freshmanYear,!(1900...9996).contains(y) {freshmanYear=nil}
    }
}
extension RoomState {
    var extras:AfterHours {
        get {afterHours ?? AfterHours()}
        set {afterHours=newValue}
    }
}
enum LoungePage:String, CaseIterable, Identifiable {
    case artist="歌手主页",radio="私人电台",quiz="猜歌挑战",map="音乐地图",capsule="时光胶囊"
    case calendar="那天我在听",sound="调音台",desktop="桌面与全屏"
    var id:String {rawValue}
}
extension Home {
    func configure(_ change:(inout AfterHours)->Void) {
        var settings=data.extras
        change(&settings)
        settings.normalize()
        guard data.extras != settings else {return}
        data.extras=settings
    }
    func setting<Value>(_ key:WritableKeyPath<AfterHours,Value>)->Binding<Value> {
        Binding(get:{self.data.extras[keyPath:key]},set:{ v in self.configure{$0[keyPath:key]=v} })
    }
}

