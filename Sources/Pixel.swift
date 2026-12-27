import AppKit

let ink = 0x402038, brown = 0x8e3e37, rust = 0xc75d36, ginger = 0xf49140, honey = 0xffb955
let sand = 0xffdb92, cream = 0xfff1cb, blush = 0xff9477, porcelain = 0xfffcdf

// A small fixed palette covers the sprites and the glass reflections.
// Only the main-thread renderer writes this cache. Export helpers on other
// threads can still request unshared values.
private var colors = [Int:CGColor]()
func rgb(_ hex:Int,_ a:CGFloat = 1) -> CGColor {
    let value = min(255,max(0,Int(a*255+0.5)))
    let key = hex<<8 | value
    if Thread.isMainThread, let cached = colors[key] {return cached}
    let result = CGColor(srgbRed:CGFloat(hex>>16 & 255)/255,green:CGFloat(hex>>8 & 255)/255,blue:CGFloat(hex & 255)/255,alpha:CGFloat(value)/255)
    if Thread.isMainThread && colors.count < 8192 {colors[key] = result}
    return result
}

let pixelSpace = CGColorSpace(name:CGColorSpace.sRGB)!
func bitmap(_ w:Int, _ h:Int, _ draw:(Pen)->Void) -> CGImage {
    let c = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:pixelSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x:0,y:CGFloat(h)); c.scaleBy(x:1,y:-1)
    c.setShouldAntialias(false)
    c.interpolationQuality = .none
    let pen = Pen(c)
    draw(pen)
    return c.makeImage()!
}
struct Pen {
    let c:CGContext
    private let palette:[Int:Int]?
    init(_ ctx:CGContext,_ table:[Int:Int]? = nil){ c = ctx;palette = table }
    func tint(_ color:Int,_ alpha:Double)->CGColor { rgb(palette?[color] ?? color,alpha) }
    func r(_ color:Int, _ x:Double, _ y:Double, _ w:Double = 1, _ h:Double = 1, _ a:Double = 1) {
        c.setFillColor(tint(color,a))
        c.fill(CGRect(x:x,y:y,width:w,height:h))
    }
    func oval(_ col:Int, _ x:Double,_ y:Double,_ w:Double,_ h:Double,_ a:Double = 1) {
        c.setFillColor(tint(col,a))
        c.fillEllipse(in:CGRect(x:x,y:y,width:w,height:h))
    }
    func shape(_ points:[Double]) {
        c.beginPath()
        c.move(to:CGPoint(x:points[0],y:points[1]))
        for i in stride(from:2,to:points.count,by:2) { c.addLine(to:CGPoint(x:points[i],y:points[i+1])) }
        c.closePath()
    }
    func poly(_ col:Int,_ points:[Double],_ alpha:Double = 1) {
        shape(points); c.setFillColor(tint(col,alpha)); c.fillPath()
    }
    func line(_ col:Int,_ points:[Double],_ width:Double = 1,_ alpha:Double = 1) {
        c.setStrokeColor(tint(col,alpha))
        c.setLineWidth(width)
        c.setLineCap(.round); c.setLineJoin(.round)
        c.beginPath()
        c.move(to:CGPoint(x:points[0],y:points[1]))
        for i in stride(from:2,to:points.count,by:2){c.addLine(to:CGPoint(x:points[i],y:points[i+1]))}
        c.strokePath()
    }
    func at(_ x:Double,_ y:Double,_ size:Double = 1,_ draw:()->Void) {
        c.saveGState()
        c.translateBy(x:x,y:y)
        c.scaleBy(x:size,y:size)
        draw()
        c.restoreGState()
    }
    func paste(_ image:CGImage,_ rect:CGRect) {
        c.saveGState()
        c.translateBy(x:rect.minX,y:rect.maxY); c.scaleBy(x:1,y:-1)
        c.draw(image,in:CGRect(origin:.zero,size:rect.size))
        c.restoreGState()
    }
}
