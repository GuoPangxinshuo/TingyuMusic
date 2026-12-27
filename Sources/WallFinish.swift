import AppKit

// A shared, pre-rendered optical film follows each moving jacket. The outer
// penumbra and the bright cut edge travel with the same texture. No per-frame
// blurred shadows, nested rounded masks, or drawing into cover bitmaps.
enum WallFinish {
    static let pad:CGFloat=23
    static let box=CGRect(x:0,y:0,width:256,height:256)
    static let path=CGPath(roundedRect:box,cornerWidth:29,cornerHeight:29,transform:nil)
    static let frame=box.insetBy(dx:-pad,dy:-pad)

    static let glass:CGImage = bitmap(Int(frame.width*2),Int(frame.height*2)) { pen in
        let c=pen.c
        c.setShouldAntialias(true)
        c.scaleBy(x:2,y:2);c.translateBy(x:pad,y:pad)
        // Draw a soft contact shadow once. A bitmap context's shadow offset
        // uses Quartz device space, positive y pointing up.
        c.saveGState()
        c.setShadow(offset:CGSize(width:0,height:-9),blur:22,color:rgb(0x0c061b,0.43))
        c.setFillColor(rgb(0x0c061b))
        c.addPath(path);c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.setBlendMode(.clear)
        c.addPath(path);c.fillPath()
        c.restoreGState()
        c.addPath(path);c.clip()
        let colors=[rgb(0xffffff,0.30),rgb(0xf6f1ff,0.068),rgb(0xcce3ff,0.013),
                    rgb(0xf8e4ff,0.048),rgb(0xb0b7ff,0),rgb(0x130c1c,0.127)]
        let beam=CGGradient(colorsSpace:pixelSpace,colors:colors as CFArray,locations:[0,0.17,0.35,0.42,0.55,1])!
        c.drawLinearGradient(beam,start:CGPoint(x:-9,y:-15),end:CGPoint(x:265,y:271),options:[])
        let edge=CGGradient(colorsSpace:pixelSpace,
            colors:[rgb(0xfffcf3,0.74),rgb(0xf0edff,0.39),rgb(0xfff4ef,0.23),rgb(0xfef5ee,0.48)] as CFArray,
            locations:[0,0.31,0.69,1])!
        c.addPath(path);c.setLineWidth(3.14);c.replacePathWithStrokedPath();c.clip()
        c.drawLinearGradient(edge,start:.zero,end:CGPoint(x:136,y:256),options:[.drawsAfterEndLocation])
    }
    static let dim:CGImage = bitmap(384,384) { pen in
        let c=pen.c
        c.setShouldAntialias(true);c.scaleBy(x:1.5,y:1.5)
        c.addPath(path);c.clip()
        let fade=CGGradient(colorsSpace:pixelSpace,
            colors:[rgb(0x110c1b,0),rgb(0x120b22,0.34),rgb(0x0d0b1b,0.94)] as CFArray,
            locations:[0.51,0.73,1])!
        c.drawLinearGradient(fade,start:.zero,end:CGPoint(x:0,y:256),options:[])
    }
}

// Catalog-only records share sixteen original illustrations. Bake the
// frosted plate, status symbol and rounded edges only once per illustration.
// The name and artist remain independent, crisp, accessible text layers.
extension WallFinish {
    private static let labels:NSCache<NSNumber,CGImage> = {
        let cache=NSCache<NSNumber,CGImage>()
        cache.countLimit=36
        return cache
    }()
    static func listed(_ slot:Int,external:Bool,solid:Bool)->CGImage {
        let key=NSNumber(value:slot+(external ? 16:0)+(solid ? 32:0))
        if let stored=labels.object(forKey:key) {return stored}
        let icon=WallJacket.icon(external ? "arrow.up.right":"link",.white)
        let cover=RecordArt.sleeves[slot]
        let result=bitmap(378,378){pen in
            let c=pen.c
            c.setShouldAntialias(true);c.interpolationQuality = .medium
            c.scaleBy(x:378/frame.width,y:378/frame.height)
            c.translateBy(x:pad,y:pad)
            c.saveGState()
            c.addPath(path);c.clip()
            c.setFillColor(rgb(0x231c35));c.fill(box)
            c.setAlpha(0.58);pen.paste(cover,box)
            c.restoreGState()
            pen.paste(glass,frame)
            pen.paste(dim,box)
            let badge=CGRect(x:11,y:11,width:54,height:54)
            c.setFillColor(rgb(0x100d22,0.78))
            c.fillEllipse(in:badge)
            c.setLineWidth(1.45);c.setStrokeColor(rgb(0xfffaff,0.62));c.strokeEllipse(in:badge)
            if let icon=icon {
                let scale=28/CGFloat(max(icon.width,icon.height))
                let w=CGFloat(icon.width)*scale,h=CGFloat(icon.height)*scale
                pen.paste(icon,CGRect(x:38-w/2,y:38-h/2,width:w,height:h))
            }
            let panel=CGPath(roundedRect:CGRect(x:10,y:175,width:236,height:71),
                             cornerWidth:21,cornerHeight:21,transform:nil)
            c.addPath(panel);c.setFillColor(rgb(0x1e1833,solid ? 1:0.81));c.fillPath()
            if !solid {
                c.saveGState();c.addPath(panel);c.clip()
                let shine=CGGradient(colorsSpace:pixelSpace,
                    colors:[rgb(0xd6ecff,0.28),rgb(0xafaff7,0.095),rgb(0x100e20,0.33)] as CFArray,locations:[0,0.13,1])!
                c.drawLinearGradient(shine,start:CGPoint(x:0,y:175),end:CGPoint(x:0,y:246),options:[])
                c.restoreGState()
            }
            c.addPath(panel);c.setLineWidth(1.2);c.setStrokeColor(rgb(0xffefdd,0.47));c.strokePath()
        }
        labels.setObject(result,forKey:key)
        return result
    }
}
