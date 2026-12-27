import Foundation
import AudioToolbox

// For ordinary single-track AAC movies use the original compressed packets
// plus the priming and remainder information. No video or artwork is copied.
enum AACPassthrough {
    enum Problem:Error {case invalid, status(OSStatus)}
    private static func check(_ status:OSStatus)throws {
        if status != noErr {throw Problem.status(status)}
    }
    static func copy(_ file:URL,duration:Double,to output:URL)throws {
        guard file.isFileURL,output.isFileURL,output.pathExtension.lowercased()=="m4a",
              ["mp4","m4v","mov"].contains(file.pathExtension.lowercased()),
              !FileManager.default.fileExists(atPath:output.path) else {throw Problem.invalid}
        var source:AudioFileID?
        try check(AudioFileOpenURL(file as CFURL,.readPermission,0,&source))
        guard let input=source else {throw Problem.invalid}
        defer {AudioFileClose(input)}
        var format=AudioStreamBasicDescription(),size=UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioFileGetProperty(input,kAudioFilePropertyDataFormat,&size,&format))
        guard format.mFormatID==kAudioFormatMPEG4AAC,(1...2).contains(format.mChannelsPerFrame),
              format.mFramesPerPacket>0,format.mSampleRate>0 else {throw Problem.invalid}
        var count:UInt64=0,bound:UInt32=0,table=AudioFilePacketTableInfo()
        size=8
        try check(AudioFileGetProperty(input,kAudioFilePropertyAudioDataPacketCount,&size,&count))
        size=4
        try check(AudioFileGetProperty(input,kAudioFilePropertyPacketSizeUpperBound,&size,&bound))
        size=UInt32(MemoryLayout<AudioFilePacketTableInfo>.size)
        try check(AudioFileGetProperty(input,kAudioFilePropertyPacketTableInfo,&size,&table))
        guard (1...100_000_000).contains(count),(1...131072).contains(bound),
              table.mNumberValidFrames>0,table.mPrimingFrames>=0,table.mRemainderFrames>=0,
              UInt64(table.mNumberValidFrames)+UInt64(table.mPrimingFrames)+UInt64(table.mRemainderFrames)==count*UInt64(format.mFramesPerPacket),
              abs(Double(table.mNumberValidFrames)/format.mSampleRate-duration)<0.08 else {throw Problem.invalid}
        var cookieSize:UInt32=0
        try check(AudioFileGetPropertyInfo(input,kAudioFilePropertyMagicCookieData,&cookieSize,nil))
        guard (1...65536).contains(cookieSize) else {throw Problem.invalid}
        var cookie=[UInt8](repeating:0,count:Int(cookieSize))
        try check(AudioFileGetProperty(input,kAudioFilePropertyMagicCookieData,&cookieSize,&cookie))
        var target:AudioFileID?
        try check(AudioFileCreateWithURL(output as CFURL,kAudioFileM4AType,&format,AudioFileFlags(rawValue:0),&target))
        guard let destination=target else {throw Problem.invalid}
        var open=true
        defer {if open {AudioFileClose(destination)}}
        try check(AudioFileSetProperty(destination,kAudioFilePropertyMagicCookieData,cookieSize,&cookie))
        let chunk=min(256,1048576/Int(bound))
        var buffer=[UInt8](repeating:0,count:Int(bound)*chunk)
        var desc=[AudioStreamPacketDescription](repeating:AudioStreamPacketDescription(),count:chunk)
        var offset:Int64=0
        while offset<Int64(count) {
            try Task.checkCancellation()
            var packets=UInt32(min(Int64(chunk),Int64(count)-offset)),bytes=UInt32(buffer.count)
            try check(AudioFileReadPacketData(input,false,&bytes,&desc,offset,&packets,&buffer))
            guard bytes>0,bytes<=buffer.count,packets>0,packets<=chunk else {throw Problem.invalid}
            var sent=packets
            try check(AudioFileWritePackets(destination,false,bytes,&desc,offset,&sent,&buffer))
            guard sent==packets else {throw Problem.invalid}
            offset+=Int64(sent)
        }
        try check(AudioFileSetProperty(destination,kAudioFilePropertyPacketTableInfo,size,&table))
        open=false
        try check(AudioFileClose(destination))
    }
}
