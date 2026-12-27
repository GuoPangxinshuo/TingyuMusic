import Foundation

enum TrackMatch {
    private static let locale=Locale(identifier:"en_US_POSIX")
    static func key(_ s:String)->String {
        let folded=s.folding(options:[.widthInsensitive,.diacriticInsensitive,.caseInsensitive],locale:locale)
        return String(folded.unicodeScalars.filter {CharacterSet.alphanumerics.contains($0)})
    }
    static func pair(_ title:String,_ artist:String)->String {key(title)+"|"+key(artist)}
    static func artists(_ text:String)->[String] {
        text.components(separatedBy:CharacterSet(charactersIn:"/、,，&;")).map(key).filter{!$0.isEmpty}
    }
    // Require the title and a common performer; a substring of the title
    // alone would pair live versions, remixes and covers incorrectly.
    static func sameTitle(_ t1:String,_ t2:String)->Bool {
        guard !t1.isEmpty,!t2.isEmpty else {return false}
        let lhs=key(t1)
        return lhs.isEmpty ? t1==t2:lhs==key(t2)
    }
    static func albumsAgree(_ first:String?,_ second:String)->Bool {
        guard let first=first,!first.isEmpty,!second.isEmpty else {return true}
        return sameTitle(first,second)
    }
    static func equal(_ t1:String,_ a1:String,_ t2:String,_ a2:String)->Bool {
        guard sameTitle(t1,t2) else {return false}
        let first=Set(artists(a1)),second=Set(artists(a2))
        return !first.isEmpty && !first.isDisjoint(with:second)
    }
    static func nameMatches(_ file:String,_ item:CatalogSong)->Bool {
        let parts=AudioImport.parts((file as NSString).deletingPathExtension)
        return equal(parts.title,parts.artist,item.title,item.artist)
    }
    // Keep punctuation in filenames. A normalized title such as "///"
    // can otherwise be empty, and a remix must not replace another cut.
    static func stem(_ name:String)->String {
        (name as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping.lowercased(with:locale)
    }
    static func matched(_ local:LocalRecord,_ item:CatalogSong)->Bool {
        if let file=local.originalName {
            if file==item.fileName {return true}
            if let original=item.protectedName,abs(local.duration-item.seconds)<2.25,
               AudioImport.audioTypes.contains((file as NSString).pathExtension.lowercased()),
               !stem(file).isEmpty,stem(file)==stem(original) {return true}
        }
        // Without an explicit source match, identical names on a compilation
        // and a single are insufficient evidence for replacing either edition.
        guard albumsAgree(local.album,item.album) else {return false}
        if let file=local.originalName {
            let video=AudioImport.otherTypes.contains((file as NSString).pathExtension.lowercased())
            if (video || abs(local.duration-item.seconds)<2.25) && nameMatches(file,item) {return true}
        }
        return abs(local.duration-item.seconds)<2.25 && equal(local.title,local.artist ?? "",item.title,item.artist)
    }
}


struct CatalogLookup {
    let titles:[String:[CatalogSong]]
    let names:[String:CatalogSong]
    private let stems:[String:[CatalogSong]]
    init(_ cloud:[CatalogSong]) {
        titles=Dictionary(grouping:cloud,by:{TrackMatch.key($0.title)})
        stems=Dictionary(grouping:cloud.filter{$0.protectedName != nil},by:{TrackMatch.stem($0.protectedName ?? "")})
        names=Dictionary(cloud.compactMap{item -> (String,CatalogSong)? in
            if let name=item.fileName ?? item.protectedName {return (name,item)}
            return nil
        },uniquingKeysWith:{x,_ in x})
    }
    func matches(_ file:LocalRecord)->[CatalogSong] {
        let title=TrackMatch.key(file.title)
        var candidates=titles[title] ?? []
        if let name=file.originalName {
            if let exact=names[name] {candidates.append(exact)}
            candidates.append(contentsOf:stems[TrackMatch.stem(name)] ?? [])
            let parsed=AudioImport.parts((name as NSString).deletingPathExtension)
            let key=TrackMatch.key(parsed.title)
            if key != title {candidates.append(contentsOf:titles[key] ?? [])}
        }
        return candidates.filter{TrackMatch.matched(file,$0)}
    }
}
