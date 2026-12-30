import AppKit
import SceneKit
import simd

// A datum is scene geometry. The outline must go through exactly the same
// camera and render pass as a coplanar face, even if AppKit skips a redraw.
final class ScenePlane {
    let frame=SCNNode()
    let title=SCNNode(geometry:SCNPlane(width:1,height:1))
    private let fill=SCNNode(geometry:SCNPlane(width:1.6,height:1))
    private let axes=SCNNode()
    private var text=""
    private var color=""
    private var pose:simd_float4x4?

    init(in view:OrbitView) {
        var outline=[Float](),cross=[Float]()
        for sign:Float in [-1,1] {
            let x=sign*0.8,y=sign*0.5
            outline += [-0.8,y,0, 0.8,y,0, x,-0.5,0, x,0.5,0]
        }
        // Short segments stay registered to the datum when zooming.
        for i in -20..<20 {
            let u=Float(i)/40,v=u+0.014
            cross += [1.6*u,0,0, 1.6*v,0,0, 0,u,0, 0,v,0]
        }
        frame.geometry=surface(outline.withUnsafeBytes{Data($0)},nil,.white)
        axes.geometry=surface(cross.withUnsafeBytes{Data($0)},nil,rgb("737373"))
        fill.opacity=0.045
        for (index,node) in [fill,frame,axes,title].enumerated(){
            let m=node.geometry?.firstMaterial ?? SCNMaterial()
            m.lightingModel = .constant
            m.isDoubleSided=true
            m.readsFromDepthBuffer=false
            m.writesToDepthBuffer=false
            node.geometry?.firstMaterial=m
            node.castsShadow=false
            node.renderingOrder=100+index
            node.categoryBitMask=2
        }
        frame.addChildNode(fill)
        frame.addChildNode(axes)
        view.scene?.rootNode.addChildNode(frame)
        view.cameraNode.addChildNode(title)
    }

    func remove(){
        frame.removeFromParentNode()
        title.removeFromParentNode()
    }

    func show(_ p:ProjectedPlane,in view:OrbitView,active:Bool,editing:Bool,scale:Double) {
        let plane=p.sheet
        let matrix=simd_float4x4(columns:(
            SIMD4(SIMD3<Float>(plane.u*p.unit),0),SIMD4(SIMD3<Float>(plane.v*p.unit),0),
            SIMD4(SIMD3<Float>(plane.normal),0),SIMD4(SIMD3<Float>(plane.origin),1)))
        if pose != matrix {
            pose=matrix
            frame.simdTransform=matrix
        }
        let name=p.name ?? p.id.title
        let ink=active ? "F09313":editing ? "466DAD":"546EBA"
        if name != text || ink != color {
            text=name;color=ink
            frame.geometry?.firstMaterial?.diffuse.contents=rgb(ink)
            fill.geometry?.firstMaterial?.diffuse.contents=rgb(ink)
            title.geometry?.firstMaterial?.diffuse.contents=Self.label(name,rgb(ink))
        }
        if fill.isHidden == editing{fill.isHidden = !editing}
        if axes.isHidden == (active && !editing){axes.isHidden = !active || editing}

        // The camera-local quad uses the very same affine basis as titleArea
        // for picking. Only its transform changes, never its texture or mesh.
        let x=p.baseline,y=p.vertical
        let cx=p.anchor.x+(x.x+y.x)*0.5-view.bounds.midX
        let cy=p.anchor.y+(x.y+y.y)*0.5-view.bounds.midY
        func vector(_ a:Double,_ b:Double)->SIMD4<Float>{SIMD4(Float(a/scale),Float(b/scale),0,0)}
        title.simdTransform=simd_float4x4(columns:(
            vector(x.x,x.y),vector(y.x,y.y),[0,0,1,0],
            [Float(cx/scale),Float(cy/scale),Float(-view.radius*3),1]))
    }

    private static func label(_ name:String,_ ink:NSColor)->NSImage {
        let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:38,weight:.medium),.foregroundColor:ink]
        let string=name as NSString
        let size=string.size(withAttributes:attrs)
        let image=NSImage(size:NSSize(width:ceil(size.width),height:ceil(size.height)))
        image.lockFocus()
        string.draw(at:.zero,withAttributes:attrs)
        image.unlockFocus()
        return image
    }
}

extension OrbitView {
    func syncPlanes(){
        guard let studio else{return}
        sketchOrigin.update(in:self,plane:studio.sketching ? activeSheet:nil)
        let planes=referencePlanes
        while planeNodes.count>planes.count {planeNodes.removeLast().remove()}
        guard !planes.isEmpty else{return}
        let active=planeHover ?? (studio.sketching ? nil:studio.selectedPlane)
        let scale=projection.scale
        for (index,p) in planes.enumerated() {
            if index==planeNodes.count{planeNodes.append(ScenePlane(in:self))}
            let editing=studio.sketching && (p.name != nil || p.id==studio.sketchDatum)
            planeNodes[index].show(p,in:self,active:p.name==nil && active==p.id,editing:editing,scale:scale)
        }
    }
}

/// Draw both local axes in the same camera pass as the datum. The size is in
/// view points, independent of world units and of the plane's visibility.
final class SketchOriginNode{
    let node=SCNNode()
    init(){
        var vertices=[Float]()
        func triangle(_ a:UV,_ b:UV,_ c:UV){
            for v in [a,b,c]{vertices += [Float(v.x),Float(v.y),0]}
        }
        for axis in [UV(1,0),UV(0,1)]{
            let side=axis.turn*0.62,head=axis*14
            triangle(-side,head-side,head+side)
            triangle(-side,head+side,side)
            triangle(head-axis.turn*2.4,axis*19,head+axis.turn*2.4)
        }
        for i in 0..<16{
            func edge(_ k:Int)->UV{let a=Double(k)*Double.pi/8;return UV(cos(a),sin(a))*1.8}
            triangle(.zero,edge(i),edge(i+1))
        }
        let positions=vertices.withUnsafeBytes{Data($0)}
        let normals=Array(repeating:[Float(0),0,1],count:vertices.count/3).flatMap{$0}
        node.geometry=surface(positions,normals.withUnsafeBytes{Data($0)},rgb("C72828"))
        node.geometry?.firstMaterial?.lightingModel = .constant
        node.geometry?.firstMaterial?.readsFromDepthBuffer=false
        node.geometry?.firstMaterial?.writesToDepthBuffer=false
        node.castsShadow=false;node.renderingOrder=106;node.categoryBitMask=2
    }
    func update(in view:OrbitView,plane:SketchPlane?){
        guard let plane else{node.removeFromParentNode();return}
        let scale=max(1e-8,view.projection.scale)
        node.simdTransform=simd_float4x4(columns:(
            SIMD4(SIMD3<Float>(plane.u/scale),0),SIMD4(SIMD3<Float>(plane.v/scale),0),
            SIMD4(SIMD3<Float>(plane.normal),0),SIMD4(SIMD3<Float>(plane.origin),1)))
        if node.parent==nil{view.scene?.rootNode.addChildNode(node)}
    }
}
