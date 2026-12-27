import AppKit
import UniformTypeIdentifiers
import ImageIO
import SwiftUI

// Store only a scene key and an optional app-owned photo ID. The original
// volume, path and file name never need to travel with a room backup.
enum Landscape:String,CaseIterable,Identifiable {
    case coast,road,meadow,lake,clouds,sunset,stars,train,bay,personal
    // Personal pictures are animated only following an explicit selection.
    static let rotation=allCases.filter{$0 != .personal}
    var film:String? {
        switch self {
        case .coast:return "Seabirds/Coast.mp4"
        case .road,.meadow,.lake,.clouds,.sunset:return "Scenery/"+rawValue+".mp4"
        case .train,.stars,.bay,.personal:return nil
        }
    }
    var id:String {rawValue}
    var title:String {
        switch self {
        case .coast:return "追着海风"
        case .road:return "雪山公路"
        case .meadow:return "夏日草坡"
        case .lake:return "松林蓝湖"
        case .clouds:return "山间云海"
        case .sunset:return "落日余温"
        case .stars:return "银河来信"
        case .train:return "雨夜列车"
        case .bay:return "像素海湾"
        case .personal:return "我的照片"
        }
    }
    var credit:String {
        let photographer:String
        switch self {
        case .coast:photographer="Raimond Klavins"
        case .road:photographer="Andrew Maranta"
        case .meadow:photographer="Se. Tsuchiya"
        case .lake:photographer="Andrew Svk"
        case .clouds:photographer="David Zieglgänsberger"
        case .sunset:return "Simon Infanger · Unsplash 原图 · AI 调光重绘"
        case .stars,.train:photographer="Dns Dgn"
        case .bay:return "听屿音乐 · 随歌曲变换"
        case .personal:return "保存在这台 Mac 上"
        }
        return photographer+"  ·  Unsplash"
    }
}

struct SceneryStyle:Codable,Equatable {
    var selected=Landscape.coast.rawValue
    var shade=0
    var personal:UUID?
    // A missing value on pre-1.8 profiles means automatic motion.
    var motion:Bool?
    var scene:Landscape {
        guard let option=Landscape(rawValue:selected),option != .personal || personal != nil else {return .coast}
        return option
    }
    var level:Int {max(0,min(2,shade))}
    var darkness:Double {[0.0,0.20,0.42][level]}
    func request(_ item:Landscape,folder:URL)->SceneRequest? {
        switch item {
        case .bay:return nil
        case .train:return SceneRequest(key:"train",file:asset("Scenery/stars.jpg"),personal:false)
        case .personal:
            guard let id=personal else {return nil}
            return SceneRequest(key:id.uuidString,file:SceneRequest.privateFile(id,in:folder),personal:true)
        default:
            return SceneRequest(key:item.rawValue,file:asset("Scenery/"+item.rawValue+".jpg"),personal:false)
        }
    }
}

struct SceneRequest:Equatable {
    let key:String
    let file:URL
    let personal:Bool
    static func privateFile(_ id:UUID,in folder:URL)->URL {
        folder.appendingPathComponent("Scenery",isDirectory:true).appendingPathComponent(id.uuidString+".jpg")
    }
}

final class ScenePhoto {
    let key:String
    let image:CGImage
    let glass:SceneryGlass?
    init(_ key:String,_ image:CGImage) {
        self.key=key;self.image=image
        glass=SceneryGlass(key:key,image:image)
    }
}

// Image I/O and the refraction samples share this serial executor.
// A row of small thumbnails should never pin nine decoded full-size photos.
actor SceneryStore {
    static let shared=SceneryStore()
    #if TEST_ROOM
    private(set) var fullLoads=0
    #endif
    private let photos=NSCache<NSString,ScenePhoto>()
    private let small=NSCache<NSString,CGImage>()
    private var shelf:ScenePhoto?

    // Match the player’s framing. Adjust exposure once on the static photograph.
    // The coast stays continuous through the shelf controls and the deck.
    func shelfScene() -> ScenePhoto? {
        if let shelf = shelf { return shelf }
        guard !Task.isCancelled,
              let coast = try? decode(asset("Scenery/coast.jpg"), side: 1600) else { return nil }
        let height = min(coast.height, coast.width * 5 / 8)
        let frame = CGRect(x: 0, y: (coast.height - height) / 2, width: coast.width, height: height)
        guard let slice = coast.cropping(to: frame), !Task.isCancelled else { return nil }
        // White captions cross the bright reflections just below the covers.
        // Grade the original pixels once, preserving the detail in the waves
        // and keeping the toolbar and deck free of any background fill.
        let view = bitmap(slice.width, slice.height) { pen in
            let c = pen.c
            let bounds = CGRect(x:0, y:0, width:slice.width, height:slice.height)
            c.saveGState()
            c.translateBy(x:0, y:bounds.height)
            c.scaleBy(x:1, y:-1)
            c.draw(slice, in:bounds)
            c.restoreGState()

            let stops:[CGFloat] = [0, 0.10, 0.19, 0.55, 0.67, 0.75, 0.83, 0.93, 1]
            let shade:[CGFloat] = [0.47, 0.43, 0, 0, 0.43, 0.56, 0.43, 0.20, 0.12]
            let colors = shade.map { rgb(0x051d32, $0) }
            if let gradient = CGGradient(colorsSpace:pixelSpace, colors:colors as CFArray, locations:stops) {
                c.drawLinearGradient(gradient, start:.zero, end:CGPoint(x:0,y:bounds.height), options:[])
            }
        }
        let result = ScenePhoto("shelf-daylight", view)
        shelf = result
        return result
    }
    func studioScene(_ tone:AlbumLight)->ScenePhoto? {
        guard !Task.isCancelled else {return nil}
        let key="studio-\(tone.first)-\(tone.second)"
        if let hit=photos.object(forKey:key as NSString) {return hit}
        let panel=bitmap(1344,840) {p in
            let c=p.c
            c.setShouldAntialias(true)
            c.setFillColor(rgb(0x111f2b));c.fill(CGRect(x:0,y:0,width:1344,height:840))
            func bounce(_ hue:Int,_ at:CGPoint,_ strength:CGFloat) {
                let colors=[rgb(hue,strength),rgb(hue,0)] as CFArray
                guard let falloff=CGGradient(colorsSpace:pixelSpace,colors:colors,locations:[0,1]) else {return}
                c.drawRadialGradient(falloff,startCenter:at,startRadius:0,endCenter:at,endRadius:706,options:[])
            }
            bounce(tone.first,CGPoint(x:262,y:260),0.18)
            bounce(tone.second,CGPoint(x:1200,y:766),0.16)
            for y in stride(from:13,to:840,by:26) {
                let amount=min(1,CGFloat(min(y,840-y))/210)*0.13
                c.setFillColor(rgb(0xb8dfed,amount))
                for x in stride(from:13,to:1344,by:26) {
                    c.fillEllipse(in:CGRect(x:CGFloat(x),y:CGFloat(y),width:1.65,height:1.65))
                }
            }
        }
        guard !Task.isCancelled else {return nil}
        let result=ScenePhoto(key,panel)
        photos.setObject(result,forKey:key as NSString,cost:panel.bytesPerRow*panel.height+1_150_000)
        return result
    }
    func bayGlass(_ index:Int)->SceneryGlass? {
        let key="pixel-bay-"+String(index)
        if let hit=photos.object(forKey:key as NSString) {return hit.glass}
        let scene=ScenePhoto(key,RecordArt.bays[index])
        photos.setObject(scene,forKey:key as NSString,cost:1_350_000)
        return scene.glass
    }
    private init() {
        photos.countLimit=2;photos.totalCostLimit=54*1024*1024
        small.countLimit=10;small.totalCostLimit=5*1024*1024
    }
    enum Issue:Error {case unreadable,tooLarge,write}
    private func decode(_ url:URL,side:Int)throws->CGImage {
        guard url.isFileURL,
              let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile==true,info.isSymbolicLink != true,let bytes=info.fileSize,bytes>0
        else {throw Issue.unreadable}
        guard bytes<=120*1024*1024 else {throw Issue.tooLarge}
        let opts=[kCGImageSourceShouldCache:false] as CFDictionary
        guard let source=CGImageSourceCreateWithURL(url as CFURL,opts),CGImageSourceGetCount(source)>0,
              let type=CGImageSourceGetType(source),let kind=UTType(type as String),kind.conforms(to:.image),
              let p=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w=p[kCGImagePropertyPixelWidth] as? Int,let h=p[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0 else {throw Issue.unreadable}
        guard w<=64000,h<=64000,w*h<=160_000_000 else {throw Issue.tooLarge}
        let options:[CFString:Any]=[
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceShouldCacheImmediately:true,
            kCGImageSourceThumbnailMaxPixelSize:min(side,max(w,h))]
        guard let result=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source,0) == .statusComplete else {throw Issue.unreadable}
        return result
    }
    private func directoryOK(_ file:URL)->Bool {
        let base=file.deletingLastPathComponent()
        guard let values=try? base.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]) else {return false}
        return values.isDirectory==true && values.isSymbolicLink != true
    }
    private func readable(_ request:SceneRequest)->Bool {
        !request.personal || (directoryOK(request.file) && FileManager.default.fileExists(atPath:request.file.path))
    }
    func photo(_ request:SceneRequest)->ScenePhoto? {
        guard !Task.isCancelled,readable(request) else {return nil}
        if let hit=photos.object(forKey:request.key as NSString){return hit}
        guard let bitmap=try? decode(request.file,side:2880),!Task.isCancelled else {return nil}
        #if TEST_ROOM
        fullLoads+=1
        #endif
        let shot=ScenePhoto(request.key,bitmap)
        photos.setObject(shot,forKey:request.key as NSString,cost:bitmap.bytesPerRow*bitmap.height+1_110_000)
        return shot
    }
    func thumbnail(_ request:SceneRequest)->CGImage? {
        guard !Task.isCancelled,readable(request) else {return nil}
        if let hit=small.object(forKey:request.key as NSString){return hit}
        guard let bitmap=try? decode(request.file,side:288),!Task.isCancelled else {return nil}
        small.setObject(bitmap,forKey:request.key as NSString,cost:bitmap.bytesPerRow*bitmap.height)
        return bitmap
    }
    func copyPhoto(_ source:URL,to folder:URL)throws->UUID {
        let image=try decode(source,side:2880)
        let buffer=NSMutableData()
        guard let target=CGImageDestinationCreateWithData(buffer,UTType.jpeg.identifier as CFString,1,nil)
        else {throw Issue.write}
        // Starting with pixels also drops the camera's GPS and EXIF tags.
        let options=[kCGImageDestinationLossyCompressionQuality:0.93] as CFDictionary
        CGImageDestinationAddImage(target,image,options)
        guard CGImageDestinationFinalize(target) else {throw Issue.write}
        let id=UUID()
        let output=SceneRequest.privateFile(id,in:folder)
        try FileManager.default.createDirectory(at:output.deletingLastPathComponent(),withIntermediateDirectories:true)
        guard directoryOK(output),!FileManager.default.fileExists(atPath:output.path) else {throw Issue.write}
        try (buffer as Data).write(to:output,options:.atomic)
        do {_=try decode(output,side:288)} catch {
            try? FileManager.default.removeItem(at:output)
            throw Issue.write
        }
        return id
    }
    func discard(_ id:UUID,in folder:URL) {
        let file=SceneRequest.privateFile(id,in:folder)
        photos.removeObject(forKey:id.uuidString as NSString)
        small.removeObject(forKey:id.uuidString as NSString)
        guard directoryOK(file),let info=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
              info.isRegularFile==true,info.isSymbolicLink != true else {return}
        try? FileManager.default.removeItem(at:file)
    }
}

extension Home {
    var scenery:SceneryStyle {
        var choice=data.scenery ?? SceneryStyle()
        if data.extras.autoScene {choice.selected=Landscape.rotation[sceneTurn].rawValue}
        return choice
    }
    func toggleScenes() {
        guard listening.dialog==nil,library.rows[currentTrack.id]?.canPlay==true else {return}
        if panel != .music {open(.music)}
        if !listening.showingPlayer || listening.studio {showPlayer(true)}
        chooseScene(!listening.choosingScene)
    }
    func chooseScene(_ show:Bool) {
        guard panel == .music,listening.showingPlayer,!listening.studio else {return}
        changeMusicView(0.26){listening.choosingScene=show}
    }
    func showPanorama(_ show:Bool) {
        guard panel == .music,listening.showingPlayer,!listening.studio else {return}
        if immersiveRequested {endLandscape?()}
        var ui=listening
        ui.choosingScene=false;ui.panorama=show
        changeMusicView(0.31){listening=ui}
    }
    func selectLandscape(_ next:Landscape) {
        if next == .personal,scenery.personal==nil {pickPhoto();return}
        guard scenery.scene != next || data.extras.autoScene else {return}
        var style=scenery
        if data.extras.autoScene {configure{$0.autoScene=false}}
        style.selected=next.rawValue
        changeMusicView(0.23){data.scenery=style}
    }
    func toggleSceneMotion() {
        var style=data.scenery ?? SceneryStyle()
        style.motion = style.motion == false
        data.scenery=style
    }
    func dimLandscape(_ index:Int) {
        guard (0...2).contains(index),index != scenery.level else {return}
        var style=data.scenery ?? SceneryStyle()
        style.shade=index
        changeMusicView(0.28){data.scenery=style}
    }
    func sceneryKey(_ event:NSEvent)->Bool {
        guard panel == .music,listening.choosingScene,listening.dialog==nil else {return false}
        switch event.keyCode {
        case 123,124:
            let options=Landscape.allCases.filter{$0 != .personal || scenery.personal != nil}
            let index=options.firstIndex(of:scenery.scene) ?? 0
            selectLandscape(options[(index+options.count+(event.keyCode==123 ? -1:1))%options.count])
            return true
        case 36,76:chooseScene(false);return true
        default:return false
        }
    }
    func pickPhoto() {
        guard !savingPhoto,let window=scene?.window,window.attachedSheet==nil else {return}
        let picker=NSOpenPanel()
        picker.title="选择听歌背景"
        picker.message="照片仅在这台 Mac 上使用。更换时会替换「我的照片」里的副本，保留原文件。"
        picker.prompt="用作背景"
        picker.canChooseDirectories=false
        picker.allowsMultipleSelection=false
        picker.allowedContentTypes=[.jpeg,.png,.heic,.heif,.tiff,.webP]
        picker.beginSheetModal(for:window){[weak self] response in
            guard let owner=self,response == .OK,let url=picker.url else {return}
            Task { @MainActor in await owner.importPhoto(url) }
        }
    }
    // Commit a new ID before deleting the previous, app-owned copy. A bad
    // image, cancelled panel or a full disk leaves the last scene available.
    @MainActor private func commitPhoto(_ id:UUID?,activate:Bool) async {
        let old=data.scenery
        let rotate=data.extras.autoScene
        var next=data.scenery ?? SceneryStyle()
        let previous=next.personal
        next.personal=id
        if activate {next.selected=Landscape.personal.rawValue}
        else if id==nil,next.selected==Landscape.personal.rawValue {next.selected=Landscape.coast.rawValue}
        if activate && rotate {configure{$0.autoScene=false}}
        data.scenery=next
        flush()
        if dirty {
            data.scenery=old
            if activate && rotate {configure{$0.autoScene=true}}
            if let id=id {await SceneryStore.shared.discard(id,in:folder)}
            return
        }
        if let previous=previous,previous != id {await SceneryStore.shared.discard(previous,in:folder)}
    }
    @MainActor func importPhoto(_ source:URL) async {
        guard !savingPhoto else {return}
        savingPhoto=true
        defer {savingPhoto=false}
        let selected=scenery.scene
        do {
            let id=try await SceneryStore.shared.copyPhoto(source,to:folder)
            await commitPhoto(id,activate:scenery.scene==selected)
        } catch SceneryStore.Issue.tooLarge {toast("照片太大，请选一张 120 MB 以内的照片")}
        catch SceneryStore.Issue.unreadable {toast("读不到这张照片，原背景已保留")}
        catch {toast("无法保存照片，请检查磁盘空间和文件权限")}
    }
    @MainActor func removePhoto() async {
        guard !savingPhoto,scenery.personal != nil else {return}
        savingPhoto=true
        defer {savingPhoto=false}
        await commitPhoto(nil,activate:false)
    }
    func missingScene(_ request:SceneRequest) {
        guard scenery.request(scenery.scene,folder:folder)==request else {return}
        var style=scenery
        if request.personal {style.personal=nil}
        if data.extras.autoScene {configure{$0.autoScene=false}}
        style.selected=(request.key==Landscape.coast.rawValue ? Landscape.bay:Landscape.coast).rawValue
        data.scenery=style
        toast("这张背景暂时无法读取，已切换到内置背景")
    }
}
