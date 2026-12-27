import Foundation

// The catalog has no genre field. Use only explicit style hints and the
// listener's own groupings. Never infer a genre from a file type or duration.
struct StarMapChart {
    struct Group {
        var name:String
        var stars:[SongLine]
    }
    var groups=[Group]()
    private(set) var seconds=[String:Double]()
    private var peak:Double=1

    private static let styles:[(String,[String])] = [
        ("电子",["电子","电音","edm","electronic","house music","dubstep","synthwave","techno","trance","future bass","drum and bass"]),
        ("节奏布鲁斯",["节奏布鲁斯","r&b","rnb","r and b"]),
        ("嘻哈",["说唱","嘻哈","hip hop","hiphop","rap","trap"]),
        ("摇滚",["摇滚","金属乐","rock","metal","punk"]),
        ("爵士",["爵士","jazz","swing"]),
        ("古典",["古典","交响曲","classical","concerto","symphony","sonata"]),
        ("民谣",["民谣","folk","country music"]),
        ("轻音乐",["轻音乐","钢琴","纯音乐","instrumental","piano","ambient","lofi","lo fi"]),
        ("原声",["原声","配乐","ost","soundtrack"]),
        ("流行",["流行","pop","kpop","jpop","cpop"]),
        ("混音",["混音","remix","rework","mashup"]),
        ("不插电",["不插电","acoustic","unplugged"])
    ]

    private static func style(_ text:String)->String? {
        let plain=text.lowercased()
        let tokens=" "+plain.split(whereSeparator:{!$0.isLetter && !$0.isNumber && $0 != "&"}).joined(separator:" ")+" "
        for (name,words) in styles {
            if words.contains(where:{ $0.first?.isASCII == false ? plain.contains($0) : tokens.contains(" "+$0+" ") }) {
                return name
            }
        }
        return nil
    }

    init(_ rows:[SongLine], lists:[AlbumList]) {
        let songs=rows.filter(\.canPlay)
        let ids=Set(songs.map(\.id))
        guard !ids.isEmpty else {return}

        // Small playlists give more specific hints than an all-library one.
        var playlist=[String:String](),listStyle=[String:String]()
        var choices=[(String,[String])]()
        for list in lists {
            let members:[String]=list.ids.filter {ids.contains($0)}
            choices.append((list.name,members))
        }
        choices.sort { a,b in
            if a.1.count==b.1.count {return a.0<b.0}
            return a.1.count<b.1.count
        }
        for (name,members) in choices where !members.isEmpty {
            let hint=Self.style(name)
            for id in members {
                if listStyle[id]==nil {listStyle[id]=hint}
                if members.count>1 && members.count<ids.count && playlist[id]==nil {playlist[id]=name}
            }
        }

        var artists=[String:[String]](),artistNames=[String:String]()
        var artistCount=[String:Int](),albumCount=[String:Int]()
        var hints=[String:String](),artistStyle=[String:Set<String>]()
        for song in songs {
            let names=ArtistName.members(song.artist)
            let keys=names.map(TrackMatch.key)
            artists[song.id]=keys
            let hint=Self.style(song.title+" "+song.album) ?? listStyle[song.id]
            hints[song.id]=hint
            for (name,key) in zip(names,keys) where !key.isEmpty {
                artistCount[key,default:0]+=1
                artistNames[key]=name
                if let hint=hint {artistStyle[key,default:[]].insert(hint)}
            }
            if !["","听屿音乐","未知专辑","Unknown Album"].contains(song.album) {
                albumCount[song.album,default:0]+=1
            }
        }

        var buckets=[String:[SongLine]]()
        for song in songs {
            let keys=artists[song.id] ?? []
            let known=Set(keys.flatMap{Array(artistStyle[$0] ?? [])})
            let repeated=keys.filter{(artistCount[$0] ?? 0)>1}.max{ (artistCount[$0] ?? 0)<(artistCount[$1] ?? 0) }
            let name:String
            if let hint=hints[song.id] {name=hint}
            else if known.count==1,let related=known.first {name=related}
            else if let key=repeated,let artist=artistNames[key] {name=artist}
            else if (albumCount[song.album] ?? 0)>1 {name=song.album}
            else if let list=playlist[song.id] {name=list}
            else if song.title.unicodeScalars.contains(where:{(0x4e00...0x9fff).contains($0.value)}) {
                name="汉字歌名"
            } else {name="散星"}
            buckets[name,default:[]].append(song)
        }

        // Cap the number of visible labels, never the number of tracks.
        // Retain small related groups in contiguous sectors of the last field.
        var rest=buckets.removeValue(forKey:"散星") ?? []
        let knownNames=Set(Self.styles.map{$0.0})
        let ranked=buckets.keys.sorted { a,b in
            if knownNames.contains(a) != knownNames.contains(b) {return knownNames.contains(a)}
            let x=buckets[a]?.count ?? 0,y=buckets[b]?.count ?? 0
            return x==y ? a<b:x>y
        }
        for name in ranked {
            guard let stars=buckets[name] else {continue}
            if groups.count<7 && (stars.count>=2 || songs.count<8) {
                groups.append(Group(name:name,stars:stars))
            } else {rest.append(contentsOf:stars)}
        }
        if !rest.isEmpty {groups.append(Group(name:groups.isEmpty ? "本地曲库":"散星",stars:rest))}
        for i in groups.indices {
            groups[i].stars.sort { a,b in
                (a.artist,a.album,a.title,a.id)<(b.artist,b.album,b.title,b.id)
            }
        }
        groups.sort{ $0.stars.count == $1.stars.count ? $0.name<$1.name : $0.stars.count>$1.stars.count }
    }

    mutating func updateTimes(_ times:[String:Double]) {
        seconds=times
        peak=groups.reduce(1) { previous,group in
            group.stars.reduce(previous){max($0,times[$1.id] ?? 0)}
        }
    }
    func brightness(_ id:String)->CGFloat {
        CGFloat(log1p((seconds[id] ?? 0)/40)/log1p(peak/40))
    }

    // Split the atlas by population on its longer axis. A little reserved
    // space per label prevents sparse clusters disappearing on small windows.
    func regions(in rect:CGRect)->[CGRect] {
        let weights=groups.map{CGFloat($0.stars.count+5)}
        func split(_ r:CGRect,_ range:Range<Int>)->[CGRect] {
            guard range.count>1 else {return range.isEmpty ? []:[r]}
            let total=weights[range].reduce(0,+)
            var cut=range.lowerBound+1
            var value=weights[range.lowerBound]
            while cut<range.upperBound-1 && abs(value+weights[cut]-total/2)<abs(value-total/2) {
                value+=weights[cut]
                cut+=1
            }
            let wide=r.width>r.height
            let fraction=min(0.73,max(0.27,value/total))
            let pair=r.divided(atDistance:(wide ? r.width:r.height)*fraction,from:wide ? .minXEdge:.minYEdge)
            return split(pair.slice,range.lowerBound..<cut)+split(pair.remainder,cut..<range.upperBound)
        }
        return split(rect,groups.indices)
    }

    // Golden-angle packing keeps spots distinct. Assign in angular order to
    // keep tracks that share an artist and album together within each region.
    static func offsets(_ count:Int,phase:CGFloat)->[CGPoint] {
        guard count>1 else {return count==1 ? [.zero]:[]}
        let turn=CGFloat.pi*2
        var positions=[(CGFloat,CGPoint)]()
        for i in 0..<count {
            let a=(CGFloat(i)*2.39996323+phase).truncatingRemainder(dividingBy:turn)
            let r=sqrt((CGFloat(i)+0.45)/CGFloat(count))
            positions.append((a,CGPoint(x:r*cos(a),y:r*sin(a))))
        }
        return positions.sorted{$0.0<$1.0}.map{$0.1}
    }
}
