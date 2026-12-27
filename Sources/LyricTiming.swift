import Foundation

// UTF-16 indices match the shaped Core Text run. Each time is relative to
// the row, so calibration, repeated tags and rate changes share one clock.
struct LyricBeat:Equatable {
    var index:Int
    var time:Double
}
enum LyricTiming {
    private static let wordTag=try! NSRegularExpression(pattern:#"<(\d{1,4}):([0-5]?\d)[.:](\d{1,3})>"#)
    private static let yrcLine=try! NSRegularExpression(pattern:#"^\s*\[(\d{1,9}),(\d{1,7})\]"#)
    private static let yrcWord=try! NSRegularExpression(pattern:#"\((\d{1,9}),(\d{1,7}),\d{1,5}\)"#)
    private static func stamp(_ ms:Int)->String {
        String(format:"%02d:%02d.%03d",ms/60000,ms/1000%60,ms%1000)
    }
    // NetEase's plain timed text can have millisecond word durations, including
    // pauses between words. Convert it to enhanced LRC without losing gaps.
    static func normalize(_ text:String)->String {
        guard text.contains("["),text.contains(","),text.contains("("),text.contains(")") else {return text}
        var converted=[String](),budget=0
        for raw in text.components(separatedBy:.newlines) {
            let line=raw.hasPrefix("\u{feff}") ? String(raw.dropFirst()):raw
            let ns=line as NSString
            let all=NSRange(location:0,length:ns.length)
            guard ns.length<=4096,let header=yrcLine.firstMatch(in:line,range:all),
                  let origin=Int(ns.substring(with:header.range(at:1))),origin<600000000 else {
                converted.append(line);continue
            }
            let tokens=yrcWord.matches(in:line,range:all)
            guard !tokens.isEmpty,tokens.count<=360 else {continue}
            var result="["+stamp(origin)+"]",end=origin
            for (i,item) in tokens.enumerated() {
                let from=NSMaxRange(item.range),to=(i+1<tokens.count ? tokens[i+1].range.location:ns.length)
                guard from<=to,let start=Int(ns.substring(with:item.range(at:1))),
                      let duration=Int(ns.substring(with:item.range(at:2))),
                      start>=origin && start-origin<=180000,duration<=180000 else {continue}
                if i==0 || start != end {result+="<"+stamp(start)+">"}
                let value=ns.substring(with:NSRange(location:from,length:to-from))
                end=start+duration;result+=value+"<"+stamp(end)+">"
            }
            budget+=result.utf8.count
            if budget>LyricSheet.limit {return ""}
            converted.append(result)
        }
        return converted.joined(separator:"\n")
    }
    static func parse(_ value:String,origin:Int)->(text:String,beats:[LyricBeat]) {
        guard value.contains("<") else {return (value,[])}
        let ns=value as NSString
        let tags=wordTag.matches(in:value,range:NSRange(location:0,length:ns.length))
        guard !tags.isEmpty else {return (value,[])}
        var result="",points=[LyricBeat](),start=0,broken=false
        for tag in tags {
            result+=ns.substring(with:NSRange(location:start,length:tag.range.location-start))
            start=NSMaxRange(tag.range)
            guard let min=Int(ns.substring(with:tag.range(at:1))),
                  let sec=Int(ns.substring(with:tag.range(at:2))),
                  let fraction=Int((ns.substring(with:tag.range(at:3))+"000").prefix(3)) else {continue}
            let t=Double((min*60+sec)*1000+fraction-origin)/1000
            if t < -0.005 || t>180 || t < (points.last?.time ?? 0)-0.005 {broken=true}
            let point=LyricBeat(index:result.utf16.count,time:max(0,t))
            if point != points.last {points.append(point)}
        }
        result+=ns.substring(from:start)
        let length=result.utf16.count
        let usable = !broken && points.count>1 && points.count<=720 && length<=360 &&
            points.contains{$0.time>0} && points.contains{$0.index>0}
        return (result,usable ? points:[])
    }
}

extension LyricSheet {
    func sweepLength(_ row:LyricCue,trackEnd:Double)->Double {
        let next=row.id+1<cues.count ? cues[row.id+1].time:trackEnd
        let gap=max(0.05,next-row.time)
        if let end=row.beats.last,end.index>=row.text.prefix(while:{$0 != "\n"}).utf16.count,end.time>0 {
            return min(gap,end.time)
        }
        // With line timestamps alone, don't stretch a short final line
        // across a whole instrumental break or the rest of the recording.
        let count=row.text.prefix(while:{$0 != "\n"}).count
        let natural=max(2.4,min(13,Double(count)*0.38))
        let estimate=gap>max(8.5,natural*1.8) ? natural:gap
        return min(gap,max(estimate,(row.beats.last?.time ?? 0)+0.18))
    }
}
