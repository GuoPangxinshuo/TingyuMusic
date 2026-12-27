import Foundation
import Darwin

// Compare regular files in bounded reads, even if Foundation would choose very
// small reads. One pair of buffers is reused for the whole organization pass.
final class OrganizerComparison {
    private let chunk = 2 * 1024 * 1024
    private lazy var first = [UInt8](repeating:0,count:chunk)
    private lazy var second = [UInt8](repeating:0,count:chunk)
    private var lastUpdate = ProcessInfo.processInfo.systemUptime
    private let progress:@Sendable (String,Int)->Void

    init(progress:@escaping @Sendable (String,Int)->Void = {_,_ in}) {
        self.progress=progress
    }
    struct Changed:LocalizedError {
        let name:String
        var errorDescription:String? { "文件仍在变化，请稍后重试："+name }
    }
    private func openRegular(_ url:URL) throws -> Int32 {
        let fd=Darwin.open(url.path,O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)}
        return fd
    }
    private func info(_ fd:Int32) throws -> stat {
        var s=stat()
        guard fstat(fd,&s)==0 else {throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)}
        guard (s.st_mode & S_IFMT)==S_IFREG else {throw CocoaError(.fileReadUnsupportedScheme)}
        return s
    }
    private static func stable(_ a:stat,_ b:stat) -> Bool {
        a.st_size==b.st_size && a.st_ino==b.st_ino && a.st_dev==b.st_dev &&
        a.st_mtimespec.tv_sec==b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec==b.st_mtimespec.tv_nsec &&
        a.st_ctimespec.tv_sec==b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec==b.st_ctimespec.tv_nsec
    }
    private static func fill(_ fd:Int32,_ buffer:UnsafeMutableRawPointer,_ count:Int,at pos:off_t) throws {
        var n=0
        while n<count {
            try Task.checkCancellation()
            let r=Darwin.pread(fd,buffer.advanced(by:n),count-n,pos+off_t(n))
            if r<0 && errno==EINTR {continue}
            guard r>0 else {
                if r==0 {throw CocoaError(.fileReadCorruptFile)}
                throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)
            }
            n+=r
        }
    }
    func equal(_ url:URL,_ target:URL) throws -> Bool {
        try Task.checkCancellation()
        let a=try openRegular(url)
        defer {Darwin.close(a)}
        let b=try openRegular(target)
        defer {Darwin.close(b)}
        let x=try info(a),y=try info(b)
        guard x.st_size==y.st_size else {return false}
        var pos:off_t=0
        while pos<x.st_size {
            let count=min(chunk,Int(x.st_size-pos))
            let match=try first.withUnsafeMutableBytes { lhs in
                try second.withUnsafeMutableBytes { rhs in
                    try Self.fill(a,lhs.baseAddress!,count,at:pos)
                    try Self.fill(b,rhs.baseAddress!,count,at:pos)
                    return memcmp(lhs.baseAddress!,rhs.baseAddress!,count)==0
                }
            }
            if !match {return false}
            pos+=off_t(count)
            let now=ProcessInfo.processInfo.systemUptime
            if now-lastUpdate>=0.18 {
                lastUpdate=now
                progress(url.lastPathComponent,min(99,Int(100*Double(pos)/Double(x.st_size))))
            }
        }
        try Task.checkCancellation()
        guard Self.stable(x,try info(a)),Self.stable(y,try info(b)) else {
            throw Changed(name:url.lastPathComponent)
        }
        return true
    }
}
