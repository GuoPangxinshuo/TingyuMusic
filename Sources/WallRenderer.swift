import AppKit
import Metal
import QuartzCore

// An immutable description of the visible records. It carries only the
// pixels and strings needed for this frame, never a view or the library.
struct JacketPaint {
    var rect,tint,badges,paper:SIMD4<Float>
    let title,artist:String
    let sleeve:Int
    let art:WallArtwork?
}
struct WallFrame {
    let size:CGSize
    var records:[JacketPaint]
    #if TEST_ROOM
    var presented:((TimeInterval)->Void)?
    #endif
}

// Own Metal only while the wall is mounted. Do not wake a discrete GPU
// just to browse music. A single-device Mac can stay on its display GPU.
private final class WallProgram {
    private static func displayDevice()->MTLDevice? {
        let display=CGDirectDisplayCopyCurrentMetalDevice(CGMainDisplayID())
        #if arch(x86_64)
        if let active=display,active.isLowPower {return active}
        if let integrated=MTLCopyAllDevices().first(where:{$0.isLowPower && !$0.isRemovable}) {return integrated}
        #endif
        return display
    }
    let device:MTLDevice
    let work=DispatchQueue(label:"studio.afterclass.seaside.sleeves",qos:.userInteractive)
    private let commands:MTLCommandQueue
    private let textures:WallTextures
    private var pipeline:MTLRenderPipelineState?
    private struct Tile {
        var rect,canvas,tint,badges,paper,crop:SIMD4<Float>
    }
    init?(){
        guard let device=Self.displayDevice(),let commands=device.makeCommandQueue(),
              let textures=WallTextures(device:device) else {return nil}
        self.device=device;self.commands=commands;self.textures=textures
        work.async { [weak self] in
            guard let self=self else {return}
            autoreleasepool {
                do {
                    let library=try device.makeLibrary(source:WallShader.source,options:nil)
                    let desc=MTLRenderPipelineDescriptor()
                    desc.vertexFunction=library.makeFunction(name:"jacketVertex")
                    desc.fragmentFunction=library.makeFunction(name:"jacketFragment")
                    let output=desc.colorAttachments[0]!
                    output.pixelFormat = .bgra8Unorm
                    output.isBlendingEnabled=true
                    output.sourceRGBBlendFactor = .one
                    output.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    output.sourceAlphaBlendFactor = .one
                    output.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                    self.pipeline=try device.makeRenderPipelineState(descriptor:desc)
                    #if TEST_ROOM
                    print("wall renderer ready",device.name,"lowPower",device.isLowPower)
                    #endif
                } catch {
                    #if TEST_ROOM
                    print("wall shader unavailable",error)
                    #endif
                }
            }
        }
    }

    func encode(_ frame:WallFrame,into target:MTLTexture)->MTLCommandBuffer? {
        let w=Float(frame.size.width),h=Float(frame.size.height)
        guard w>0,h>0,let program=pipeline,let buffer=commands.makeCommandBuffer() else {return nil}
        let pass=MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture=target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder=buffer.makeRenderCommandEncoder(descriptor:pass) else {return nil}
        encoder.setRenderPipelineState(program)
        let scale=Float(target.width)/w
        encoder.setFragmentTexture(textures.icons,index:2)
        var textBound=false,fogBound=false
        for item in frame.records {
            let photo=textures.art(item.sleeve,item.art?.photo)
            let ratio=(item.rect.z*Float(photo.height))/(item.rect.w*Float(photo.width))
            let x=min(1,ratio),y=min(1,1/ratio)
            var u=Tile(rect:item.rect,canvas:SIMD4(w,h,scale,item.paper.w),
                       tint:item.tint,badges:item.badges,paper:item.paper,
                       crop:SIMD4(x,y,0.5-x*0.5,0.5-y*0.5))
            u.paper.w=0
            encoder.setFragmentTexture(photo,index:0)
            if item.tint.z>0.001 {
                encoder.setFragmentTexture(textures.words(item.title,item.artist),index:1)
                textBound=true
                if let tint=item.art?.tint,item.paper.y<0.5 {
                    encoder.setFragmentTexture(textures.art(0,tint),index:3)
                    u.paper.w=1;fogBound=true
                }
            }
            // All declared texture slots stay valid, including shader branches
            // which do not sample titles or the translucent frosted caption.
            if !textBound {encoder.setFragmentTexture(textures.icons,index:1);textBound=true}
            if !fogBound {encoder.setFragmentTexture(photo,index:3);fogBound=true}
            encoder.setVertexBytes(&u,length:MemoryLayout<Tile>.stride,index:0)
            encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
        }
        encoder.endEncoding()
        return buffer
    }

    #if TEST_ROOM
    // Read back only our isolated Metal target. This is never compiled into
    // the application, and does not need permission to capture the desktop.
    func capture(_ frame:WallFrame,scale:CGFloat)->CGImage? {
        work.sync {
            autoreleasepool {
                let w=Int((frame.size.width*scale).rounded()),h=Int((frame.size.height*scale).rounded())
                guard (1...12288).contains(w),(1...8192).contains(h) else {return nil}
                let config=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
                config.usage = [.renderTarget];config.storageMode = .private
                let row=(w*4+255) & ~255
                guard let frameTexture=device.makeTexture(descriptor:config),
                      let storage=device.makeBuffer(length:row*h,options:.storageModeShared),
                      let buffer=encode(frame,into:frameTexture),
                      let blit=buffer.makeBlitCommandEncoder() else {return nil}
                blit.copy(from:frameTexture,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),
                          sourceSize:MTLSize(width:w,height:h,depth:1),to:storage,destinationOffset:0,
                          destinationBytesPerRow:row,destinationBytesPerImage:row*h)
                blit.endEncoding();buffer.commit();buffer.waitUntilCompleted()
                let ms=(buffer.gpuEndTime-buffer.gpuStartTime)*1000
                print("Offscreen frame including test readback",w,"x",h,"GPU ms",String(format:"%.3f",ms))
                guard buffer.status == .completed,
                      let bytes=CGDataProvider(data:Data(bytes:storage.contents(),count:row*h) as CFData) else {return nil}
                let format=CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue)
                return CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:row,
                               space:pixelSpace,bitmapInfo:format,provider:bytes,decode:nil,
                               shouldInterpolate:true,intent:.defaultIntent)
            }
        }
    }
    #endif
}

final class WallRenderer {
    private let program:WallProgram
    let screen=CAMetalLayer()
    private let lock=NSLock()
    private var pending:WallFrame?
    private var drawing=false
    private var stopped=false
    private var failures=0
    var fallback:(()->Void)?
    #if TEST_ROOM
    private var proof:WallFrame?
    var deviceName:String {program.device.name}
    var isIntegrated:Bool {program.device.isLowPower}
    private(set) var submissions=0
    #endif
    init?() {
        #if TEST_ROOM
        if ProcessInfo.processInfo.environment["WALL_CA"] != nil {return nil}
        #endif
        guard let program=WallProgram() else {return nil}
        self.program=program
        screen.device=program.device
        screen.pixelFormat = .bgra8Unorm
        screen.colorspace=pixelSpace;screen.isOpaque=false
        // Two buffers keep a fresh position at the head of the queue.
        // The display link and the compositor both remain synchronized.
        screen.framebufferOnly=true;screen.maximumDrawableCount=2
        screen.displaySyncEnabled=true;screen.presentsWithTransaction=false
        screen.allowsNextDrawableTimeout=true
        screen.contentsGravity = .resize
    }
    // Only cover pixels are scaled. The surrounding controls, track titles
    // and the song list remain at native display resolution. Keep the same
    // pool of two drawables for the whole gesture (no resizing on contact).
    static func renderScale(_ size:CGSize,_ native:CGFloat,quiet:Bool)->CGFloat {
        let area=max(1,size.width*size.height)
        let budget:CGFloat=quiet ? 900_000:1_900_000
        let limit:CGFloat=quiet ? 1:1.5
        return min(native,limit,max(0.75,sqrt(budget/area)))
    }
    func size(_ bounds:CGRect,_ native:CGFloat,quiet:Bool){
        let scale=Self.renderScale(bounds.size,native,quiet:quiet)
        screen.frame=bounds;screen.contentsScale=scale
        let size=CGSize(width:max(1,(bounds.width*scale).rounded()),height:max(1,(bounds.height*scale).rounded()))
        if screen.drawableSize != size {screen.drawableSize=size}
    }
    func submit(_ frame:WallFrame,visible:Bool){
        #if TEST_ROOM
        proof=frame;submissions+=1
        #endif
        guard visible else {return}
        // Replace the queued frame rather than building up old positions if
        // the system briefly has no free drawable. No waiting on the UI thread.
        lock.lock()
        if stopped {lock.unlock();return}
        pending=frame
        let start = !drawing
        drawing=true;lock.unlock()
        if start {program.work.async { [weak self] in self?.drain() }}
    }
    private func drain() {
        while true {
            lock.lock()
            guard pending != nil,!stopped else {drawing=false;lock.unlock();return}
            lock.unlock()
            autoreleasepool {
                guard let image=screen.nextDrawable() else {
                    failures+=1
                    if failures>=2 {fail()}
                    return
                }
                // A drawable can arrive a refresh late. Pick the newest
                // position after the wait so old input is never replayed.
                lock.lock()
                guard let frame=pending,!stopped else {lock.unlock();return}
                pending=nil;lock.unlock()
                guard let buffer=program.encode(frame,into:image.texture) else {fail();return}
                failures=0
                #if TEST_ROOM
                if let callback=frame.presented {image.addPresentedHandler {callback($0.presentedTime)}}
                #endif
                buffer.addCompletedHandler { [weak self] command in
                    if command.status == .error {self?.fail()}
                }
                buffer.present(image);buffer.commit()
            }
        }
    }
    private func fail(){
        lock.lock()
        if stopped {lock.unlock();return}
        stopped=true;pending=nil;lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.fallback?() }
    }
    func cancelPending() {
        lock.lock();pending=nil;lock.unlock()
    }
    func disconnect(){
        lock.lock();stopped=true;pending=nil;lock.unlock()
        fallback=nil;screen.removeFromSuperlayer()
    }
    #if TEST_ROOM
    func capture(scale:CGFloat)->CGImage? {
        guard let state=proof else {return nil}
        return program.capture(state,scale:min(scale,screen.contentsScale))
    }
    #endif
}
