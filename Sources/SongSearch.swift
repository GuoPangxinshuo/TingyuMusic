import Foundation

// Plain matches remain available while the Chinese index is prepared.
// The system transform works entirely on device. Nothing is written to disk.
enum SongSpelling {
    private static let cache:NSCache<NSString,NSString> = {
        let result=NSCache<NSString,NSString>()
        result.countLimit=12_000
        result.totalCostLimit=4*1024*1024
        return result
    }()
    private static let locale=Locale(identifier:"en_US_POSIX")
    private static func field(_ input:String)->String {
        guard !input.isEmpty else {return ""}
        let key=input as NSString
        if let value=cache.object(forKey:key) {return value as String}
        let output:String
        if input.unicodeScalars.contains(where:{(0x3400...0x9FFF).contains($0.value)}) {
            var han=input
            for (term,reading) in [("音乐"," yin yue "),("乐队"," yue dui "),("乐器"," yue qi "),("乐章"," yue zhang "),("重庆"," chong qing ")] {
                if han.contains(term) {han=han.replacingOccurrences(of:term,with:reading)}
            }
            let latin=(han.applyingTransform(.mandarinToLatin,reverse:false) ?? han)
                .folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:locale)
            let words=latin.components(separatedBy:CharacterSet.alphanumerics.inverted).filter{!$0.isEmpty}
            output=words.joined()+" "+String(words.compactMap(\.first))
        } else {output=""}
        cache.setObject(output as NSString,forKey:key,cost:2*(input.utf16.count+output.utf16.count)+64)
        return output
    }
    static func build(_ rows:[String:SongLine],bins:[String:SongLine]) async ->[String:String] {
        var map=[String:String]()
        for set in [rows,bins] {
            for (id,song) in set {
                if Task.isCancelled {return [:]}
                let fields=[field(song.title),field(song.artist),field(song.album)].filter{!$0.isEmpty}
                if !fields.isEmpty {map[id]=fields.joined(separator:" ")}
            }
        }
        return map
    }
}

struct SongQuery {
    let key:String
    private let tokens:[String]
    private let full:String
    init(_ text:String) {
        let words=text.split(whereSeparator:{$0.isWhitespace}).map{TrackMatch.key(String($0))}.filter{!$0.isEmpty}
        self.tokens=words
        self.key=words.joined(separator:" ")
        self.full=words.joined()
    }
    func matches(_ song:SongLine,phonetic:String?)->Bool {
        matches(song.search,phonetic:phonetic)
    }
    func matches(_ search:String,phonetic:String?)->Bool {
        if full.isEmpty || search.contains(full) {return true}
        if full.utf8.count>1 && phonetic?.contains(full)==true {return true}
        guard tokens.count>1 else {return false}
        return tokens.allSatisfy {word in
            search.contains(word) || (word.utf8.count>1 && phonetic?.contains(word)==true)
        }
    }
}
