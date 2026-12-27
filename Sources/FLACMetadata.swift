import Foundation

// Some Ventura AVURLAssets provide a playable FLAC with an empty
// commonMetadata array. Read only the standard FLAC metadata blocks.
// Audio frames never enter memory here, even for high sample rates.
struct FLACMetadata {
    var title="",artist="",album=""
    var picture:Data?
    var netEaseID:String?,lyrics:Data?
    var bits=0,rate=0
    private var front=false
    var containsPicture=false
    private static let maxHeader=32*1024*1024

    private struct Buffer {
        let data:Data
        var offset=0
        mutating func read(_ n:Int)->Data? {
            guard n>=0,offset<=data.count,n<=data.count-offset else {return nil}
            defer{offset+=n}
            return data.subdata(in:offset..<(offset+n))
        }
        mutating func number(little:Bool=false)->Int? {
            guard offset+4<=data.count else {return nil}
            var n=0
            for x in 0..<4 {n=(n<<8) | Int(data[offset+(little ? 3-x:x)])}
            offset+=4
            return n
        }
    }
    private mutating func tags(_ bytes:Data,attachments:Bool) {
        var b=Buffer(data:bytes)
        guard let skip=b.number(little:true),skip<=bytes.count-4 else {return}
        b.offset+=skip
        guard let n=b.number(little:true),n<=8192 else {return}
        var artists=[String]()
        for _ in 0..<n {
            guard let length=b.number(little:true),length<=bytes.count-b.offset else {break}
            if length>(attachments ? LyricSheet.limit:8192) {b.offset+=length;continue}
            guard let tag=b.read(length),let text=String(data:tag,encoding:.utf8),
                  let sep=text.firstIndex(of:"=") else {continue}
            let field=text[..<sep].uppercased()
            if attachments {
                let key=field.filter{$0.isLetter || $0.isNumber}
                let value=String(text[text.index(after:sep)...]).trimmingCharacters(in:.whitespacesAndNewlines)
                if ["NETEASEMUSICID","NETEASEID","NETEASESONGID","NETEASETRACKID","MUSIC163ID"].contains(key),plainDigits(value) {
                    netEaseID=value
                }
                if ["LYRICS","LYRIC","SYNCEDLYRICS","UNSYNCEDLYRICS","UNSYNCHRONIZEDLYRICS"].contains(key),!value.isEmpty {
                    let data=Data(value.utf8),sheet=LyricSheet.read(data)
                    if sheet.hasText && (lyrics==nil || !sheet.cues.isEmpty) {lyrics=data}
                    continue
                }
            }
            if length>8192 {continue}
            let value=String(text[text.index(after:sep)...]).components(separatedBy:.controlCharacters)
                .joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
            if value.isEmpty {continue}
            switch field {
            case "TITLE": if title.isEmpty {title=String(value.prefix(240))}
            case "ALBUM": if album.isEmpty {album=String(value.prefix(240))}
            case "ARTIST": if artists.count<12 && !artists.contains(value){artists.append(value)}
            default:break
            }
        }
        if !artists.isEmpty {artist=String(artists.joined(separator:" / ").prefix(220))}
    }
    private mutating func sleeve(_ bytes:Data) {
        var b=Buffer(data:bytes)
        guard let type=b.number(),let n=b.number(),n<=256,let mime=b.read(n),
              String(data:mime,encoding:.ascii) != "-->",let desc=b.number(),desc<=bytes.count-b.offset else {return}
        b.offset+=desc
        b.offset+=16 // image dimensions, bit depth and palette size
        guard let size=b.number(),size>0,size<=16*1024*1024,let art=b.read(size) else {return}
        if type==3 || picture==nil {picture=art;front=type==3}
    }
    static func read(_ file:URL,artwork:Bool=false,attachments:Bool=false)->Self? {
        guard file.isFileURL,file.pathExtension.lowercased()=="flac",
              let attr=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              attr.isRegularFile==true,attr.isSymbolicLink==false,let size=attr.fileSize,size>8,
              let input=try? FileHandle(forReadingFrom:file) else {return nil}
        defer {try? input.close()}
        var m=FLACMetadata(),position=4
        do {
            guard try input.read(upToCount:4)==Data("fLaC".utf8) else {return nil}
            for i in 0..<512 {
                if Task.isCancelled {return nil}
                guard let header=try input.read(upToCount:4),header.count==4 else {return nil}
                let tag=header[0]&127
                let length=Int(header[1])<<16 | Int(header[2])<<8 | Int(header[3])
                position+=length+4
                guard position<=min(size,maxHeader),tag != 127 else {return nil}
                if i==0 && (tag != 0 || length != 34) {return nil}
                if tag==6 && length>32 {m.containsPicture=true}
                if tag==0 || (tag==4 && length<=2*1024*1024) || (tag==6 && artwork && !m.front) {
                    guard length>0,let data=try input.read(upToCount:length),data.count==length else {return nil}
                    if tag==0 && length==34 {
                        m.rate=(Int(data[10])<<12) | (Int(data[11])<<4) | Int(data[12]>>4)
                        m.bits=(Int(data[12]&1)<<4 | Int(data[13]>>4))+1
                    } else if tag==4 {m.tags(data,attachments:attachments)}
                    else if tag==6 {m.sleeve(data)}
                } else {
                    try input.seek(toOffset:UInt64(position))
                }
                if header[0]&128 != 0 || (!artwork && !attachments && tag==4) || (m.front && !m.title.isEmpty) {return m}
            }
        } catch {return nil}
        return nil
    }
}
