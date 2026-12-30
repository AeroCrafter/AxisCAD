import SwiftUI
import SceneKit
import Cocoa

func surface(_ verts:Data,_ norm:Data?=nil,_ col:NSColor)->SCNGeometry {
    let count=verts.count/12
    func source(_ v:Data,_ type:SCNGeometrySource.Semantic)->SCNGeometrySource{
        SCNGeometrySource(data:v,semantic:type,vectorCount:count,usesFloatComponents:true,componentsPerVector:3,bytesPerComponent:4,dataOffset:0,dataStride:12)
    }
    var list=[source(verts,.vertex)]
    if let norm{list.append(source(norm,.normal));list.append(StudioLighting.coordinates(verts,norm))}
    let primitive=SCNGeometryElement(data:nil,primitiveType:norm==nil ? .line:.triangles,primitiveCount:count/(norm==nil ? 2:3),bytesPerIndex:4)
    let geo=SCNGeometry(sources:list,elements:[primitive])
    let mat=SCNMaterial();mat.diffuse.contents=col
    mat.lightingModel=norm==nil ? .constant:.blinn
    mat.specular.contents=NSColor(white:0.36,alpha:1);mat.shininess=0.28;mat.isDoubleSided=true
    geo.materials=[mat];return geo
}
extension SCNVector3 {
    init(_ v:[Double]){self.init(v[0],v[1],v[2])}
    var array:[Double]{[Double(x),Double(y),Double(z)]}
}
final class OrbitView:SCNView {
    let cameraNode=SCNNode(),stage=SCNNode(),floorGrid=SCNNode(),sun=SCNNode()
    let ground=SCNNode(),keyLight=SCNNode(),marker=SCNNode()
    var currentStyle = -1
    weak var studio:Studio?
    var stateID = -1, fitID = -1
    var eye=0.66,lift=0.65,radius=90.0,focusPoint=SCNVector3(),last=NSPoint.zero,dragged=false
    var roll=0.0
    var activeSheet:SketchPlane?
    var planeHover:ReferencePlane?
    var didPan=false, lastShow="",lastExp = -1.0
    var partNodes=[String:SCNNode](),renderMemo=[String:Piece]()
    let arrow=SCNNode(),highlight=SCNNode(),hoverNode=SCNNode(),preview=SCNNode(),wires=SCNNode()
    let guides=ViewGuides()
    var wireKey="",previewID = -1
    var depthDrag:DepthHandle?
    var blendDrag:FilletDrag?
    let previewOutline=SCNNode()
    var faceOffsets=[String:[Int]]()
    var looks=[String:Look]()
    var moveStart:Params?
    private var replacedPreviewID:String?
    var previewComponent:String?
    var hover:Pick?
    var tracking:NSTrackingArea?
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let tracking{removeTrackingArea(tracking)}
        let area=NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area);tracking=area
    }
    override var acceptsFirstResponder:Bool{true}
    override init(frame:CGRect,options:[String:Any]?=nil){
        super.init(frame:frame,options:options)
        let s=SCNScene();scene=s
        s.lightingEnvironment.contents=StudioLighting.environment
        s.lightingEnvironment.intensity=1.12
        let sky=NSImage(size:NSSize(width:8,height:1024))
        sky.lockFocus()
        NSGradient(colors:[rgb("F7F7F8"),rgb("E4E5E7"),rgb("D2D3D5")])?.draw(in:NSRect(x:0,y:0,width:8,height:1024),angle:90)
        sky.unlockFocus()
        s.background.contents=sky
        backgroundColor=rgb("E6EBF1");antialiasingMode = .multisampling4X
        guides.viewport=self;guides.frame=bounds;guides.autoresizingMask=[.width,.height];addSubview(guides)
        allowsCameraControl=false;autoenablesDefaultLighting=false;isPlaying=false
        cameraNode.camera=SCNCamera();cameraNode.camera?.usesOrthographicProjection=true
        cameraNode.camera?.projectionDirection = .vertical
        cameraNode.camera?.automaticallyAdjustsZRange=false
        cameraNode.camera?.orthographicScale=120
        cameraNode.camera?.zNear=0.01;cameraNode.camera?.zFar=1e6
        previewOutline.castsShadow=false
        previewOutline.renderingOrder=21
        preview.addChildNode(previewOutline)
        for n in [stage,cameraNode,floorGrid,arrow,highlight,hoverNode,preview,wires,marker,ground,keyLight]{s.rootNode.addChildNode(n)}
        for helper in [floorGrid,arrow,highlight,hoverNode,preview,wires,marker,ground]{helper.castsShadow=false}
        let key=SCNLight();key.type = .directional;key.intensity=410;key.castsShadow=false;keyLight.light=key
        let point=SCNSphere(radius:1);point.firstMaterial?.lightingModel = .constant;point.firstMaterial?.diffuse.contents=rgb("FF8122")
        marker.geometry=point;marker.isHidden=true
        pointOfView=cameraNode
        for (type,lightness,x,y,z) in [(SCNLight.LightType.ambient,275.0,0.0,0.0,0.0),(.directional,570.0,-1.1,0.35,-0.42),(.directional,325.0,1.1,-0.78,0.0),(.directional,265.0,0.1,1.7,2.9)]{
            let n=SCNNode(),l=SCNLight();l.type=type;l.intensity=lightness;n.light=l
            n.eulerAngles=SCNVector3(x,y,z);cameraNode.addChildNode(n)
        }
        let main=SCNLight();main.type = .directional;main.intensity=270;sun.light=main;sun.eulerAngles=SCNVector3(-0.32,-0.5,0.25);cameraNode.addChildNode(sun)
    }
    required init?(coder:NSCoder){fatalError()}
    func orient(_ i:Int){
        if i==8,let n=studio?.planeNormal{
            let d=simd_dot(cameraAxes.columns.2,n)>0.999999 ? -n:n
            if let frame=activeSheet ?? studio?.selectedSketch.map(SketchPlane.init) {
                setAxes(normal:d,up:frame.v)
            }else{
                roll=0
                eye=hypot(d.x,d.y)<1e-8 ? 0:atan2(d.x,-d.y)
                lift=asin(min(1,max(-1,d.z)))
            }
        }else if i != 5{
            roll=0
            let views:[(Double,Double)]=[(Double.pi/4,asin(1/sqrt(3.0))),(0,Double.pi*0.5),(0,0),(Double.pi/2,0),(0,-Double.pi/2),(0,0),(Double.pi,0),(-Double.pi/2,0)]
            (eye,lift)=views[min(views.count-1,max(0,i))]
        }
        if let plane=activeSheet {
            if i==5{fitSheet(plane,initial:false)}else{locate()}
            return
        }
        let pieces=Array(renderMemo.values)+(studio?.visibleSketches ?? [])
        var low=[Double](repeating:Double.infinity,count:3),high=low.map{-$0}
        for p in pieces{for i in 0...2{low[i]=min(low[i],p.lo[i]);high[i]=max(high[i],p.hi[i])}}
        if pieces.isEmpty{low=[-50,-40,0];high=[50,40,5]}
        focusPoint=SCNVector3(zip(low,high).map{($0+$1)*0.5})
        radius=max(1,sqrt(zip(low,high).map{($0-$1)*($0-$1)}.reduce(0,+))/2)
        let span=radius*1.04*max(1.0,Double(bounds.height/max(bounds.width,1)))*(1+(studio?.exploded ?? 0))
        cameraNode.camera?.orthographicScale=span
        cameraNode.camera?.zFar=1000*radius;cameraNode.camera?.zNear=0.0001*radius
        let pitch=pow(10.0,floor(log10(radius/3.0)))
        let step=radius/pitch>15 ? pitch*5:pitch
        var grid=[Float]()
        let z=Float(low[2]-max(radius*0.065,0.02))
        let x0=(low[0]+high[0])/2,y0=(low[1]+high[1])/2
        let size=Float(step*22)
        for j in -22...22{
            let d=Float(Double(j)*step)
            grid += [d,-size,z,d,size,z,-size,d,z,size,d,z]
        }
        let data=grid.withUnsafeBytes{Data($0)}
        floorGrid.geometry=surface(data,nil,rgb("DDE7EF"));floorGrid.position=SCNVector3(round(x0/step)*step,round(y0/step)*step,0)
        locate()
    }
    func refreshEdges(){
        let scale = bounds.height > 1 ? (cameraNode.camera?.orthographicScale ?? 1)/bounds.height : 0
        let bias=radius*0.0005
        let shift=cameraNode.convertVector(SCNVector3(0,0,bias),to:nil)
        let side=cameraNode.convertVector(SCNVector3(scale*0.54,scale*0.54,0),to:nil)
        let other=cameraNode.convertVector(SCNVector3(scale * -0.54,scale*0.54,0),to:nil)
        for node in partNodes.values{
            if let strokes=node.childNodes.first{
                strokes.position=shift
                if strokes.childNodes.count==2{
                    strokes.childNodes[0].position=side;strokes.childNodes[1].position=other
                }
            }
        }
        marker.scale=SCNVector3(scale*8,scale*8,scale*8)
    }
    func centerOrigin(){focusPoint=SCNVector3();locate()}
    func locate(){
        let dist=radius*6
        let axes=cameraAxes
        let offset=axes.columns.2 * dist
        cameraNode.position=SCNVector3(focusPoint.x+offset.x,focusPoint.y+offset.y,focusPoint.z+offset.z)
        cameraNode.simdOrientation=simd_quatf(vector:SIMD4<Float>(simd_quatd(axes).vector))
        updateSheet()
        refreshEdges()
        if let studio{ground.isHidden=lift<0.06 || !studio.shadows || studio.wireframe || studio.exploded>0 || studio.ghost || renderMemo.isEmpty || replacedPreviewID != nil}
        needsDisplay=true;guides.needsDisplay=true
    }
    private func showPreview(_ s:Studio) {
        guard let data=s.previewMesh else {preview.geometry=nil;previewOutline.geometry=nil;previewID = -1;return}
        guard previewID != s.previewID else {return}
        previewID=s.previewID
        previewOutline.geometry=nil
        preview.geometry=nil
        if let verts=data["verts"] as? Data,!verts.isEmpty,let normals=data["normals"] as? Data {
            let replacing=s.editing.flatMap{partNodes[$0]} != nil || s.draft?.previewsBody==true
            preview.geometry=surface(verts,normals,rgb("FFD138"))
            preview.geometry?.firstMaterial?.writesToDepthBuffer=replacing
            preview.geometry?.firstMaterial?.isDoubleSided = !replacing || (data["solids"] as? Int)==0
            preview.opacity=replacing ? 0.87:0.57
            if let generated=data["newFaces"] as? [Int],let ends=data["ends"] as? [Int],
               !generated.isEmpty,let base=preview.geometry{
                preview.geometry=highlightEdges(base,ends:ends,generated:Set(generated))
                preview.opacity=1
                if let lines=data["lines"] as? Data,!lines.isEmpty{
                    previewOutline.geometry=surface(lines,nil,rgb("354A5E"))
                    previewOutline.geometry?.firstMaterial?.writesToDepthBuffer=false
                }
            }
        } else if let lines=data["lines"] as? Data,!lines.isEmpty {
            // Curve-only features have no triangles. Draw the path even when an
            // existing sweep obscures its centerline.
            preview.geometry=surface(lines,nil,rgb("0059E0"))
            preview.geometry?.firstMaterial?.readsFromDepthBuffer=false
            preview.geometry?.firstMaterial?.writesToDepthBuffer=false
            preview.opacity=1
        }
        preview.renderingOrder=20
    }
    func update(_ s:Studio){
        if s.hasCommand || s.busy || s.welcomePage != nil || !s.panel.isEmpty {selector?.finish(nil)}
        guides.needsDisplay=true;studio=s;s.orbit=self;let isNew=stateID != s.viewID
        if currentStyle != s.sceneStyle{
            currentStyle=s.sceneStyle
            if currentStyle==1{scene?.background.contents=NSColor.white}
            else{
                let shades=currentStyle==0 ? ["F4F4F4","E5E5E5","D6D6D6"]:["FFFFFF","EFF5FB","BED1E4"]
                let bg=NSImage(size:NSSize(width:10,height:720))
                bg.lockFocus()
                NSGradient(colors:shades.map{rgb($0)})?.draw(in:NSRect(x:0,y:0,width:10,height:720),angle:90)
                bg.unlockFocus();scene?.background.contents=bg
            }
        }
        if isNew {
            hover=nil;hoverNode.geometry=nil;stateID=s.viewID;stage.childNodes.forEach{$0.removeFromParentNode()}
            renderMemo.removeAll();partNodes.removeAll();faceOffsets.removeAll();looks.removeAll()
            let displayed=s.sectionView ? s.sectionBodies:s.showing
            for p in displayed{
                let node=SCNNode();node.name=p.id
                let verts=p.surf["verts"] as! Data,n=p.surf["normals"] as! Data
                if !verts.isEmpty{node.geometry=surface(verts,n,rgb(p.color))}
                if let el=p.surf["lines"] as? Data,!el.isEmpty{
                    let line=SCNNode(geometry:surface(el,nil,rgb("263D4B")));line.name="edges";line.renderingOrder=7
                    line.geometry?.firstMaterial?.writesToDepthBuffer=false;line.castsShadow=false
                    if displayed.count<60 && el.count<2_000_000{
                        for _ in 0..<2{
                            let extra=SCNNode(geometry:line.geometry)
                            extra.renderingOrder=7;extra.castsShadow=false;line.addChildNode(extra)
                        }
                    }
                    node.addChildNode(line)
                }
                partNodes[p.id]=node;renderMemo[p.id]=p;stage.addChildNode(node)
            }
            updateGround();refreshEdges()
        }
        ground.isHidden=lift<0.06 || !s.shadows || s.wireframe || renderMemo.isEmpty
        if s.exploded>0 || s.ghost{ground.isHidden=true}
        let sheet=s.sketching ? s.draft.map(SketchPlane.init):nil
        let changed=activeSheet != sheet
        activeSheet=sheet
        if changed,let sheet {
            planeHover=nil;hover=nil;hoverNode.geometry=nil
            guides.rect=nil
            fitID=s.fitRequest
            enterSheet(sheet)
        }else if fitID != s.fitRequest || stateID==0 && isNew || lastExp==0 && s.exploded>0 || lastExp>0 && s.exploded==0 {
            fitID=s.fitRequest;orient(s.orientation)
        }else if changed {
            // Bring the depth arrow into view after drawing a profile head-on.
            orient(s.draft?.extruded==true ? 0:5)
        }
        let sketches=s.visibleSketches.filter{!s.sketching || $0.id != s.editing}
        let newKey="\(s.viewID)"+sketches.map(\.id).joined()+String(describing:s.selectedFeature)
        if wireKey != newKey{
            wireKey=newKey
            wires.childNodes.forEach{$0.removeFromParentNode()}
            for sketch in sketches{
                if let lines=sketch.surf["lines"] as? Data,!lines.isEmpty {
                    let node=SCNNode(geometry:surface(lines,nil,rgb(sketch.id==s.selectedFeature ? "0068FF":"344A84")))
                    node.name=sketch.id;wires.addChildNode(node)
                }
            }
        }
        if let f=s.draft,f.kind=="move",s.editing==nil,let piece=renderMemo[f.target] {
            if previewComponent != piece.id || isNew {
                previewComponent=piece.id
                if let v=piece.surf["verts"] as? Data,let n=piece.surf["normals"] as? Data {
                    previewOutline.geometry=nil
                    preview.geometry=surface(v,n,rgb("F5AC28"))
                    preview.geometry?.firstMaterial?.writesToDepthBuffer=false
                    preview.opacity=0.62;preview.renderingOrder=20
                }
            }
            preview.simdTransform=Self.moveTransform(piece,f.p)
        } else {
            if previewComponent != nil {
                preview.simdTransform=matrix_identity_float4x4;previewComponent=nil
                preview.geometry=nil;previewID = -1;moveStart=nil
            }
            showPreview(s)
        }
        // Editing an existing boss, sweep or loft can place the two tessellations
        // on exactly the same surface. Restore the committed node on cancel,
        // invalid input, and switching to a different feature.
        let replaces = preview.geometry != nil && previewComponent == nil ? s.editing : nil
        let draftFocus = s.draft?.previewsBody==true && preview.geometry != nil ? s.draft?.target : nil
        if replaces != replacedPreviewID || isNew {
            if let previous=replacedPreviewID { partNodes[previous]?.isHidden=false }
            replacedPreviewID=replaces.flatMap { partNodes[$0] == nil ? nil : $0 }
            if let id=replacedPreviewID { partNodes[id]?.isHidden=true }
        }
        if replacedPreviewID != nil { ground.isHidden=true }
        if let camera=cameraNode.camera {
            let occlusion:CGFloat = !s.ambientOcclusion || s.wireframe || s.ghost || s.sketching || replacedPreviewID != nil || draftFocus != nil ? 0:0.52
            if camera.screenSpaceAmbientOcclusionIntensity != occlusion {
                camera.screenSpaceAmbientOcclusionIntensity=occlusion
            }
            camera.screenSpaceAmbientOcclusionRadius=max(0.2,radius*0.065)
            camera.screenSpaceAmbientOcclusionBias=max(0.002,radius*0.003)
        }
        floorGrid.isHidden = !s.grid || s.sketching
        let key="\(s.sketching)\(s.draft?.id ?? "")\(s.wireframe)\(s.boxIDs)\(s.focus?.id ?? "")\(s.focus?.face ?? -1)\(s.second?.id ?? "")\(s.drawEdges)\(s.ghost)\(s.info["edge"] ?? "")"
        let painting = s.draft?.kind=="paint"
        if key + (draftFocus ?? "") != lastShow || isNew || s.exploded != lastExp || painting {
            lastShow=key + (draftFocus ?? "");lastExp=s.exploded
            arrow.geometry=nil;highlight.geometry=nil;marker.isHidden=true
            if let selected=s.focus,selected.vertex>0{
                marker.position=SCNVector3(selected.point);marker.isHidden=false
            }
            for (id,n) in partNodes{
                guard let p=renderMemo[id] else{continue}
                let on = !s.sketching && s.focus?.id==id && s.draft?.usesCutter != true && !painting,other=s.second?.id==id && !painting
                let lo=p.lo,hi=p.hi
                var off=zip(zip(lo,hi),focusPoint.array).map{($0.0+$0.1)*0.5-$1}
                if s.exploded != 0{
                    if off.reduce(0,{$0+abs($1)})<0.001{off[2]+=radius*0.35}
                    n.position=SCNVector3(off.map{$0*s.exploded*1.4})
                }else{n.position=SCNVector3()}
                n.opacity=id==draftFocus ? 0.08:(s.ghost && !on && !other ? 0.24:1)
                let finish=s.look(p)
                if looks[id] != finish{shade(id,n,p,finish)}
                let selected=(on && s.focus?.face == -1) || (!painting && s.boxIDs.contains(id))
                for m in n.geometry?.materials ?? []{
                    m.emission.contents=other ? rgb("A74B11"):selected ? rgb("09539D"):NSColor.black
                    m.colorBufferWriteMask=s.wireframe ? []:.all
                    m.writesToDepthBuffer = !s.wireframe && id != draftFocus
                }
                if on && s.focus?.edge==0 && s.focus?.vertex==0 && s.draft?.edgeTreatment != true {tintFace(s.focus,node:highlight,color:"348AFF")}
                if let e=n.childNodes.first {
                    e.isHidden = !s.wireframe && !s.drawEdges && n.geometry != nil
                    e.geometry?.firstMaterial?.diffuse.contents=rgb(on ? "005663":other ? "96450A":"0C0D10")
                    e.opacity = 1
                }
                if on,let data=s.info["edgeData"] as? Data,!data.isEmpty{
                    arrow.geometry=surface(data,nil,rgb("FF8122"));arrow.position=n.position
                    arrow.geometry?.firstMaterial?.readsFromDepthBuffer=false;arrow.renderingOrder=90
                }
            }
        }
        needsDisplay=true
    }
    func local(_ e:NSEvent)->NSPoint{convert(e.locationInWindow,from:nil)}
    func tintFace(_ pick:Pick?,node:SCNNode,color:String){
        node.geometry=nil
        guard let pick,let p=renderMemo[pick.id],let ends=p.surf["ends"] as? [Int],ends.indices.contains(pick.face),
              let vertices=p.surf["verts"] as? Data,let normals=p.surf["normals"] as? Data else{return}
        let start=pick.face==0 ? 0:ends[pick.face-1]*36
        let end=ends[pick.face]*36
        guard start<end,end<=vertices.count,end<=normals.count else{return}
        node.geometry=surface(vertices.subdata(in:start..<end),normals.subdata(in:start..<end),rgb(color))
        node.position=partNodes[pick.id]?.position ?? SCNVector3()
        node.renderingOrder=10;node.opacity=node===highlight ? 0.87:0.48
        node.geometry?.firstMaterial?.writesToDepthBuffer=false
        needsDisplay=true
    }
    override func mouseMoved(with e:NSEvent){
        guard studio?.busy==false else{return}
        let plane=planeAt(local(e))
        if plane != planeHover{planeHover=plane;guides.needsDisplay=true}
        let pick=plane==nil && studio?.sketching != true ? hit(local(e)):nil
        if pick?.id != hover?.id || pick?.face != hover?.face {
            hover=pick;tintFace(pick,node:hoverNode,color:"FF9B2D")
        }
    }
    override func mouseExited(with e:NSEvent){hover=nil;hoverNode.geometry=nil;planeHover=nil;guides.needsDisplay=true}
    override func mouseDown(with e:NSEvent){
        window?.makeFirstResponder(self);last=local(e);dragged=false;didPan=e.modifierFlags.contains(.option) || (studio?.choosingPlane==true && renderMemo.isEmpty && studio?.zoomBox != true)
        hover=nil;hoverNode.geometry=nil
        blendDrag=didPan ? nil:filletHandle(at:last)
        if blendDrag != nil{return}
        if !didPan,let op=studio?.draft,op.kind=="move",studio?.editing==nil {moveStart=op.p;return}
        if let h=depthHandle,hypot(last.x-h.tip.x,last.y-h.tip.y)<18 {depthDrag=h}
    }
    override func mouseUp(with e:NSEvent){
        if moveStart != nil {moveStart=nil;return}
        if blendDrag != nil{blendDrag=nil;return}
        if depthDrag != nil{depthDrag=nil;return}
        guard let s=studio else{return}
        let adding = !e.modifierFlags.intersection([.shift,.control]).isEmpty
        if dragged {
            if s.zoomBox{finishZoomBox();return}
            completeWindow(adding:adding);return
        }
        if let plane=planeAt(local(e)){s.choosePlane(plane);return}
        let tolerance=18*(cameraNode.camera?.orthographicScale ?? 1)/max(1,bounds.height)
        let p=s.filtered(hit(local(e)),tolerance:tolerance)
        s.select(p,pair:adding)
        if e.clickCount>=2,p != nil,!s.hasCommand{s.trigger("dim")}
    }
    func finishZoomBox(){
        defer{guides.rect=nil;guides.needsDisplay=true;studio?.zoomBox=false}
        guard let rect=guides.rect,rect.width>4,rect.height>4 else{return}
        let scale=1/projection.scale
        let q=cameraNode.convertVector(SCNVector3((rect.midX-bounds.midX)*scale,(rect.midY-bounds.midY)*scale,0),to:nil)
        focusPoint=SCNVector3(focusPoint.x+q.x,focusPoint.y+q.y,focusPoint.z+q.z)
        zoom(log(min(bounds.width/rect.width,bounds.height/rect.height)))
        locate()
        studio?.show("已放大选中区域")
    }
    func drag(_ e:NSEvent,pan:Bool){
        let pt=local(e),dx=Double(pt.x-last.x),dy=Double(pt.y-last.y)
        if !dragged && abs(dx)+abs(dy)<2{return}
        dragged=true;last=pt
        if pan{
            let scale=2*(cameraNode.camera?.orthographicScale ?? 1)/max(bounds.height,1)
            let q=cameraNode.convertVector(SCNVector3(-dx*scale,-dy*scale,0),to:nil)
            focusPoint=SCNVector3(focusPoint.x+q.x,focusPoint.y+q.y,focusPoint.z+q.z)
        }else{tumble(dx*0.01,dy*0.01)}
        locate()
    }
    override func mouseDragged(with e:NSEvent){
        if let initial=moveStart,let s=studio,s.draft?.kind=="move",!s.busy {
            let pt=local(e)
            let scale=2*(cameraNode.camera?.orthographicScale ?? 1)/max(bounds.height,1)
            let delta=cameraNode.convertVector(SCNVector3((pt.x-last.x)*scale,(pt.y-last.y)*scale,0),to:nil)
            var params=s.draft?.p ?? [:]
            for (key,d) in zip(["x","y","z"],delta.array) {
                params[key]=(((initial[key] ?? 0)+d)*100).rounded()/100
            }
            s.draft?.p=params
            return
        }
        if let blendDrag,let studio{blendDrag.move(studio,to:local(e));return}
        if let h=depthDrag{
            studio?.draft?.p["depth"]=h.depth(local(e));guides.needsDisplay=true;return
        }
        if didPan{drag(e,pan:false);return}
        let point=local(e)
        if hypot(point.x-last.x,point.y-last.y)>3{dragged=true}
        if dragged{beginWindow(point)}
    }
    override func rightMouseDown(with e:NSEvent){
        last=local(e);dragged=false;window?.makeFirstResponder(self)
    }
    override func rightMouseUp(with e:NSEvent){
        defer{guides.wheel=nil;guides.active=nil;guides.needsDisplay=true}
        guard let s=studio else{return}
        if dragged {
            if let i=guides.active{s.goView(guides.actions[i])}
            return
        }
        if e.modifierFlags.contains(.control){mouseUp(with:e);return}
        if let p=hit(last),!s.hasCommand,!s.boxIDs.contains(p.id){s.select(p)}
        s.popup("context")
    }
    override func rightMouseDragged(with e:NSEvent){
        let p=local(e),dx=p.x-last.x,dy=p.y-last.y
        let distance=hypot(dx,dy)
        if distance>6{dragged=true;guides.wheel=last}
        guides.active=distance<26 ? nil:(abs(dx)>abs(dy) ? (dx>0 ? 0:2):(dy>0 ? 1:3))
        guides.needsDisplay=true
    }
    override func otherMouseDown(with e:NSEvent){
        guard e.buttonNumber==2 else{return}
        last=local(e);dragged=false;hover=nil;hoverNode.geometry=nil;planeHover=nil
    }
    override func otherMouseUp(with e:NSEvent){if e.buttonNumber==2 && e.clickCount==2 && !dragged{orient(5)}}
    override func otherMouseDragged(with e:NSEvent){
        guard e.buttonNumber==2 else{return}
        if e.modifierFlags.contains(.shift){
            let p=local(e);zoom(Double(p.y-last.y)*0.012);last=p;dragged=true
        }else{drag(e,pan:e.modifierFlags.contains(.control))}
    }
    func nudge(_ code:UInt16,pan:Bool,quarter:Bool){
        let dx:Double=code==123 ? -1:code==124 ? 1:0,dy:Double=code==125 ? -1:code==126 ? 1:0
        if pan{
            let u=(cameraNode.camera?.orthographicScale ?? 1)*0.08
            let q=cameraNode.convertVector(SCNVector3(-dx*u,-dy*u,0),to:nil)
            focusPoint=SCNVector3(focusPoint.x+q.x,focusPoint.y+q.y,focusPoint.z+q.z)
        }else{
            let step=Double.pi/(quarter ? 2:12)
            tumble(dx*step,dy*step)
        }
        locate()
    }
    func zoom(_ amount:Double){
        if let c=cameraNode.camera{c.orthographicScale=min(radius*100,max(radius/500,c.orthographicScale*exp(-amount)))}
        refreshEdges();updateSheet()
        needsDisplay=true;guides.needsDisplay=true
    }
    override func layout(){
        super.layout()
        refreshEdges()
        updateSheet()
        guides.needsDisplay=true
    }
    override func scrollWheel(with e:NSEvent){anchoredZoom(e.scrollingDeltaY*(e.hasPreciseScrollingDeltas ? 0.011:0.08),local(e))}
    override func magnify(with e:NSEvent){anchoredZoom(e.magnification,local(e))}
}
struct Stage:NSViewRepresentable{
    @ObservedObject var studio:Studio
    func makeNSView(context:Context)->OrbitView{studio.cachedView ?? OrbitView(frame:CGRect(x:0,y:0,width:850,height:640))}
    func updateNSView(_ nsView:OrbitView,context:Context){nsView.update(studio)}
}
