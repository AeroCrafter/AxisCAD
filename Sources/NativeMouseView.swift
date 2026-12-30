import AppKit
import SceneKit
import simd

// Use the file's camera, lights and instance transforms. Only the view state
// changes here. Several instances can share exactly the same SCNGeometry.
final class NativeMouseView:MouseViewport {
    weak var model:NativeDocument?
    private var indices=[ObjectIdentifier:Int]()
    private var painted=[Int:(original:SCNGeometry,highlight:SCNGeometry,selected:Bool)]()
    private var hover:Int?
    private var pickedNormal:SIMD3<Double>?
    private var tracking:NSTrackingArea?
    var mark:SIMD3<Double>? {didSet{guides.needsDisplay=true}}
    private var pressed=false
    private var controlClick=false
    private weak var display:SWDisplay?

    private var options=DisplayOptions()
    func applyDisplay(_ value:DisplayOptions) {
        guard let display else{return}
        restoreAppearance()
        options=value;hover=nil
        scene?.background.contents=value.background()
        guides.showTriad=value.triad;guides.needsDisplay=true
        let camera=cameraNode.camera
        camera?.screenSpaceAmbientOcclusionIntensity=value.occlusion && value.style.shadedFaces ? 0.52:0
        camera?.screenSpaceAmbientOcclusionRadius=max(0.2,radius*0.065)
        camera?.screenSpaceAmbientOcclusionBias=max(0.002,radius*0.003)
        // A saved preview can consist of triangles only. Never hide a mesh
        // without boundary data or replace the source's colors and textures.
        var used=Set<ObjectIdentifier>()
        func update(_ geometry:SCNGeometry) {
            guard used.insert(ObjectIdentifier(geometry)).inserted,
                  geometry.elements.contains(where:{$0.primitiveType == .line}) else{return}
            for (element,m) in zip(geometry.elements,geometry.materials) {
                if element.primitiveType == .line {
                    m.diffuse.contents=rgb(value.edgeColor)
                    m.colorBufferWriteMask=value.style.edges ? .all:[]
                    m.readsFromDepthBuffer=value.style != .wire && value.style != .hiddenVisible
                }else{
                    m.colorBufferWriteMask=value.style.shadedFaces ? .all:[]
                    m.writesToDepthBuffer=value.style != .wire && m.transparency==1
                }
            }
        }
        for node in display.nodes {if let g=node.geometry{update(g)}}
        for (_,pair) in display.variants {update(pair.0);update(pair.1)}
        repaint()
    }
    func attach(_ document:NativeDocument,_ display:SWDisplay){
        model=document;self.display=display;document.mouseView=self
        scene=display.scene;cameraNode=display.camera;pointOfView=cameraNode
        cameraNode.camera?.projectionDirection = .vertical
        backgroundColor=rgb("E8EBEF");antialiasingMode = .multisampling4X
        for (i,node) in display.nodes.enumerated(){indices[ObjectIdentifier(node)]=i}
        adoptCamera()
        applyDisplay(document.owner?.displayOptions ?? .load())
    }
    func adoptCamera(){
        guard let display else{return}
        _=cancelMouse()
        let n=cameraNode.convertVector(SCNVector3(0,0,1),to:nil)
        let u=cameraNode.convertVector(SCNVector3(0,1,0),to:nil)
        setAxes(normal:SIMD3(n.x,n.y,n.z),up:SIMD3(u.x,u.y,u.z))
        focusPoint=display.center
        modelCenter=projection.focus
        radius=max(0.01,(cameraNode.camera?.orthographicScale ?? 1)*1.4)
        cameraNode.camera?.zFar=radius*1000
        cameraNode.camera?.zNear=radius*0.0001
        hover=nil;pickedNormal=nil;repaint()
        locate()
    }
    private func corners(_ node:SCNNode)->[SIMD3<Double>]{
        let (a,b)=node.boundingBox
        return (0..<8).map{ i in
            let p=node.convertPosition(SCNVector3(i&1==0 ? a.x:b.x,i&2==0 ? a.y:b.y,i&4==0 ? a.z:b.z),to:nil)
            return SIMD3(p.x,p.y,p.z)
        }
    }
    override func fitMouseView(){
        guard let display else{return}
        let axes=cameraAxes
        var low=SIMD3<Double>(repeating:.infinity),high = -low
        for node in display.nodes where !node.isHidden {
            for point in corners(node) {
                let p=axes.transpose*point
                low=simd_min(low,p);high=simd_max(high,p)
            }
        }
        guard low.x.isFinite else{return}
        pivot=nil
        let center=axes*((low+high)*0.5)
        modelCenter=center;focusPoint=SCNVector3(center.x,center.y,center.z)
        let extent=(high-low)*0.5
        radius=max(0.01,simd_length(extent))
        cameraNode.camera?.orthographicScale=1.08*max(0.001,extent.y,extent.x*bounds.height/max(1,bounds.width))
        locate()
    }
    func standardView(_ id:Int){
        if id==8{alignNormal(pickedNormal);return}
        let views:[Int:(SIMD3<Double>,SIMD3<Double>)]=[
            2:([0,0,1],[0,1,0]),6:([0,0,-1],[0,1,0]),3:([1,0,0],[0,1,0]),
            7:([-1,0,0],[0,1,0]),1:([0,1,0],[0,0,-1]),4:([0,-1,0],[0,0,1]),
            0:(simd_normalize(SIMD3(1,1,1)),[0,1,0])]
        if let (n,u)=views[id]{setAxes(normal:n,up:u)}
        if MouseOptions.fitStandard || id==5 {fitMouseView()}else{pivot=nil;locate()}
    }
    override func invokeGesture(_ direction:Int){standardView(guides.actions[direction])}
    private func hit(_ point:CGPoint)->SCNHitTestResult?{
        hitTest(point,options:[.backFaceCulling:false,.ignoreHiddenNodes:true,.searchMode:SCNHitTestSearchMode.closest.rawValue]).first
    }
    private func index(at point:CGPoint)->Int?{hit(point).flatMap{indices[ObjectIdentifier($0.node)]}}
    override func entityPivot(at point:CGPoint)->OrbitPivot?{
        guard let p=hit(point)?.worldCoordinates else{return nil}
        return OrbitPivot(point:SIMD3(p.x,p.y,p.z))
    }

    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let tracking{removeTrackingArea(tracking)}
        let next=NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.inVisibleRect,.mouseMoved,.mouseEnteredAndExited],owner:self,userInfo:nil)
        addTrackingArea(next);tracking=next
    }
    override func mouseMoved(with e:NSEvent){
        guard options.highlight else{return}
        let next=index(at:local(e))
        if hover != next{hover=next;repaint()}
    }
    override func clearHover(){
        if hover != nil{hover=nil;repaint()}
    }
    override func mouseExited(with e:NSEvent){clearHover()}
    func restoreAppearance(){
        guard let display else{return}
        for (i,pair) in painted where display.nodes[i].geometry === pair.highlight {
            display.nodes[i].geometry=pair.original
        }
        painted.removeAll()
    }
    private func repaint(){
        guard let display,let model else{return}
        var all=model.mouseSelection
        if let hover{all.insert(hover)}
        // Moving across a selected assembly should update only the two
        // hovered instances, not rebuild every selected material.
        for (i,pair) in painted {
            let node=display.nodes[i]
            if all.contains(i) && pair.selected==model.mouseSelection.contains(i) && !node.isHidden && node.geometry === pair.highlight{
                all.remove(i);continue
            }
            if node.geometry === pair.highlight{node.geometry=pair.original}
            painted[i]=nil
        }
        for i in all where display.nodes.indices.contains(i) && !display.nodes[i].isHidden {
            let node=display.nodes[i]
            guard let original=node.geometry,let copy=original.copy() as? SCNGeometry else{continue}
            let selected=model.mouseSelection.contains(i)
            let ink=rgb(selected ? options.selectedColor:options.highlightColor)
            let elements=original.elements
            let hasEdges=elements.contains{$0.primitiveType == .line}
            copy.materials=original.materials.enumerated().map{ index,material in
                let line=elements.indices.contains(index) && elements[index].primitiveType == .line
                // Saved assemblies select instances, not OCCT faces. Preserve
                // the source mesh, transparency and any shared appearances.
                if !selected && hasEdges && !line{return material}
                let m=material.copy() as! SCNMaterial
                if line{m.colorBufferWriteMask = .all}
                else{m.lightingModel = .lambert}
                m.emission.contents=NSColor.black
                m.diffuse.contents=ink;m.diffuse.intensity=1
                return m
            }
            painted[i]=(original,copy,selected);node.geometry=copy
        }
        needsDisplay=true
    }
    func select(_ ids:Set<Int>){
        if ids.isEmpty{mark=nil}
        pickedNormal=nil;model?.mouseSelection=ids;repaint()
    }
    override func cancelMouse()->Bool{
        let active=pressed
        pressed=false
        return super.cancelMouse() || active
    }
    override func mouseDown(with e:NSEvent){
        guard model?.busy==false else{return}
        window?.makeFirstResponder(self)
        clearHover();pivot=nil;pressed=true;dragged=false;last=local(e)
    }
    override func mouseDragged(with e:NSEvent){
        guard pressed else{return}
        let p=local(e)
        if dragged || hypot(p.x-last.x,p.y-last.y)>3{dragged=true;beginWindow(p)}
    }
    override func mouseUp(with e:NSEvent){
        guard pressed,let model,let display else{return}
        defer{pressed=false;clearWindow()}
        if !dragged && selectTriad(local(e),flags:e.modifierFlags){return}
        var normal:SIMD3<Double>?
        var ids=Set<Int>()
        if dragged,let rect=guides.rect{
            let view=projection
            for (i,node) in display.nodes.enumerated() where !node.isHidden{
                let pts=corners(node).map(view.project)
                let extent=pts.reduce(CGRect.null){$0.union(CGRect(origin:$1,size:.zero))}
                if rect.contains(extent) || (guides.crossing && rect.intersects(extent)){ids.insert(i)}
            }
        }else if let h=hit(local(e)),let i=indices[ObjectIdentifier(h.node)]{
            guard pickPoint(h) else{return}
            ids.insert(i)
            let n=h.worldNormal;normal=SIMD3(n.x,n.y,n.z)
        }
        if e.modifierFlags.cadModifier || controlClick{ids.formSymmetricDifference(model.mouseSelection)}
        else if e.modifierFlags.contains(.shift){ids.formUnion(model.mouseSelection)}
        select(ids)
        if ids.count==1{
            pickedNormal=normal
            if !dragged && e.clickCount==2,let i=ids.first {
                if model.kind == .assembly{model.inspectTree(i)}else{model.editPickedDimension()}
            }
        }
    }
    override func rightMouseDown(with e:NSEvent){
        controlClick=e.modifierFlags.contains(.control) && e.buttonNumber==0
        if controlClick{mouseDown(with:e)}else{super.rightMouseDown(with:e)}
    }
    override func rightMouseDragged(with e:NSEvent){
        if controlClick{mouseDragged(with:e)}else{super.rightMouseDragged(with:e)}
    }
    override func rightMouseUp(with e:NSEvent){
        if controlClick{mouseUp(with:e);controlClick=false}else{super.rightMouseUp(with:e)}
    }
    override func contextClick(_ event:NSEvent){
        guard let model,let display,!model.busy else{return}
        let p=local(event),menu=NSMenu()
        if let index=index(at:p){
            if !model.mouseSelection.contains(index){select([index])}
            if model.treeInputs.isEmpty{
                menu.add("编辑特征"){model.editPickedDimension()}
                menu.add("编辑草图"){model.editPickedDimension(sketchOnly:true)}
                menu.add("隔离 · "+display.file.items[index].title){model.isolated=index}
            }
            if model.kind == .assembly,let file=display.file.items[index].part {
                menu.add("打开零件与特征"){model.owner?.book?.open([URL(fileURLWithPath:file)])}
            }
        }
        if model.isolated != nil && model.treeInputs.isEmpty{menu.add("退出隔离"){model.isolated=nil;model.treeInstance=nil}}
        menu.add("整屏显示全图    F"){[weak self] in self?.fitMouseView()}
        menu.add("等轴测    ⌘7"){[weak self] in self?.standardView(0)}
        menu.popUp(positioning:nil,at:p,in:self)
    }
}
