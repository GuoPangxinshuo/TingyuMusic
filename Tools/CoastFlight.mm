// Build-time tool only. The app decodes the silent H.264 track with AVFoundation.
// Run from the project folder. The packaged movie needs no shader compiler.
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <ImageIO/ImageIO.h>
#import <simd/simd.h>
#include <algorithm>
#include <array>
#include <vector>
#include <random>
#include <cmath>
#include <unistd.h>
using V=simd_float4;
constexpr int duration=26; // seconds for bird trajectories
// Scene tool syntax: flight movie|frame outfile [frame number] [shore|meadow|lake|road|clouds|sunset]

constexpr float tau=6.28318530718f;
struct Vertex {V point,shade;};
struct Instance {V center,angles,feather,value;};
using Mesh=std::vector<Vertex>;
using Group=std::vector<Instance>;
static V tint(float r,float g,float b,float edge=0) {return {r,g,b,edge};}
static V xyz(float x,float y,float z,float wing=0) {return {x,y,z,wing};}
static void quad(Mesh& m,V a,V b,V c,V d,V color,V edge){
    m.insert(m.end(),{{a,color},{b,color},{c,edge},{a,color},{c,edge},{d,edge}});
}
static void ellipsoid(Mesh& m,V mid,V scale,V top,V bottom) {
    auto vertex=[&](int i,int j)->Vertex {
        float a=i*tau/12,b=(j/8.f-.5f)*tau/2;
        V n=xyz(cosf(a)*cosf(b),sinf(b),sinf(a)*cosf(b));
        float brightness=std::clamp(.48f+.43f*n.y+.13f*n.x-.12f*n.z,0.f,1.f);
        return {mid+n*scale,bottom+(top-bottom)*brightness};
    };
    for(int i=0;i<12;i++) for(int j=0;j<8;j++) {
        auto a=vertex(i,j),b=vertex(i+1,j),c=vertex(i+1,j+1),d=vertex(i,j+1);
        m.insert(m.end(),{a,b,c,a,c,d});
    }
}
// A continuous breast-to-crown profile keeps a level head in side views.
// Coordinates are local: +X beak, +Y up, +Z near wing.
static Mesh gull() {
    Mesh m;
    V light=tint(1.055,1.044,.997),white=tint(.975,.984,.988);
    V shadow=tint(.53,.596,.678),back=tint(.59,.657,.725),dark=tint(.074,.086,.122);
    struct Ring { float x,y,height,radius,mantle; };
    const Ring contour[]={
        {-.282,.012,.006,.012,.88},{-.177,.005,.037,.053,.9},
        {-.092,.003,.064,.079,.76},{.006,-.003,.079,.084,.60},
        {.07,.000,.074,.073,.25},{.123,.012,.058,.05,.03},
        {.156,.029,.047,.042,0},{.196,.046,.054,.050,0},
        {.224,.050,.051,.047,0},{.251,.050,.037,.035,0},{.266,.051,.015,.016,0}
    };
    auto body=[&](int k,int i)->Vertex {
        auto r=contour[k]; float a=tau*i/14,up=sinf(a),side=cosf(a);
        V surface=shadow+(light-shadow)*std::clamp(.73f+.51f*up+.09f*side,0.f,1.f);
        surface+=(back-surface)*r.mantle*std::clamp(2.4f*up,0.f,1.f);
        return {xyz(r.x,r.y+r.height*up,r.radius*side),surface};
    };
    for(int k=0;k<10;k++)for(int i=0;i<14;i++){
        Vertex a=body(k,i),b=body(k+1,i),c=body(k+1,i+1),d=body(k,i+1);
        m.insert(m.end(),{a,b,c,a,c,d});
    }
    for(int sign:{-1,1}){
        float s=sign;
        // Small eyes, slightly hooked gold bill, legs tucked beneath the tail.
        ellipsoid(m,xyz(.224,.061,.046*s),xyz(.006,.006,.003),dark,dark);
        quad(m,xyz(.248,.065,.023*s),xyz(.25,.035,.017*s),xyz(.33,.035,.005*s),
             xyz(.323,.052,.009*s),tint(1.,.736,.24),tint(.905,.457,.068));
        quad(m,xyz(.323,.052,.009*s),xyz(.33,.035,.005*s),xyz(.339,.031,0),
             xyz(.337,.043,.003*s),tint(.905,.457,.068),tint(.81,.35,.1));
        quad(m,xyz(-.12,-.044,.034*s),xyz(-.138,-.027,.035*s),
             xyz(-.267,-.003,.042*s),xyz(-.254,-.015,.053*s),shadow,dark);
    }
    for(int i=-5;i<=5;i++) {
        float z=i*.0195f,x=-.345f+.0014f*i*i;
        quad(m,xyz(-.107,.003,z*.32-.008),xyz(-.108,.003,z*.32+.008),
             xyz(x,.013,z+.011),xyz(x,.013,z-.011),shadow,light);
    }
    // Smooth aerofoil, secondaries and tapered individual outer primaries.
    const float span[]={.05,.115,.218,.308,.383,.45,.53,.612,.676,.723,.77};
    const float edge[]={.086,.082,.049,.066,.105,.1,.057,-.010,-.079,-.15,-.232};
    const float rear[]={-.103,-.157,-.178,-.153,-.141,-.145,-.149,-.169,-.195,-.224,-.235};
    for(int s:{-1,1})for(int i=0;i<10;i++){
        auto point=[&](float r,float chord)->V {
            float x=edge[i]+(edge[i+1]-edge[i])*r;
            float b=rear[i]+(rear[i+1]-rear[i])*r;
            float z=span[i]+(span[i+1]-span[i])*r;
            return xyz(x*(1-chord)+b*chord,.035f-.026f*chord+.021f*sinf(chord*3.14f),s*z,1);
        };
        V coat=i<6?back:(i==6 ? shadow:dark);
        quad(m,point(0,0),point(1,0),point(1,.33),point(0,.33),i<7?light:dark,coat);
        quad(m,point(0,.33),point(1,.33),point(1,.73),point(0,.73),coat,i<6?coat*1.08f:coat);
        int count=i<6?4:2;
        for(int j=0;j<count;j++){
            float b=float(j)/count,e=float(j+1)/count;
            V a=point(b,.62),d=point(e,.62),p=point(b+.07f/count,1),q=point(e-.07f/count,1);
            float sweep=i<6?.011f:(i<9?.046f:.021f);
            p.z+=s*sweep;q.z+=s*sweep;
            p.x-=.011f;q.x-=.009f;
            V tone=i<6?coat*1.13f:(i==6&&j==0?shadow:dark);
            quad(m,a,d,q,p,tone*(j%2?.94f:1),i<6?white:tone);
            if(i>=8 && j==0) quad(m,p+(a-p)*.15,q+(d-q)*.16,q,p,white,light);
        }
    }
    return m;
}

struct Gull {
    float start,altitude,unit,direction,passes,phase,group,beat,gust,turns,white;
};
static std::vector<Gull> birds() {
    std::vector<Gull> list;
    std::mt19937 rng(946183);
    auto u=[&](){return std::generate_canonical<float,20>(rng);};
    auto skein=[&](int n,float start,float y,float span,int passes,float size,float dir) {
        float phase=tau*u(),slope=(u()-.5f)*.13f;
        for(int i=0;i<n;i++){
            float pos=(i+.88f*u())/n-.5f;
            float alt=y+slope*pos+(u()+u()-1.f)*.043f;
            list.push_back({start+pos*span,alt,size*(.82f+.37f*u()),dir,float(passes),
               u()*tau,phase+.38f*pos,roundf((2.54f+u()*.64f)*duration),floorf(4+u()*4),
               floorf(2+u()*3),.96f+u()*.09f});
        }
    };
    // The far flock reads as one current in the air. Small groups lift from
    // the surf and closer birds cross the field one by one at a faster rate.
    skein(15,.21,.387,.24,1,.009,-1);
    skein(13,.57,.414,.28,1,.0105,-1);
    skein(11,.85,.325,.18,1,.011,-1);
    skein(7,.39,.392,.16,1,.011,1);
    skein(11,.17,.363,.32,2,.019,-1);
    skein(9,.62,.302,.27,2,.020,-1);
    skein(6,.87,.447,.19,2,.021,-1);
    skein(4,.38,.23,.24,3,.032,-1);
    skein(3,.93,.367,.18,3,.031,-1);
    skein(2,.53,.348,.17,3,.041,1);
    skein(2,.23,.199,.145,4,.055,-1);
    skein(1,.79,.293,.01,5,.069,-1);
    return list;
}
static Group pose(const std::vector<Gull>& birds,float time) {
    Group main,reflections;
    float t=time*tau;
    for(const auto& g:birds) {
        const float v=g.phase,w=g.group;
        // Position is periodic; wrap only beyond the edges of the shot.
        float travel=g.start+time*g.passes+.015f*sinf(t*2+w)+.008f*sinf(t*3+v);
        float x=1.34f*(travel-floorf(travel))-.17f;
        if(g.direction<0)x=1.-x;
        if(x<-.12 || x>1.12)continue;
        float depthPhase=t*g.turns+v;
        float depthWave=sinf(depthPhase);
        float scale=g.unit/(1.f-.24f*depthWave);
        float near=std::min(1.f,g.unit*20.f);
        float air=t*3+w+v*.21f;
        float gust=t*g.gust+v+.38f*cosf(air);
        float lifting=.5f+.5f*sinf(gust);
        float pulse=std::clamp((lifting-(.24f+.26f*near))*2.65f,0.f,1.f);
        pulse=pulse*pulse*(3-2*pulse);
        // Power strokes and gliding are separate poses. The wrist trails the
        // elbow, and folds on recovery as lift transfers back to the arm.
        float phase=g.beat*t+v+1.18f*sinf(5*t+v)+.40f*sinf(t*8+w);
        float recovery=.5f+.5f*cosf(phase-.42f);
        float arm=.16f+.054f*sinf(air)+pulse*(.079f+.638f*sinf(phase));
        float hand=-.094f+.062f*cosf(air-.9f)+pulse*(.96f*sinf(phase-.54f)-.27f*recovery);
        float fold=pulse*recovery*recovery;
        float yaw=.78f*cosf(depthPhase)+.21f*sinf(air)+.12f*cosf(t*2+w);
        float bank=-.32f*depthWave+.105f*cosf(air)+.064f*sinf(t*7+v);
        float lift=g.altitude+.026f*sinf(2*t+w)+(.014f+.026f*near)*sinf(air)
                   +.012f*cosf(gust)+.011f*sinf(t*4+v);
        float y=lift+.053f*scale*pulse*sinf(phase-.73f);
        float rise=.052f*cosf(t*2+w)+(.042f+.078f*near)*cosf(air)
                  -.012f*g.gust*sinf(gust)+.044f*cosf(t*4+v);
        float pitch=-atanf(2.45f*rise/g.passes)+.012f*pulse*cosf(phase);
        float depth=.83f-scale*7.7f;
        float haze=std::clamp(.39f-scale*8.4f,.015f,.34f);
        Instance a={{x,y,scale,depth},{pitch,yaw,bank,g.direction},{arm,hand,fold,phase},
                    {g.white,haze,0,t}};
        main.push_back(a);
        float mirror=.867f+.024f*x+scale*5.35f;
        if(scale>.013f && mirror-y<1.10f) {
            a.value.z=mirror;
            reflections.push_back(a);
        }
    }
    main.insert(main.end(),reflections.begin(),reflections.end());
    return main;
}


static void ensure(bool ok,NSString *what,NSError *error=nil) {
    if(!ok) {fprintf(stderr,"%s %s\n",what.UTF8String,error.localizedDescription.UTF8String?:"");exit(2);}
}
static NSURL *url(NSString *name) {return [NSURL fileURLWithPath:name];}
int main(int argc,char **argv) {
    @autoreleasepool {
        bool movie=argc>1 && !strcmp(argv[1],"movie");
        NSString *dest=argc>2 ? [NSString stringWithUTF8String:argv[2]]:@"coast-frame.png";
        ensure(![[NSFileManager defaultManager] fileExistsAtPath:dest],@"Destination exists");
        NSString *name=argc>4 ? [NSString stringWithUTF8String:argv[4]]:@"shore";
        bool sea=[name isEqualToString:@"shore"],road=[name isEqualToString:@"road"];
        bool valley=road || [name isEqualToString:@"lake"] || [name isEqualToString:@"meadow"];
        ensure(sea || valley || [name isEqualToString:@"sunset"] || [name isEqualToString:@"clouds"],@"Unknown view");
        const int W=sea?1536:1344,H=sea?1024:(road?1080:896);
        const int fps=sea?30:20,frames=fps*(sea?duration:12);
        NSError *err=nil;
        id<MTLDevice> gpu=MTLCreateSystemDefaultDevice();
        ensure(gpu!=nil,@"Metal unavailable");
        id<MTLCommandQueue> queue=[gpu newCommandQueue];
        NSString *code=[NSString stringWithContentsOfFile:@"Tools/CoastFlight.metal" encoding:NSUTF8StringEncoding error:&err];
        if(!sea) {
            NSString *extra=[NSString stringWithContentsOfFile:valley?@"Tools/Valley.metal":@"Tools/Twilight.metal"
                                                     encoding:NSUTF8StringEncoding error:&err];
            ensure(extra!=nil,@"Scene shader",err);
            code=[code stringByAppendingFormat:@"\n%@",extra];
        }
        id<MTLLibrary> lib=[gpu newLibraryWithSource:code options:nil error:&err];
        ensure(lib!=nil,@"Shader",err);
        NSUInteger samples=(sea && [gpu supportsTextureSampleCount:4])?4:1;
        auto pipeline=[&](NSString *vert,NSString *frag,bool blend)->id<MTLRenderPipelineState> {
            MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];
            p.vertexFunction=[lib newFunctionWithName:vert];
            p.fragmentFunction=[lib newFunctionWithName:frag];
            p.rasterSampleCount=samples;
            p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
            auto target=p.colorAttachments[0];
            target.pixelFormat=MTLPixelFormatBGRA8Unorm;
            target.blendingEnabled=blend;
            target.sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;
            target.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
            target.destinationAlphaBlendFactor=MTLBlendFactorOne;
            target.sourceAlphaBlendFactor=MTLBlendFactorZero;
            NSError *e=nil;
            id<MTLRenderPipelineState> result=[gpu newRenderPipelineStateWithDescriptor:p error:&e];
            ensure(result!=nil,@"Pipeline",e);
            return result;
        };
        id<MTLRenderPipelineState> scene=pipeline(@"backdrop",name,false);
        id<MTLRenderPipelineState> flock=pipeline(@"flight",@"plumage",true);
        auto target=[&](MTLPixelFormat format)->id<MTLTexture>{
            auto d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:W height:H mipmapped:NO];
            d.usage=MTLTextureUsageRenderTarget;
            d.textureType=samples>1 ? MTLTextureType2DMultisample:MTLTextureType2D;
            d.sampleCount=samples;d.storageMode=MTLStorageModePrivate;
            return [gpu newTextureWithDescriptor:d];
        };
        id<MTLTexture> msaa=samples>1 ? target(MTLPixelFormatBGRA8Unorm):nil;
        id<MTLTexture> depth=target(MTLPixelFormatDepth32Float);
        auto dd=[MTLDepthStencilDescriptor new];
        dd.depthCompareFunction=MTLCompareFunctionLessEqual;dd.depthWriteEnabled=YES;
        auto depthState=[gpu newDepthStencilStateWithDescriptor:dd];
        MTKTextureLoader *loader=[[MTKTextureLoader alloc] initWithDevice:gpu];
        id<MTLTexture> plate=[loader newTextureWithContentsOfURL:url(sea?@"Artwork/CoastPlate.png":[NSString stringWithFormat:@"Assets/Scenery/%@.jpg",name])
            options:@{MTKTextureLoaderOptionSRGB:@NO,MTKTextureLoaderOptionOrigin:MTKTextureLoaderOriginTopLeft} error:&err];
        ensure(plate!=nil,@"Clean plate",err);
        auto g=gull();auto positions=birds();
        auto mesh=[gpu newBufferWithBytes:g.data() length:g.size()*sizeof(Vertex) options:MTLResourceStorageModeShared];
        auto flight=[gpu newBufferWithLength:sizeof(Instance)*positions.size()*2 options:MTLResourceStorageModeShared];
        CVMetalTextureCacheRef cache=nil;
        ensure(CVMetalTextureCacheCreate(NULL,NULL,gpu,NULL,&cache)==kCVReturnSuccess,@"Metal cache");
        NSDictionary *attr=@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferWidthKey:@(W),(id)kCVPixelBufferHeightKey:@(H),
            (id)kCVPixelBufferIOSurfacePropertiesKey:@{},(id)kCVPixelBufferMetalCompatibilityKey:@YES};
        AVAssetWriter *writer=nil;AVAssetWriterInput *track=nil;AVAssetWriterInputPixelBufferAdaptor *buffers=nil;
        if(movie) {
            writer=[AVAssetWriter assetWriterWithURL:url(dest) fileType:AVFileTypeMPEG4 error:&err];
            ensure(writer!=nil,@"Movie file",err);
            NSDictionary *props=@{AVVideoAverageBitRateKey:@(sea ? 8300000 : 4600000),AVVideoProfileLevelKey:AVVideoProfileLevelH264HighAutoLevel,
                                   AVVideoExpectedSourceFrameRateKey:@(fps),AVVideoMaxKeyFrameIntervalKey:@(fps*2),
                                   AVVideoAllowFrameReorderingKey:@NO};
            NSDictionary *output=@{AVVideoWidthKey:@(W),AVVideoHeightKey:@(H),AVVideoCodecKey:AVVideoCodecTypeH264,
                                   AVVideoCompressionPropertiesKey:props,
                                   AVVideoColorPropertiesKey:@{AVVideoColorPrimariesKey:AVVideoColorPrimaries_ITU_R_709_2,
                                    AVVideoTransferFunctionKey:AVVideoTransferFunction_ITU_R_709_2,
                                    AVVideoYCbCrMatrixKey:AVVideoYCbCrMatrix_ITU_R_709_2}};
            track=[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:output];
            track.expectsMediaDataInRealTime=NO;
            buffers=[AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:track
                                                                         sourcePixelBufferAttributes:attr];
            ensure([writer canAddInput:track],@"Cannot attach video");
            [writer addInput:track];
            ensure([writer startWriting],@"Encoder",writer.error);
            [writer startSessionAtSourceTime:kCMTimeZero];
        }
        for(int i=0;i<(movie?frames:1);i++) @autoreleasepool {
            int j=movie?i:(argc>3 ? atoi(argv[3]):0);
            float time=float(j)/frames;
            auto birds=sea ? pose(positions,time):Group{};
            if(sea)memcpy(flight.contents,birds.data(),sizeof(Instance)*birds.size());
            CVPixelBufferRef pixel=nil;
            if(movie) {
                int tries=0;
                while(!track.readyForMoreMediaData && writer.status==AVAssetWriterStatusWriting && tries++<2000)usleep(5000);
                ensure(track.readyForMoreMediaData,@"Video frame queue",writer.error);
                ensure(CVPixelBufferPoolCreatePixelBuffer(NULL,buffers.pixelBufferPool,&pixel)==0,@"Pixel pool");
            } else {
                ensure(CVPixelBufferCreate(NULL,W,H,kCVPixelFormatType_32BGRA,(__bridge CFDictionaryRef)attr,&pixel)==0,@"Pixel buffer");
            }
            CVMetalTextureRef surface=nil;
            ensure(CVMetalTextureCacheCreateTextureFromImage(NULL,cache,pixel,NULL,MTLPixelFormatBGRA8Unorm,W,H,0,&surface)==0,@"Texture");
            id<MTLTexture> image=CVMetalTextureGetTexture(surface);
            auto r=[MTLRenderPassDescriptor renderPassDescriptor];
            auto color=r.colorAttachments[0];
            color.texture=msaa ?: image;
            color.loadAction=MTLLoadActionDontCare;
            color.storeAction=msaa ? MTLStoreActionMultisampleResolve:MTLStoreActionStore;
            if(msaa)color.resolveTexture=image;
            r.depthAttachment.texture=depth;
            r.depthAttachment.loadAction=MTLLoadActionClear;r.depthAttachment.clearDepth=1.;
            r.depthAttachment.storeAction=MTLStoreActionDontCare;
            auto cmd=[queue commandBuffer];
            auto render=[cmd renderCommandEncoderWithDescriptor:r];
            [render setRenderPipelineState:scene];
            [render setFragmentTexture:plate atIndex:0];
            [render setFragmentBytes:&time length:sizeof(time) atIndex:0];
            [render drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            if(sea) {
                [render setRenderPipelineState:flock];
                [render setDepthStencilState:depthState];
                [render setVertexBuffer:mesh offset:0 atIndex:0];
                [render setVertexBuffer:flight offset:0 atIndex:1];
                [render drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:g.size() instanceCount:birds.size()];
            }
            [render endEncoding];[cmd commit];[cmd waitUntilCompleted];
            ensure(cmd.status==MTLCommandBufferStatusCompleted,@"Render failed",cmd.error);
            CFRelease(surface);
            if(movie) {
                ensure([buffers appendPixelBuffer:pixel withPresentationTime:CMTimeMake(i,fps)],@"Encoding",writer.error);
                if(i%150==0) {printf("Rendered %d/%d frames\n",i,frames);fflush(stdout);}
                // A short offline export at a deliberately relaxed cadence.
                // Only a single command buffer ever runs at a time.
                usleep(sea ? 84000:69000);
            } else {
                CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                CVPixelBufferLockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly);
                CGContextRef c=CGBitmapContextCreate(CVPixelBufferGetBaseAddress(pixel),W,H,8,CVPixelBufferGetBytesPerRow(pixel),space,
                                                     kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
                CGImageRef pic=CGBitmapContextCreateImage(c);
                CGImageDestinationRef out=CGImageDestinationCreateWithURL((__bridge CFURLRef)url(dest),CFSTR("public.png"),1,NULL);
                CGImageDestinationAddImage(out,pic,NULL);ensure(CGImageDestinationFinalize(out),@"Proof frame");
                CFRelease(out);CGImageRelease(pic);CGContextRelease(c);
                CVPixelBufferUnlockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly);CGColorSpaceRelease(space);
            }
            CVPixelBufferRelease(pixel);
        }
        if(movie) {
            [track markAsFinished];[writer endSessionAtSourceTime:CMTimeMake(frames,fps)];
            auto wait=dispatch_semaphore_create(0);
            [writer finishWritingWithCompletionHandler:^{dispatch_semaphore_signal(wait);}];
            dispatch_semaphore_wait(wait,DISPATCH_TIME_FOREVER);
            ensure(writer.status==AVAssetWriterStatusCompleted,@"Finalize",writer.error);
        }
        CFRelease(cache);
        printf("%s\n",dest.UTF8String);
    }
    return 0;
}
