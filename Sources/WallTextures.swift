import AppKit
import CoreText
import Metal
import Accelerate

// Construct once on the main thread for AppKit symbols. Only the serial
// Metal renderer uses the scratch bitmap, font runs and caches afterwards.
final class WallTextures {
    let icons:MTLTexture
    private let device:MTLDevice
    private let sleeves:[CGImage]
    private var defaults:[MTLTexture?]
    private let blankArt:MTLTexture
    private let blankWords:MTLTexture
    private let mask:CGContext

    private final class Cover {
        // Hold the source for as long as its address is a lookup key.
        let source:CGImage
        let texture:MTLTexture
        init(_ source:CGImage,_ texture:MTLTexture) {
            self.source=source;self.texture=texture
        }
    }
    private let covers=NSCache<NSValue,Cover>()
    private struct Caption:Hashable {
        let title,artist:String
    }
    private var labels=[Caption:MTLTexture]()
    private var order=[Caption]()
    private var oldest=0
    private let titleFont=NSFont.systemFont(ofSize:20,weight:.semibold)
    private let artistFont=NSFont.systemFont(ofSize:15,weight:.medium)
    private lazy var titleDots=line("…",titleFont)
    private lazy var artistDots=line("…",artistFont)

    init?(device:MTLDevice) {
        guard let icons=Self.symbols(device),
              let pixel=Self.colorBitmap(1,1),
              let blankArt=Self.upload(device,pixel,.bgra8Unorm),
              let mask=CGContext(data:nil,width:424,height:116,bitsPerComponent:8,bytesPerRow:448,
                                 space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
              let blankWords=Self.upload(device,mask,.r8Unorm) else {return nil}
        self.device=device;self.icons=icons
        self.blankArt=blankArt;self.blankWords=blankWords
        self.mask=mask
        mask.scaleBy(x:2,y:2)
        mask.setShouldSmoothFonts(false)
        mask.setFillColor(gray:1,alpha:1)
        sleeves=RecordArt.sleeves
        defaults=Array(repeating:nil,count:sleeves.count)
        covers.countLimit=320
        covers.totalCostLimit=72*1024*1024
    }

    private static func colorBitmap(_ w:Int,_ h:Int)->CGContext? {
        let info=CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                         space:pixelSpace,bitmapInfo:info)
    }

    private static func upload(_ device:MTLDevice,_ bitmap:CGContext,_ format:MTLPixelFormat)->MTLTexture? {
        guard let pixels=bitmap.data else {return nil}
        return upload(device,pixels,bitmap.width,bitmap.height,bitmap.bytesPerRow,format)
    }

    private static func upload(_ device:MTLDevice,_ pixels:UnsafeRawPointer,_ w:Int,_ h:Int,
                               _ stride:Int,_ format:MTLPixelFormat)->MTLTexture? {
        let spec=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
        spec.usage = .shaderRead
        guard let texture=device.makeTexture(descriptor:spec) else {return nil}
        texture.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:pixels,bytesPerRow:stride)
        return texture
    }

    private static func symbols(_ device:MTLDevice)->MTLTexture? {
        let names=["play.fill","pause.fill","as.record","link","arrow.up.right","hourglass","as.heart","as.liked"]
        guard let c=colorBitmap(names.count*64,64) else {return nil}
        c.interpolationQuality = .high
        for (i,name) in names.enumerated() {
            guard let symbol=RowStyle.icon(name,38,.white),
                  let image=symbol.cgImage(forProposedRect:nil,context:nil,hints:nil) else {return nil}
            let scale=60/CGFloat(max(image.width,image.height))
            let w=(CGFloat(image.width)*scale).rounded(),h=(CGFloat(image.height)*scale).rounded()
            c.draw(image,in:CGRect(x:CGFloat(i*64)+(64-w)/2,y:(64-h)/2,width:w,height:h))
        }
        return upload(device,c,.bgra8Unorm)
    }

    private func uploadArt(_ image:CGImage)->MTLTexture? {
        // ImageIO thumbnails are often ARGB or RGBA. Convert directly to
        // top-row-first BGRA, using the same encoded sRGB values as Metal.
        let info=CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        var format=vImage_CGImageFormat(bitsPerComponent:8,bitsPerPixel:32,colorSpace:Unmanaged.passUnretained(pixelSpace),
                                        bitmapInfo:CGBitmapInfo(rawValue:info),version:0,decode:nil,renderingIntent:.defaultIntent)
        var pixels=vImage_Buffer()
        if vImageBuffer_InitWithCGImage(&pixels,&format,nil,image,vImage_Flags(kvImageNoFlags))==kvImageNoError {
            defer {free(pixels.data)}
            return Self.upload(device,pixels.data,image.width,image.height,pixels.rowBytes,.bgra8Unorm)
        }
        // Quartz handles profiles vImage cannot convert.
        guard let c=Self.colorBitmap(image.width,image.height) else {return nil}
        c.setBlendMode(.copy)
        c.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        return Self.upload(device,c,.bgra8Unorm)
    }

    func art(_ index:Int,_ image:CGImage?)->MTLTexture {
        if let image=image {
            let key=NSValue(pointer:Unmanaged.passUnretained(image).toOpaque())
            if let hit=covers.object(forKey:key),hit.source===image {return hit.texture}
            if let texture=uploadArt(image) {
                covers.setObject(Cover(image,texture),forKey:key,cost:texture.allocatedSize)
                return texture
            }
        }
        guard sleeves.indices.contains(index) else {return blankArt}
        if let ready=defaults[index] {return ready}
        guard let ready=uploadArt(sleeves[index]) else {return blankArt}
        defaults[index]=ready
        return ready
    }

    private func line(_ text:String,_ font:NSFont)->CTLine {
        let attributes:[NSAttributedString.Key:Any]=[
            .font:font,NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String):true
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:attributes))
    }

    private func draw(_ text:String,_ font:NSFont,_ dots:CTLine,_ y:CGFloat) {
        var run=line(text,font)
        var ascent:CGFloat=0,descent:CGFloat=0
        if CTLineGetTypographicBounds(run,&ascent,&descent,nil)>211 {
            guard let clipped=CTLineCreateTruncatedLine(run,211,.end,dots) else {return}
            run=clipped
        }
        mask.saveGState()
        mask.clip(to:CGRect(x:0,y:y,width:212,height:29))
        mask.textMatrix = .identity
        mask.textPosition=CGPoint(x:0.5,y:y+(29-ascent+descent).rounded()/2)
        CTLineDraw(run,mask)
        mask.restoreGState()
    }

    func words(_ title:String,_ artist:String)->MTLTexture {
        let key=Caption(title:title,artist:artist.isEmpty ? "未知歌手":artist)
        if let ready=labels[key] {return ready}
        guard let pixels=mask.data else {return blankWords}
        memset(pixels,0,mask.bytesPerRow*mask.height)
        draw(title,titleFont,titleDots,29)
        draw(key.artist,artistFont,artistDots,0)
        guard let texture=Self.upload(device,mask,.r8Unorm) else {return blankWords}
        // A bounded ring keeps hit lookups allocation-free. Each label
        // has the same footprint, including both lines and their padding.
        if order.count<256 {order.append(key)}
        else {
            labels.removeValue(forKey:order[oldest])
            order[oldest]=key
            oldest=(oldest+1)%order.count
        }
        labels[key]=texture
        return texture
    }
}
