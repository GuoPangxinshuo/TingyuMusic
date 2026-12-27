import AppKit
import QuartzCore
import Accelerate

// A frosted underlay is sampled once with the artwork. The caption can
// move and grow without ever filtering the full-size jacket while panning.
final class WallArtwork {
    let photo:CGImage
    let tint:CGImage?
    var cost:Int {photo.bytesPerRow*photo.height+1024}
    init(_ image:CGImage){
        photo=image
        guard let c=CGContext(data:nil,width:16,height:16,bitsPerComponent:8,bytesPerRow:64,
                              space:pixelSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else {tint=nil;return}
        let k=16/CGFloat(max(1,min(image.width,image.height)))
        let w=CGFloat(image.width)*k,h=CGFloat(image.height)*k
        c.interpolationQuality = .high
        c.draw(image,in:CGRect(x:8-w/2,y:8-h/2,width:w,height:h))
        if let pixels=c.data,let soft=CGContext(data:nil,width:16,height:16,bitsPerComponent:8,bytesPerRow:64,
                                               space:pixelSpace,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
           let destination=soft.data {
            var src=vImage_Buffer(data:pixels,height:16,width:16,rowBytes:64)
            var dst=vImage_Buffer(data:destination,height:16,width:16,rowBytes:64)
            if vImageTentConvolve_ARGB8888(&src,&dst,nil,0,0,3,3,nil,vImage_Flags(kvImageEdgeExtend))==kvImageNoError {
                tint=soft.makeImage();return
            }
        }
        tint=c.makeImage()
    }
}

extension SongNotes {
    // Keep thumbnail conversion and the tiny vImage blur off the view thread.
    func wallCover(side:CGFloat) async ->WallArtwork? {
        let image=await cover(side:side)
        guard !Task.isCancelled,let pic=image?.cgImage(forProposedRect:nil,context:nil,hints:nil) else {return nil}
        return WallArtwork(pic)
    }
}

// The layer hierarchy for a sleeve has a fixed coordinate system. Moving
// around the wall only adjusts transforms, never text or image decoding.
final class WallJacket {
    let root=CALayer()
    private let clip=CALayer(),photo=CALayer()
    private let glint=CALayer(),shade=CALayer()
    private let title=CATextLayer(),artist=CATextLayer()
    private let badge=CALayer(),badgeIcon=CALayer()
    private let heart=CALayer(),heartIcon=CALayer()
    private let ring=CALayer()
    private static let box=WallFinish.box
    private static let cream=NSColor(srgbRed:1,green:0.97,blue:0.91,alpha:1)
    private static let rose=NSColor(srgbRed:1,green:0.56,blue:0.60,alpha:1)
    private static let amber=NSColor(srgbRed:1,green:0.84,blue:0.55,alpha:1)
    private(set) var index:Int
    private(set) var song:SongLine
    var loading=false,loaded=false
    var frame=CGRect.zero
    private var state = -1
    private var cropped:CGFloat=0, photoAspect:CGFloat=1
    private let captionPlate=CALayer(),inkFilm=CAGradientLayer()
    private var lastDetail:CGFloat = -1
    private var onGlass:Float = -1
    private var scaleButton:CGFloat=1

    init(_ id:Int,_ item:SongLine) {
        index=id;song=item
        let box=Self.box
        root.bounds=box
        clip.frame=box
        root.addSublayer(clip)
        // Clip just the picture. A rounded parent around a whole hierarchy
        // forces a separate surface for every passing album.
        photo.frame=box;photo.cornerRadius=29;photo.masksToBounds=true
        photo.contentsGravity = .resize
        photo.minificationFilter = .linear;photo.magnificationFilter = .linear
        photo.contents=RecordArt.sleeves[RecordArt.number(item.id)]
        photo.opacity=item.canPlay ? 1:0.53
        clip.addSublayer(photo)
        glint.frame=WallFinish.frame;glint.contents=WallFinish.glass
        clip.addSublayer(glint)
        shade.frame=box;shade.contents=WallFinish.dim
        shade.isHidden=true;clip.addSublayer(shade)
        captionPlate.frame=CGRect(x:10,y:175,width:236,height:71)
        captionPlate.backgroundColor=rgb(0x322943)
        captionPlate.contentsGravity = .resize
        captionPlate.magnificationFilter = .linear
        captionPlate.masksToBounds=true
        inkFilm.frame=captionPlate.bounds
        inkFilm.colors=[rgb(0xdfedff,0.31),rgb(0x1d1736,0.40),rgb(0x110e22,0.55),rgb(0x120b20,0.61)]
        inkFilm.locations=[0,0.095,0.56,1]
        captionPlate.addSublayer(inkFilm)
        captionPlate.borderColor=rgb(0xffedd8,0.47);captionPlate.borderWidth=1.2
        captionPlate.cornerRadius=21;captionPlate.cornerCurve = .continuous
        captionPlate.isHidden=true;clip.addSublayer(captionPlate)
        func caption(_ l:CATextLayer,_ text:String,_ size:CGFloat,_ weight:NSFont.Weight,_ rect:CGRect,_ tint:CGColor){
            l.contentsScale=2;l.truncationMode = .end;l.isWrapped=false
            l.font=NSFont.systemFont(ofSize:size,weight:weight);l.fontSize=size;l.foregroundColor=tint
            l.alignmentMode = .left;l.string=text;l.frame=rect
            l.isHidden=true;clip.addSublayer(l)
        }
        caption(title,item.title,20,.semibold,CGRect(x:23,y:184,width:210,height:27),rgb(0xfff9f2))
        let subtitle=item.artist.isEmpty ? "未知歌手":item.artist
        caption(artist,subtitle,15,.medium,CGRect(x:23,y:213,width:210,height:23),rgb(0xf1e5fa,0.92))
        func chip(_ background:CALayer,_ image:CALayer,_ x:CGFloat,_ edge:CGFloat){
            background.frame=CGRect(x:x,y:13,width:edge,height:edge)
            background.cornerRadius=edge/2;background.borderWidth=1.4
            background.borderColor=rgb(0xffffff,0.59)
            background.backgroundColor=rgb(0x17122d,0.74)
            background.isHidden=true;clip.addSublayer(background)
            image.frame=background.bounds.insetBy(dx:edge*0.24,dy:edge*0.24)
            image.contentsGravity = .resizeAspect
            background.addSublayer(image)
        }
        chip(badge,badgeIcon,13,49)
        chip(heart,heartIcon,194,49)
        ring.frame=box;ring.cornerRadius=29
        clip.addSublayer(ring)
    }
    func bind(_ i:Int,_ next:SongLine) {
        index=i;song=next;state = -1;loaded=false;loading=false
        clip.removeAllAnimations();photo.removeAllAnimations()
        for label in [shade as CALayer,title,artist,captionPlate] {label.removeAllAnimations()}
        captionPlate.contents=nil;onGlass = -1;lastDetail = -1
        photo.contents=RecordArt.sleeves[RecordArt.number(next.id)]
        photoAspect=1;cropped=0;photo.contentsRect=CGRect(x:0,y:0,width:1,height:1)
        photo.opacity=next.canPlay ? 1:0.53
        title.string=next.title
        artist.string=next.artist.isEmpty ? "未知歌手":next.artist
        badgeIcon.contents=nil;heartIcon.contents=nil
    }
    func cover(_ image:WallArtwork?,animate:Bool) {
        loaded=true;loading=false
        guard let image=image else {return}
        CATransaction.begin();CATransaction.setDisableActions(true)
        if animate {
            let fade=CATransition();fade.type = .fade;fade.duration=0.20
            photo.add(fade,forKey:"unveil")
        }
        photo.contents=image.photo
        photoAspect=CGFloat(image.photo.width)/CGFloat(max(1,image.photo.height))
        updateCrop(cropped>0 ? cropped:1)
        captionPlate.contents=image.tint
        CATransaction.commit()
    }
    private func updateCrop(_ aspect:CGFloat) {
        cropped=aspect
        let w=min(1,aspect/photoAspect),h=min(1,photoAspect/aspect)
        photo.contentsRect=CGRect(x:(1-w)/2,y:(1-h)/2,width:w,height:h)
    }
    func place(_ box:CGRect,hover:Bool,pressed:Bool,selected:Bool,playing:Bool,active:Bool,
               opening:Bool,liked:Bool,focus:Float,motion:Bool,low:Bool,light:CGPoint,solid:Bool) {
        // Continuous layout avoids a threshold jump in neighbouring sleeves
        // when they pass under the lens or the user changes magnification.
        let listed = !song.canPlay
        let fraction=min(1,max(0,(box.width-112)/48))
        let detail=fraction*fraction*(3-2*fraction)
        let small=Float(min(1,max(0,(box.width-74)/20)))
        let base:Float=hover || !song.canPlay ? 1:((active || selected) ? Float(detail):0)
        let opacity=max(base,focus*small)
        let show=opacity>0.002
        let lifted=hover && motion && !pressed
        var flags=hover ? 1:0
        if pressed {flags+=2};if selected {flags+=4};if active {flags+=8}
        if active && playing {flags+=16};if active && opening {flags+=32}
        if hover && liked {flags+=64};if show {flags+=128};if low {flags+=256}
        if solid {flags+=512}
        if state != flags {
            if motion && state>=0 && ((flags ^ state)&3) != 0 {
                let pulse=CASpringAnimation(keyPath:"transform.scale")
                pulse.mass=1;pulse.stiffness=310;pulse.damping=27
                let begin=pressed ? 1:(state&2 != 0 ? 0.964:(hover ? 0.98:1.021))
                pulse.fromValue=begin;pulse.toValue=1;pulse.isAdditive=false
                pulse.duration=min(0.45,pulse.settlingDuration)
                clip.add(pulse,forKey:"touch")
            }
            if motion && state>=0 && (state & 128)==0 && show && hover {
                let fade=CABasicAnimation(keyPath:"opacity");fade.duration=0.16
                fade.fromValue=0;fade.toValue=1
                for label in [shade as CALayer,title,captionPlate] {label.add(fade,forKey:"reveal")}
                if detail>0.01 {fade.toValue=detail;artist.add(fade,forKey:"reveal")}
            }
            state=flags
            root.zPosition=hover ? 4:(active ? 3:0)
            ring.isHidden = !hover && !active && !selected
            photo.isHidden=listed
            glint.contents=listed ? WallFinish.listed(RecordArt.number(song.id),external:song.status == .protected,solid:solid):WallFinish.glass
            if listed {glint.opacity=1}
            shade.isHidden = !show || listed
            title.isHidden = !show;artist.isHidden = !show
            captionPlate.isHidden = !show || listed
            inkFilm.backgroundColor=solid ? rgb(0x211a33):rgb(0x130c2a,0.30)
            ring.borderColor=active || selected ? rgb(0xffdb9e,0.99):rgb(0xfff5f2,hover ? 0.96:0.40)
            ring.borderWidth=active || selected ? 2.8:(hover ? 2.45:1.58)
            let badgeVisible = !listed && (hover || active)
            badge.isHidden = !badgeVisible
            heart.isHidden = !hover
            if badgeVisible {
                let symbol:String
                if active && opening {symbol="hourglass"}
                else if active && playing {symbol=hover ? "pause.fill":"as.record"}
                else {symbol="play.fill"}
                badgeIcon.contents=Self.icon(symbol,active ? Self.amber:Self.cream)
                badge.backgroundColor=active ? rgb(0x261927,0.87):rgb(0x100d22,0.71)
                badge.borderColor=active ? rgb(0xffcd90,0.86):rgb(0xfffaff,0.52)
            }
            if hover {heartIcon.contents=Self.icon(liked ? "as.liked":"as.heart",liked ? Self.rose:Self.cream)}
        }
        let buttonScale=1+0.29*(1-detail)
        if scaleButton != buttonScale && (!badge.isHidden || !heart.isHidden) {
            scaleButton=buttonScale
            let t=CGAffineTransform(scaleX:buttonScale,y:buttonScale)
            badge.setAffineTransform(t);heart.setAffineTransform(t)
        }
        if show && (lastDetail != detail || onGlass != opacity) {
            if lastDetail != detail {
                if !listed {
                    let height=54+17*detail
                    captionPlate.frame=CGRect(x:10,y:246-height,width:236,height:height)
                    captionPlate.contentsRect=CGRect(x:10/256.0,y:(246-height)/256,width:236/256.0,height:height/256)
                    inkFilm.frame=captionPlate.bounds
                }
                title.position=CGPoint(x:128,y:listed ? 210-12.5*detail:219-21.5*detail)
                let scale=1+0.075*(1-detail)
                title.setAffineTransform(CGAffineTransform(scaleX:scale,y:scale))
                lastDetail=detail
            }
            shade.opacity=opacity;title.opacity=opacity
            artist.opacity=Float(detail)*opacity;captionPlate.opacity=opacity
            onGlass=opacity
        }
        let reflection=motion ? min(1,Float(0.92+0.07*light.x+0.08*light.y)):0.91
        if !listed && abs(glint.opacity-reflection)>0.012 {glint.opacity=reflection}
        frame=box
        root.position=CGPoint(x:box.midX,y:box.midY)
        let zoom:CGFloat=pressed && motion ? 0.965:(lifted ? 1.026:1)
        let aspect=box.width/max(1,box.height)
        if !listed && abs(aspect-cropped)>0.002 {
            updateCrop(aspect)
        }
        root.setAffineTransform(CGAffineTransform(scaleX:box.width*zoom/256,y:box.height*zoom/256))
    }
    static func icon(_ name:String,_ color:NSColor)->CGImage? {
        RowStyle.icon(name,29,color)?.cgImage(forProposedRect:nil,context:nil,hints:nil)
    }
    func hitsHeart(_ p:CGPoint)->Bool {
        guard !heart.isHidden else {return false}
        let scale:CGFloat=0.126*scaleButton
        return hypot((p.x-frame.minX)/frame.width-0.854,(p.y-frame.minY)/frame.height-0.146)<=scale
    }
    func appear(_ delay:TimeInterval) {
        let open=CABasicAnimation(keyPath:"opacity")
        open.fromValue=0;open.toValue=1;open.duration=0.21;open.fillMode = .backwards
        open.timingFunction=CAMediaTimingFunction(name:.easeOut)
        open.beginTime=CACurrentMediaTime()+delay
        clip.add(open,forKey:"enterOpacity")
        let lift=CASpringAnimation(keyPath:"transform.scale")
        lift.mass=1;lift.stiffness=220;lift.damping=24;lift.fromValue=0.85;lift.toValue=1
        lift.beginTime=open.beginTime;lift.duration=min(0.49,lift.settlingDuration);lift.fillMode = .backwards
        clip.add(lift,forKey:"enterScale")
    }
}
