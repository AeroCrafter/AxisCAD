import AppKit
import SceneKit
import SwiftUI
import simd

enum DocumentCategory:Int,CaseIterable {
    case all,part,assembly,drawing,project,exchange
    var title:String{["全部类型","零件","装配体","工程图","AxisCAD 工程","交换文件"][rawValue]}
    var image:String{
        switch self{case .assembly:return "asmTemplate";case .drawing:return "drawingTemplate";default:return "partTemplate"}
    }
    var symbol:String{
        switch self{case .assembly:return "square.stack.3d.up";case .drawing:return "doc.text";default:return "cube"}
    }
    static func kind(_ file:URL)->Self{
        switch file.pathExtension.lowercased(){
        case "sldprt":return .part
        case "sldasm":return .assembly
        case "slddrw","pdf":return .drawing
        case "axis":return .project
        default:return .exchange
        }
    }
}

// Generate thumbnails in an independent modeler and SceneKit scene. There is
// one worker, so scrolling a long list cannot flood the machine with rebuilds.
final class ModelArtwork:@unchecked Sendable {
    static let shared=ModelArtwork()
    private let queue=OperationQueue()
    private var renderer:SCNRenderer?
    private let memo=NSCache<NSString,NSImage>()
    private final class ResultBox:@unchecked Sendable{var image:NSImage?}
    private init(){
        queue.maxConcurrentOperationCount=1
        queue.qualityOfService = .utility
        queue.name="AxisCAD.document-previews"
        memo.countLimit=96
        memo.totalCostLimit=24*1024*1024
    }
    static var directory:URL{
        #if AXIS_TEST
        if let dir=ProcessInfo.processInfo.environment["AXIS_SMOKE"]{
            return URL(fileURLWithPath:dir).appendingPathComponent("preview-cache")
        }
        #endif
        return FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("studio.aerocrafter.AxisCAD/Documents",isDirectory:true)
    }
    static func samplePath(_ i:Int)->URL{directory.appendingPathComponent("Sample-v3-\(i).png")}
    static func fileDate(_ url:URL)->Date?{
        try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
    }
    private func draw(_ bodies:[Piece],project:Project)->NSImage?{
        guard !bodies.isEmpty else{return nil}
        if renderer==nil,let device=MTLCreateSystemDefaultDevice(){renderer=SCNRenderer(device:device,options:nil)}
        guard let renderer else{return nil}
        let scene=SCNScene()
        scene.background.contents=rgb("F6F7F8")
        let view=SCNNode()
        let lens=SCNCamera()
        lens.usesOrthographicProjection=true;view.camera=lens
        let right=SIMD3<Double>(0.8,0.6,0),up=SIMD3<Double>(-0.36,0.48,0.8)
        let front=simd_cross(right,up)
        var low=SIMD3<Double>(repeating:Double.infinity),high = -low
        var count=0
        for piece in bodies{
            let node=SCNNode()
            if let data=piece.surf["verts"] as? Data,!data.isEmpty,let n=piece.surf["normals"] as? Data{
                let look=project.look(piece)
                let color=look.body?.color ?? look.baseColor
                node.geometry=surface(data,n,rgb(color))
                node.geometry?.materials=[ModelShading.material(color)]
                count+=1
            }
            if let wire=piece.surf["lines"] as? Data,!wire.isEmpty{
                let line=SCNNode(geometry:surface(wire,nil,rgb("354958")))
                line.renderingOrder=5
                node.addChildNode(line)
                count+=1
            }
            scene.rootNode.addChildNode(node)
            let a=piece.lo,b=piece.hi
            for x in [a[0],b[0]]{for y in [a[1],b[1]]{for z in [a[2],b[2]]{
                let p=SIMD3(x,y,z)
                let v=SIMD3(simd_dot(p,right),simd_dot(p,up),simd_dot(p,front))
                low=simd_min(low,v);high=simd_max(high,v)
            }}}
        }
        guard count>0 else{return nil}
        let d=high-low,mid=(high+low)*0.5
        let center=right*mid.x+up*mid.y+front*mid.z
        let span=max(max(d.x/1.5,d.y)*0.55,0.001)
        guard span.isFinite else{return nil}
        let range=max(span,d.z)*4
        let cameraPosition=center+range*front
        lens.orthographicScale=span;lens.zNear=max(range*0.001,0.000001);lens.zFar=range*2
        view.position=SCNVector3(cameraPosition.x,cameraPosition.y,cameraPosition.z)
        view.look(at:SCNVector3(center.x,center.y,center.z),up:SCNVector3(0,0,1),localFront:SCNVector3(0,0,-1))
        for (type,power,angle) in [(SCNLight.LightType.ambient,330.0,SCNVector3Zero),
          (.directional,720,SCNVector3(-0.72,-0.48,0)),(.directional,360,SCNVector3(0.5,0.83,0))]{
            let light=SCNLight();light.type=type;light.intensity=power
            let holder=SCNNode();holder.light=light;holder.eulerAngles=angle
            view.addChildNode(holder)
        }
        scene.rootNode.addChildNode(view)
        renderer.scene=scene;renderer.pointOfView=view
        defer{renderer.scene=nil;renderer.pointOfView=nil}
        return renderer.snapshot(atTime:0,with:CGSize(width:336,height:224),antialiasingMode:.multisampling4X)
    }
    private func built(_ project:Project)->NSImage?{
        var project=project
        guard project.features.count<=80,project.assets.isEmpty,
              project.features.allSatisfy({$0.kind != "import" && ($0.p["count"] ?? 1)<=80}) else{return nil}
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("AxisThumb-"+UUID().uuidString)
        guard let request=try? project.buildRequest(in:folder) else{return nil}
        let result=AxisKernel().request(request)
        guard let raw=result["bodies"] as? [Dict] else{return nil}
        let names=Set(project.activeFeatures.filter{["sketch","reference","helix"].contains($0.kind)}.map(\.id))
        let body=raw.map(Piece.init).filter{!project.hidden.contains($0.id)}
        let actual=body.filter{!names.contains($0.id)}
        return draw(actual.isEmpty ? body:actual,project:project)
    }
    private func reduced(_ image:NSImage)->NSImage?{
        guard let raw=image.cgImage(forProposedRect:nil,context:nil,hints:nil),
              raw.width>0,raw.height>0 else{return nil}
        let scale=min(1.0,min(336.0/Double(raw.width),224.0/Double(raw.height)))
        let width=max(1,Int(Double(raw.width)*scale)),height=max(1,Int(Double(raw.height)*scale))
        guard let c=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
                              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else{return nil}
        c.interpolationQuality = .high
        c.draw(raw,in:CGRect(x:0,y:0,width:width,height:height))
        guard let result=c.makeImage() else{return nil}
        return NSImage(cgImage:result,size:NSSize(width:width,height:height))
    }
    static func save(_ image:NSImage,to url:URL){
        guard let tiff=image.tiffRepresentation,let data=NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]) else{return}
        try? FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try? data.write(to:url,options:.atomic)
    }
    private func resolve(_ file:URL?,sample:Int?,cache:URL,provided:NSImage?)->NSImage?{
        let stamp=file.flatMap(Self.fileDate)
        let cacheKey=(cache.path+"#"+String(stamp?.timeIntervalSince1970 ?? 0)) as NSString
        if let hit=memo.object(forKey:cacheKey){return hit}
        if let date=Self.fileDate(cache),date >= (stamp ?? .distantPast),let image=NSImage(contentsOf:cache){
            memo.setObject(image,forKey:cacheKey,cost:336*224*4);return image
        }
        let image:NSImage?
        if let provided{image=reduced(provided)}
        else if let sample,Studio.samples.indices.contains(sample){image=built(Studio.samples[sample].make())}
        else if let file,DocumentCategory.kind(file) == .project,
             let props=try? file.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.volumeIsLocalKey,.isUbiquitousItemKey]),
             props.isRegularFile==true,props.isUbiquitousItem != true,props.volumeIsLocal==true,
             (props.fileSize ?? Int.max)<512*1024,let doc=try? Project.readProject(file){
            image=built(doc)
        }else{return nil}
        guard let image else{return nil}
        if let file,Self.fileDate(file) != stamp{return nil}
        Self.save(image,to:cache)
        memo.setObject(image,forKey:cacheKey,cost:336*224*4)
        return image
    }
    func image(_ url:URL?,sample:Int?,provided:NSImage?=nil)async->NSImage?{
        guard let dest=url.map(RecentModels.thumbnail) ?? sample.map(Self.samplePath) else{return nil}
        let task=BlockOperation(),box=ResultBox()
        return await withTaskCancellationHandler(operation:{
            await withCheckedContinuation{promise in
                task.addExecutionBlock{[weak task] in
                    guard task?.isCancelled==false else{return}
                    box.image=autoreleasepool{self.resolve(url,sample:sample,cache:dest,provided:provided)}
                }
                task.completionBlock={promise.resume(returning:box.image)}
                queue.addOperation(task)
            }
        },onCancel:{task.cancel()})
    }
}

struct ModelTile:View{
    var file:URL?
    var sample:Int?
    var provided:NSImage?
    var icon:String?
    @State private var image:NSImage?
    var body:some View{
        let category=file.map(DocumentCategory.kind) ?? .part
        Group{
            if let image{
                Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
            }else if let icon{CommandIcon(id:icon,size:28)}
            else{DeskGlyph(category.image,category.symbol,42)}
        }.task(id:file?.path ?? String(sample ?? -1)){
            let result=await ModelArtwork.shared.image(file,sample:sample,provided:provided)
            if !Task.isCancelled{image=result}
        }.accessibilityHidden(true)
    }
}
