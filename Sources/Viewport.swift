import SwiftUI
import SceneKit
import Cocoa

func surface(_ verts:Data,_ norm:Data?=nil,_ col:NSColor)->SCNGeometry {
    let count=verts.count/12
    func source(_ v:Data,_ type:SCNGeometrySource.Semantic)->SCNGeometrySource{
        SCNGeometrySource(data:v,semantic:type,vectorCount:count,usesFloatComponents:true,componentsPerVector:3,bytesPerComponent:4,dataOffset:0,dataStride:12)
    }
    var list=[source(verts,.vertex)]
    if let norm{list.append(source(norm,.normal))}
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
final class OrbitView:MouseViewport {
    let stage=SCNNode(),floorGrid=SCNNode(),sun=SCNNode()
    let ground=SCNNode(),keyLight=SCNNode(),marker=SCNNode()
    private var lastDisplay:DisplayOptions?
    private var strokes=[SCNNode]()
    private var facets=[SCNNode]()
    private var lineBytes=0
    private(set) var reducedEdges=false
    override func navigationChanged(){
        if navigating && motionTimer != nil{endMotion()}
        let quality=MouseOptions.detail
        let heavy=partNodes.count>=60 || lineBytes>2_000_000
        let reduce=navigating && (quality==2 || (quality==1 && heavy)) &&
            lastDisplay?.style == .shadedEdges && studio?.hasCommand==false && studio?.ghost==false
        guard reducedEdges != reduce else{return}
        reducedEdges=reduce
        cameraNode.camera?.categoryBitMask=reduce ? ~4:Int.max
        if !reduce{refreshEdges()}
    }
    weak var studio:Studio?
    var stateID = -1, fitID = -1
    var activeSheet:SketchPlane?
    var sketchPlaneUnit=86.0
    var beforeSketch:SketchViewpoint?
    var restoreAfterSketch=false
    var motionTimer:Timer?
    var motionTarget:SketchViewpoint?
    var inMotionFrame=false
    private var showingChoice=false
    var planeNodes=[ScenePlane]()
    var planeHover:ReferencePlane?{didSet{if oldValue != planeHover{syncPlanes()}}}
    private var extrusionID:String?
    var regionHover:Int?{didSet{if regionHover != oldValue{guides.needsDisplay=true}}}
    private var secondaryFaces=[SCNNode]()
    var componentDrag:ComponentMouseDrag?
    private var controlClick=false
    private var leftDown=false
    var lastShow="",lastExp = -1.0
    var partNodes=[String:SCNNode](),renderMemo=[String:Piece]()
    let arrow=SCNNode(),highlight=SCNNode(),hoverNode=SCNNode(),preview=SCNNode(),wires=SCNNode()
    var wireKey="",previewID = -1
    var depthDrag:DepthDrag?
    var blendDrag:FilletDrag?
    var radiusInput:RadiusInput?
    var calloutClick=false
    let previewOutline=SCNNode()
    var previewOffsets=[Int]()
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
    override init(frame:CGRect,options:[String:Any]?=nil){
        super.init(frame:frame,options:options)
        let s=SCNScene();scene=s
        s.lightingEnvironment.contents=StudioLighting.environment
        s.lightingEnvironment.intensity=1.12
        backgroundColor=rgb("E6EBF1");antialiasingMode = .multisampling4X
        autoenablesDefaultLighting=false;isPlaying=false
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
    private var pendingFit=false
    override func fitMouseView(){orient(5)}
    func orient(_ i:Int,fitStandard:Bool=true){
        pivot=nil
        if i==8,let n=studio?.planeNormal{
            let d=simd_dot(cameraAxes.columns.2,n)>0.999999 ? -n:n
            if let frame=activeSheet ?? studio?.selectedSketch.map(SketchPlane.init) {
                setAxes(normal:d,up:frame.v)
            }else{
                roll=0
                eye=hypot(d.x,d.y)<1e-8 ? 0:atan2(d.x,-d.y)
                lift=asin(min(1,max(-1,d.z)))
            }
        }else if i==9{
            // Use the part workspace's trimetric view on creation. An explicit
            // isometric shortcut still selects the canonical equal-angle axes.
            roll=0
            switch UserDefaults.standard.object(forKey:"AxisAxonometric") as? Int {
            case 0:eye=Double.pi/4;lift=asin(1/sqrt(3.0))
            case 1:eye=atan(0.5);lift=asin(1.0/3.0)
            default:eye=atan(0.525);lift=0.542
            }
        }else if i != 5{
            roll=0
            let views:[(Double,Double)]=[(Double.pi/4,asin(1/sqrt(3.0))),(0,Double.pi*0.5),(0,0),(Double.pi/2,0),(0,-Double.pi/2),(0,0),(Double.pi,0),(-Double.pi/2,0)]
            (eye,lift)=views[min(views.count-1,max(0,i))]
        }
        if !fitStandard && (0...7).contains(i) && i != 5 {locate();return}
        if let plane=activeSheet {
            if i==5 || i==8{fitSheet(plane,initial:i==8)}else{locate()}
            return
        }
        let pieces=Array(renderMemo.values)+(studio?.visibleSketches ?? [])
        var low=[Double](repeating:Double.infinity,count:3),high=low.map{-$0}
        for p in pieces{for i in 0...2{low[i]=min(low[i],p.lo[i]);high[i]=max(high[i],p.hi[i])}}
        if pieces.isEmpty{low=[-50,-40,0];high=[50,40,5]}
        focusPoint=SCNVector3(zip(low,high).map{($0+$1)*0.5})
        modelCenter=SIMD3(focusPoint.x,focusPoint.y,focusPoint.z)
        radius=max(1,sqrt(zip(low,high).map{($0-$1)*($0-$1)}.reduce(0,+))/2)
        var span=radius*1.04*max(1.0,Double(bounds.height/max(bounds.width,1)))*(1+(studio?.exploded ?? 0))
        pendingFit=false
        if (i==9 || i==5),!pieces.isEmpty,studio?.exploded==0{
            // SwiftUI can send the initial document before assigning the view
            // its final size. Defer only that first fit, never a user's zoom.
            pendingFit=bounds.width<300 || bounds.height<200
            let axes=cameraAxes
            let lengths=SIMD3(high[0]-low[0],high[1]-low[1],high[2]-low[2])
            let dx=simd_dot(simd_abs(axes.columns.0),lengths)
            let dy=simd_dot(simd_abs(axes.columns.1),lengths)
            let fraction=studio?.doc.marks?.isEmpty==false ? 0.77:0.865
            let ratio=pendingFit ? 0.62:bounds.height/bounds.width
            span=max(0.005,max(dx*ratio,dy)/(2*fraction))
        }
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
        for node in facets{node.position=shift}
        if !reducedEdges {
            for line in strokes where !line.isHidden{
                line.position=shift
                let wide=line.childNodes
                if wide.count==2{wide[0].position=side;wide[1].position=other}
            }
        }
        marker.scale=SCNVector3(scale*8,scale*8,scale*8)
    }
    func centerOrigin(){focusPoint=SCNVector3();locate()}
    override func cameraDidMove(){
        if !inMotionFrame && motionTimer != nil{endMotion()}
        updateSheet()
        syncPlanes()
        refreshEdges()
        if let studio{ground.isHidden=lift<0.06 || !studio.shadows || studio.sketching || !studio.displayOptions.style.shadedFaces || studio.exploded>0 || studio.ghost || renderMemo.isEmpty || replacedPreviewID != nil}
    }
    private func showPreview(_ s:Studio) {
        guard let data=s.previewMesh else {preview.geometry=nil;previewOutline.geometry=nil;previewID = -1;return}
        guard previewID != s.previewID else {return}
        previewID=s.previewID
        previewOffsets=[]
        previewOutline.geometry=nil
        preview.geometry=nil
        if let verts=data["verts"] as? Data,!verts.isEmpty,let normals=data["normals"] as? Data {
            let replacing=s.editing.flatMap{partNodes[$0]} != nil || s.draft?.previewsBody==true
            preview.geometry=surface(verts,normals,rgb("FFD138"))
            preview.geometry?.firstMaterial?.writesToDepthBuffer=replacing
            preview.geometry?.firstMaterial?.isDoubleSided = !replacing || (data["solids"] as? Int)==0
            preview.opacity=replacing ? 0.87:0.57
            if data["edgeSource"] as? Bool==true{
                preview.opacity=1
                preview.geometry?.firstMaterial?.diffuse.contents=rgb("A3BDCF")
                if let f=s.draft,f.kind=="shell",let base=preview.geometry,let ends=data["ends"] as? [Int]{
                    preview.geometry=coloredPickSource(base,ends:ends,roles:f.shellTints)
                }
                if let f=s.draft,f.faceBlend,let base=preview.geometry,let ends=data["ends"] as? [Int]{
                    let colors=Dictionary(uniqueKeysWithValues:f.blendSides.map{($0,f.blendIndex($0))})
                    preview.geometry=coloredPickSource(base,ends:ends,roles:colors)
                }
                if let lines=data["lines"] as? Data,!lines.isEmpty{
                    previewOutline.geometry=surface(lines,nil,rgb("24384C"))
                    previewOutline.geometry?.firstMaterial?.writesToDepthBuffer=false
                }
            }else if s.draft?.kind=="shell"{
                preview.opacity=0.78
                preview.geometry?.firstMaterial?.isDoubleSided=true
                if let lines=data["lines"] as? Data,!lines.isEmpty{
                    previewOutline.geometry=surface(lines,nil,rgb("6F5830"))
                    previewOutline.geometry?.firstMaterial?.writesToDepthBuffer=false
                }
            }else if let generated=data["newFaces"] as? [Int],let ends=data["ends"] as? [Int],
               !generated.isEmpty,let base=preview.geometry{
                preview.geometry=highlightEdges(base,ends:ends,generated:Set(generated))
                if s.edgePreviewMode==1,let part=preview.geometry?.firstMaterial{
                    part.transparency=0.15;part.writesToDepthBuffer=false
                }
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
        if let field=radiusInput, s.draft?.id != field.featureID || s.sourceEdgeMode || s.draft?.perEdgeRadii != true{
            field.finish(nil)
        }
        if s.hasCommand || s.busy || s.welcomePage != nil || !s.panel.isEmpty {selector?.finish(nil)}
        guides.needsDisplay=true;studio=s;s.orbit=self;let isNew=stateID != s.viewID
        let options=s.displayOptions,style=options.style
        let changedDisplay=lastDisplay != options
        if lastDisplay?.scene != options.scene{scene?.background.contents=options.background()}
        lastDisplay=options
        guides.showTriad=options.triad
        let samples=s.doc.documentProperties.sampleMode
        if antialiasingMode != samples{antialiasingMode=samples}
        if isNew {
            pivot=nil;hover=nil;hoverNode.geometry=nil;stateID=s.viewID;stage.childNodes.forEach{$0.removeFromParentNode()}
            strokes.removeAll();facets.removeAll();lineBytes=0
            renderMemo.removeAll();partNodes.removeAll();faceOffsets.removeAll();looks.removeAll()
            let displayed=s.sectionView ? s.sectionBodies:s.showing
            for p in displayed{
                let node=SCNNode();node.name=p.id
                let verts=p.surf["verts"] as! Data,n=p.surf["normals"] as! Data
                if !verts.isEmpty {
                    node.geometry=surface(verts,n,rgb(s.doc.shading(p.color)))
                    node.geometry?.materials=[ModelShading.material(s.doc.shading(p.color))]
                }
                if let el=p.surf["lines"] as? Data,!el.isEmpty{
                    let line=SCNNode(geometry:surface(el,nil,rgb("263D4B")));line.name="edges";line.renderingOrder=7
                    line.geometry?.firstMaterial?.writesToDepthBuffer=false;line.castsShadow=false
                    if displayed.count<60 && el.count<2_000_000{
                        for _ in 0..<2{
                            let extra=SCNNode(geometry:line.geometry)
                            extra.renderingOrder=7;extra.castsShadow=false;line.addChildNode(extra)
                        }
                    }
                    // Keep wire-only geometry visible at every detail level.
                    if node.geometry != nil{
                        line.categoryBitMask=4
                        for child in line.childNodes{child.categoryBitMask=4}
                    }
                    lineBytes+=el.count;strokes.append(line)
                    node.addChildNode(line)
                }
                partNodes[p.id]=node;renderMemo[p.id]=p;stage.addChildNode(node)
            }
            updateGround();refreshEdges()
        }
        ground.isHidden=lift<0.06 || !s.shadows || s.sketching || !style.shadedFaces || renderMemo.isEmpty
        if s.exploded>0 || s.ghost{ground.isHidden=true}
        let sheet=s.sketching ? s.draft.map(SketchPlane.init):nil
        let changed=activeSheet != sheet
        let newExtrusion = !s.sketching && s.draft?.extruded==true ? s.draft?.id:nil
        let enteringExtrusion=extrusionID != newExtrusion && newExtrusion != nil
        extrusionID=newExtrusion
        let enteringChoice=s.choosingPlane && !showingChoice
        showingChoice=s.choosingPlane
        if (enteringChoice || (sheet != nil && activeSheet==nil)) && beforeSketch==nil{beforeSketch=SketchViewpoint(self)}
        activeSheet=sheet
        if changed,let sheet {
            planeHover=nil;hover=nil;hoverNode.geometry=nil
            guides.rect=nil
            fitID=s.fitRequest
            sketchPlaneUnit=radius*(renderMemo.isEmpty ? 1:1.15)
            if UserDefaults.standard.object(forKey:"AxisAutoNormal") as? Bool == false{
                endMotion();updateSheet()
            }else{transition{enterSheet(sheet)}}
        }else if enteringChoice && renderMemo.isEmpty && s.outlines.isEmpty{
            fitID=s.fitRequest;transition{preparePlanes()}
        }else if restoreAfterSketch && !s.sketching{
            fitID=s.fitRequest
            if let saved=beforeSketch{transition{saved.restore(self)}}
            restoreAfterSketch=false;beforeSketch=nil
        }else if fitID != s.fitRequest || stateID==0 && isNew || lastExp==0 && s.exploded>0 || lastExp>0 && s.exploded==0 {
            fitID=s.fitRequest
            if s.animateViewRequest{transition{orient(s.orientation,fitStandard:MouseOptions.fitStandard)}}else{orient(s.orientation)}
        }else if enteringExtrusion,let op=s.draft {
            let headOn=abs(simd_dot(op.supportNormal,projection.normal))>0.99999
            let showDepth=changed || headOn
            // An edit can expose contours far outside the last solid (for
            // example, reopening an inner-only boss). Fit the full sketch.
            let safe=bounds.insetBy(dx:24,dy:48)
            let cropped=s.regions.contains{$0.path.contains{!safe.contains(projection.project($0))}}
            if showDepth || cropped{
                transition{
                    if showDepth{orient(0)}
                    fitSheet(SketchPlane(op),initial:false)
                }
            }
        }
        s.animateViewRequest=false
        if !s.sketching && !s.choosingPlane{beforeSketch=nil;restoreAfterSketch=false}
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
            let occlusion:CGFloat = !s.ambientOcclusion || !style.shadedFaces || s.ghost || s.sketching || replacedPreviewID != nil || draftFocus != nil ? 0:0.52
            if camera.screenSpaceAmbientOcclusionIntensity != occlusion {
                camera.screenSpaceAmbientOcclusionIntensity=occlusion
            }
            camera.screenSpaceAmbientOcclusionRadius=max(0.2,radius*0.065)
            camera.screenSpaceAmbientOcclusionBias=max(0.002,radius*0.003)
        }
        floorGrid.isHidden = !s.grid || s.sketching
        let key="\(s.doc.documentProperties.shading)\(s.meshLines)\(s.sketching)\(s.draft?.id ?? "")\(s.wireframe)\(s.boxIDs)\(s.focus?.id ?? "")\(s.focus?.face ?? -1)\(String(describing:s.second))\(s.morePicks)\(s.drawEdges)\(s.ghost)\(s.info["edge"] ?? "")"
        let painting = s.draft?.kind=="paint"
        if key + (draftFocus ?? "") != lastShow || changedDisplay || isNew || s.exploded != lastExp || painting {
            lastShow=key + (draftFocus ?? "");lastExp=s.exploded
            arrow.geometry=nil;highlight.geometry=nil;marker.isHidden=true
            secondaryFaces.forEach{$0.removeFromParentNode()};secondaryFaces=[]
            if !painting && !s.sketching && s.draft?.edgeTreatment != true{
                for hit in [s.second].compactMap({$0})+s.morePicks where hit.face>=0{
                    let node=SCNNode()
                    node.castsShadow=false
                    tintFace(hit,node:node,color:options.selectedColor)
                    node.opacity=0.87;secondaryFaces.append(node);stage.addChildNode(node)
                }
            }
            if let selected=s.focus,selected.vertex>0{
                marker.position=SCNVector3(selected.point);marker.isHidden=false
            }
            // During an edit, the previous extrusion is downstream of the
            // sketch. Never let it cover the moving profile or its dimensions.
            var downstream=Set<String>()
            if s.sketching,let source=s.editing {
                downstream.insert(source)
                for op in s.doc.activeFeatures where !op.skip && op.linkedIDs.contains(source) {
                    downstream.insert(op.id)
                }
            }
            for (id,n) in partNodes{
                guard let p=renderMemo[id] else{continue}
                n.isHidden=id==replacedPreviewID || downstream.contains(id)
                let on = !s.sketching && s.focus?.id==id && s.draft?.usesCutter != true && !painting,other=s.second?.id==id && s.second?.face == -1 && !painting
                let lo=p.lo,hi=p.hi
                var off=zip(zip(lo,hi),focusPoint.array).map{($0.0+$0.1)*0.5-$1}
                if s.exploded != 0{
                    if off.reduce(0,{$0+abs($1)})<0.001{off[2]+=radius*0.35}
                    n.position=SCNVector3(off.map{$0*s.exploded*1.4})
                }else{n.position=SCNVector3()}
                let edgePreview=id==draftFocus && s.draft?.edgeTreatment==true
                n.opacity=id==draftFocus ? (edgePreview ? 1:0.08):(s.ghost && !on && !other ? 0.24:1)
                let finish=s.look(p)
                if looks[id] != finish{shade(id,n,p,finish)}
                let selected=(on && s.focus?.face == -1) || (!painting && s.boxIDs.contains(id))
                for m in n.geometry?.materials ?? []{
                    m.emission.contents=other ? rgb("A74B11"):selected ? rgb("09539D"):NSColor.black
                    m.colorBufferWriteMask=(!style.shadedFaces || edgePreview) ? []:.all
                    m.writesToDepthBuffer = !s.wireframe && id != draftFocus
                }
                if on && s.focus?.edge==0 && s.focus?.vertex==0 && s.draft?.edgeTreatment != true {tintFace(s.focus,node:highlight,color:options.selectedColor)}
                showFacets(n,enabled:s.meshLines)
                if let e=n.childNode(withName:"edges",recursively:false) {
                    e.isHidden = edgePreview || (!style.edges && n.geometry != nil)
                    e.geometry?.firstMaterial?.diffuse.contents=rgb(on ? options.selectedColor:other ? "96450A":options.edgeColor)
                    // Draw a light, depth-independent line pass behind the visible edges.
                    // Face depth alone hides the rear edges in hidden-lines-removed mode.
                    let rear=n.childNode(withName:"hiddenEdges",recursively:false)
                    if style == .hiddenVisible && !edgePreview {
                        if rear==nil,let lines=e.geometry?.copy() as? SCNGeometry {
                            let m=SCNMaterial()
                            m.lightingModel = .constant;m.diffuse.contents=rgb("9DA6B0")
                            m.readsFromDepthBuffer=false;m.writesToDepthBuffer=false
                            lines.materials=[m]
                            let node=SCNNode(geometry:lines)
                            node.name="hiddenEdges";node.renderingOrder=5;node.castsShadow=false
                            n.addChildNode(node)
                        }
                    }else{rear?.removeFromParentNode()}
                    e.opacity = 1
                }
                if on,(s.focus?.edge ?? 0)>0 || s.draft?.edgeTreatment==true,let data=s.info["edgeData"] as? Data,!data.isEmpty{
                    arrow.geometry=surface(data,nil,rgb("FF8122"));arrow.position=n.position
                    arrow.geometry?.firstMaterial?.readsFromDepthBuffer=false;arrow.renderingOrder=90
                }
            }
            facets=s.meshLines ? partNodes.values.compactMap{$0.childNode(withName:"AxisCAD.Facets",recursively:false)}:[]
            refreshEdges()
        }
        if navigating{navigationChanged()}
        syncPlanes()
        needsDisplay=true
    }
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
        regionHover=regionAt(local(e))
        if regionHover != nil{hover=nil;hoverNode.geometry=nil;return}
        let plane=planeAt(local(e))
        if plane != planeHover{planeHover=plane;guides.needsDisplay=true}
        if studio?.sourceEdgeMode==true || studio?.displayOptions.highlight==false{hover=nil;hoverNode.geometry=nil;return}
        let pick=plane==nil && studio?.sketching != true ? hit(local(e)):nil
        if pick?.id != hover?.id || pick?.face != hover?.face {
            hover=pick;tintFace(pick,node:hoverNode,color:studio?.displayOptions.highlightColor ?? "FF9B2D")
        }
    }
    override func mouseExited(with e:NSEvent){regionHover=nil;hover=nil;hoverNode.geometry=nil;planeHover=nil;guides.needsDisplay=true}
    override func mouseDown(with e:NSEvent){
        guard studio?.busy==false else{return}
        window?.makeFirstResponder(self)
        last=local(e);dragged=false;leftDown=true;pivot=nil;clearHover()
        if studio?.zoomBox==true{return}
        calloutClick=editCallout(at:last)
        if calloutClick{return}
        blendDrag=filletHandle(at:last)
        if blendDrag != nil{return}
        if let op=studio?.draft,op.kind=="move",studio?.editing==nil {moveStart=op.p;return}
        if beginDepthDrag(last){return}
        componentDrag=component(at:last,rotate:false,flags:e.modifierFlags)
    }
    override func mouseUp(with e:NSEvent){
        guard leftDown else{return}
        leftDown=false
        if calloutClick{calloutClick=false;return}
        if endComponentDrag(local(e)){return}
        if moveStart != nil {moveStart=nil;return}
        if blendDrag != nil{blendDrag=nil;return}
        if depthDrag != nil{updateDepthDrag(local(e));finishDepthDrag(commit:true);return}
        guard let s=studio else{return}
        let adding = controlClick || !e.modifierFlags.intersection([.shift,.control,.command]).isEmpty
        if dragged {
            if s.zoomBox{finishZoomBox();return}
            completeWindow(adding:adding);return
        }
        if selectTriad(local(e),flags:e.modifierFlags){return}
        if let i=regionAt(local(e)){s.pickRegion(i,adding:adding);return}
        if let plane=planeAt(local(e)){s.choosePlane(plane);return}
        let tolerance=9/projection.scale
        let p=s.filtered(hit(local(e)),tolerance:tolerance)
        s.selectPointer(p,adding:adding)
        if e.clickCount>=2,p != nil,!s.hasCommand{s.trigger("dim")}
    }
    func finishZoomBox(){
        defer{guides.rect=nil;guides.needsDisplay=true;studio?.zoomBox=false}
        guard let rect=guides.rect,rect.width>4,rect.height>4 else{return}
        let scale=1/projection.scale
        let q=cameraNode.convertVector(SCNVector3((rect.midX-bounds.midX)*scale,(rect.midY-bounds.midY)*scale,0),to:nil)
        focusPoint=SCNVector3(focusPoint.x+q.x,focusPoint.y+q.y,focusPoint.z+q.z)
        zoom(log(min(bounds.width/rect.width,bounds.height/rect.height)))
        studio?.show("已放大选中区域")
    }
    override func mouseDragged(with e:NSEvent){
        guard leftDown,!dragComponent(to:local(e)) else{return}
        if calloutClick{return}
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
        if depthDrag != nil{updateDepthDrag(local(e));return}
        let point=local(e)
        if hypot(point.x-last.x,point.y-last.y)>3{dragged=true}
        if dragged{beginWindow(point)}
    }
    override func rightMouseDown(with e:NSEvent){
        controlClick=e.modifierFlags.contains(.control) && e.buttonNumber==0 && !sketchGestures
        if controlClick{mouseDown(with:e);return}
        componentDrag=component(at:local(e),rotate:true,flags:e.modifierFlags)
        if componentDrag != nil{
            window?.makeFirstResponder(self);clearHover();dragged=false;return
        }
        super.rightMouseDown(with:e)
    }
    override func rightMouseDragged(with e:NSEvent){
        if controlClick{mouseDragged(with:e);return}
        if !dragComponent(to:local(e)){super.rightMouseDragged(with:e)}
    }
    override func rightMouseUp(with e:NSEvent){
        if controlClick{mouseUp(with:e);controlClick=false;return}
        if componentDrag != nil{
            if !endComponentDrag(local(e)){contextClick(e)}
        }else{super.rightMouseUp(with:e)}
    }
    override func cancelMouse()->Bool{
        let active=componentDrag != nil || leftDown
        componentDrag?.finish(self,commit:false);componentDrag=nil;leftDown=false
        moveStart=nil;blendDrag=nil;finishDepthDrag(commit:false)
        return super.cancelMouse() || active
    }
    override var sketchGestures:Bool{studio?.sketching==true}
    override func clearHover(){
        hover=nil;hoverNode.geometry=nil;planeHover=nil;guides.needsDisplay=true
    }
    override func surfacePivot(at point:CGPoint)->OrbitPivot?{
        guard let pick=hit(point),let node=partNodes[pick.id] else{return nil}
        let p=node.convertPosition(SCNVector3(pick.point),to:nil)
        return OrbitPivot(point:SIMD3(p.x,p.y,p.z))
    }
    override func entityPivot(at point:CGPoint)->OrbitPivot?{
        guard let s=studio,!s.busy,let pick=hit(point) else{return nil}
        let node=partNodes[pick.id]
        func world(_ point:[Double])->SIMD3<Double>{
            let p=node?.convertPosition(SCNVector3(point),to:nil) ?? SCNVector3(point)
            return SIMD3(p.x,p.y,p.z)
        }
        let tolerance=7/projection.scale
        for vertex in [true,false] {
            let result=s.kernel.request(["action":"nearest","id":pick.id,"face":pick.face,"point":pick.point,"vertex":vertex])
            guard let d=result["distance"] as? Double,d<tolerance,let q=result["point"] as? [Double] else{continue}
            var anchor=OrbitPivot(point:world(q))
            if !vertex,let data=s.kernel.request(["action":"info","id":pick.id,"face":pick.face,"point":q])["edgeData"] as? Data,data.count==24{
                let direction=data.withUnsafeBytes{buf -> SIMD3<Double> in
                    let a=buf.loadUnaligned(as:SIMD3Packed.self)
                    let b=buf.loadUnaligned(fromByteOffset:12,as:SIMD3Packed.self)
                    return SIMD3(Double(b.x-a.x),Double(b.y-a.y),Double(b.z-a.z))
                }
                if simd_length(direction)>1e-9{anchor.axis=simd_normalize(direction)}
            }
            return anchor
        }
        return OrbitPivot(point:world(pick.point))
    }
    override func invokeGesture(_ direction:Int){
        guard let s=studio,!s.busy else{return}
        if s.sketching{s.sketchGesture(guides.sketchActions[direction])}
        else{s.goView(guides.actions[direction])}
    }
    override func contextClick(_ e:NSEvent){
        guard let s=studio,!s.busy else{return}
        if s.sketching{s.sketchContextMenu().popUp(positioning:nil,at:local(e),in:self);return}
        if !s.hasCommand,let plane=planeAt(local(e)){
            s.planeMenu(plane).popUp(positioning:nil,at:local(e),in:self);return
        }
        if !s.hasCommand{
            let p=s.filtered(hit(local(e)),tolerance:9/projection.scale)
            if let p {
                if !s.selectedBodies.contains(p.id) || (s.second==nil && s.boxIDs.isEmpty){s.select(p)}
            }else{s.clearSelection()}
        }
        s.popup("context")
    }
    override func layout(){
        super.layout()
        if pendingFit && bounds.width>=300 && bounds.height>=200 && activeSheet==nil{
            pendingFit=false
            orient(5)
        }
        refreshEdges()
        updateSheet()
        syncPlanes()
        guides.needsDisplay=true
    }
}
struct Stage:NSViewRepresentable{
    @ObservedObject var studio:Studio
    func makeNSView(context:Context)->OrbitView{studio.cachedView ?? OrbitView(frame:CGRect(x:0,y:0,width:850,height:640))}
    func updateNSView(_ nsView:OrbitView,context:Context){nsView.update(studio)}
}
