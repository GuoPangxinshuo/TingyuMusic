import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

// Run from the source folder with a path to a new .iconset directory.
// Keep the master alpha and colors. Pack each scale from the original
// resolution, with the transparent breathing room used by the macOS Dock.
guard CommandLine.arguments.count==2,CommandLine.arguments[1].hasSuffix(".iconset") else {exit(2)}
let output=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let master=URL(fileURLWithPath:"Artwork/Gull.png")
guard let src=CGImageSourceCreateWithURL(master as CFURL,nil),
      let graphic=CGImageSourceCreateImageAtIndex(src,0,nil),
      graphic.width==graphic.height,graphic.width>=1024,
      let colors=CGColorSpace(name:CGColorSpace.sRGB) else {exit(3)}
try FileManager.default.createDirectory(at:output,withIntermediateDirectories:false)
for base in [16,32,128,256,512] {
    for scale in 1...2 {
        let side=base*scale
        let name="icon_\(base)x\(base)"+(scale==2 ? "@2x":"")+".png"
        let file=output.appendingPathComponent(name)
        guard let buffer=CGContext(data:nil,width:side,height:side,bitsPerComponent:8,bytesPerRow:side*4,
                                   space:colors,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {exit(4)}
        let bounds=CGRect(x:0,y:0,width:side,height:side)
        let inset=CGFloat(side)*(base==16 ? 0.045:0.091)
        buffer.clear(bounds)
        buffer.interpolationQuality = .high
        let frame=bounds.insetBy(dx:inset,dy:inset)
        let radius=frame.width * 0.208
        let tile=CGPath(roundedRect:frame,cornerWidth:radius,cornerHeight:radius,transform:nil)
        buffer.saveGState()
        buffer.setShadow(offset:CGSize(width:0,height:-CGFloat(side)*0.016),blur:CGFloat(side)*0.028,
                         color:CGColor(srgbRed:0,green:0.095,blue:0.21,alpha:0.32))
        buffer.setFillColor(CGColor(srgbRed:0.03,green:0.39,blue:0.68,alpha:1))
        buffer.addPath(tile)
        buffer.fillPath()
        buffer.restoreGState()
        buffer.addPath(tile)
        buffer.clip()
        buffer.draw(graphic,in:frame)
        buffer.addPath(tile)
        buffer.setStrokeColor(CGColor(gray:1,alpha:0.24))
        buffer.setLineWidth(max(0.7,CGFloat(side)*0.003))
        buffer.strokePath()
        guard let result=buffer.makeImage(),
              let dst=CGImageDestinationCreateWithURL(file as CFURL,UTType.png.identifier as CFString,1,nil)
        else {exit(5)}
        CGImageDestinationAddImage(dst,result,nil)
        guard CGImageDestinationFinalize(dst) else {exit(6)}
        print(name,side)
    }
}
