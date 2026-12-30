import SceneKit
import AppKit

// Preview only the dragged instance. One completed drag produces one undo
// step. Never turn a display-only native mesh into an editable component.
struct ComponentMouseDrag {
    let piece:Piece
    let start:CGPoint
    let rotation:Bool
    let copy:Bool
    let original:simd_float4x4
    var parameters:Params=[:]
    var ghost:SCNNode?

    mutating func update(_ view:OrbitView,_ p:CGPoint){
        guard let node=view.partNodes[piece.id],let s=view.studio else{return}
        let dx=p.x-start.x,dy=p.y-start.y
        if !copy && s.isFixed(piece.id){s.show("该零部件已固定。");return}
        if !copy && s.doc.activeFeatures.contains(where:{$0.kind=="mate" && !$0.skip && ($0.target==piece.id || $0.other==piece.id)}){
            s.show("该零部件受配合约束，请编辑配合调整位置。");return
        }
        if rotation{
            let axis=view.cameraAxes*SIMD3(-dy,dx,0)
            let distance=simd_length(axis)
            if distance<1e-6{parameters=[:];node.simdTransform=original;return}
            let matrix=simd_double3x3(simd_quatd(angle:distance*MouseOptions.speed,axis:axis/distance))
            // The kernel composes Z * Y * X about the current body center.
            let a=matrix.columns.0,b=matrix.columns.1,c=matrix.columns.2
            let y=atan2(-a.z,hypot(a.x,a.y))
            let singular=hypot(a.x,a.y)<1e-9
            let x=singular ? 0:atan2(b.z,c.z)
            let z=singular ? atan2(-b.x,b.y):atan2(a.y,a.x)
            parameters=["rx":x*180 / .pi,"ry":y*180 / .pi,"rz":z*180 / .pi]
        }else{
            let offset=view.cameraAxes*SIMD3(dx,dy,0)/view.projection.scale
            parameters=["x":offset.x,"y":offset.y,"z":offset.z]
        }
        if copy && ghost==nil{
            let duplicate=node.clone()
            duplicate.opacity=0.75;view.stage.addChildNode(duplicate);ghost=duplicate
        }
        (ghost ?? node).simdTransform=OrbitView.moveTransform(piece,parameters)*original
        view.needsDisplay=true
    }
    func finish(_ view:OrbitView,commit:Bool){
        ghost?.removeFromParentNode()
        view.partNodes[piece.id]?.simdTransform=original
        view.needsDisplay=true
        guard commit,let s=view.studio,!s.busy,!s.hasCommand,parameters.values.contains(where:{abs($0)>0.000001}) else{return}
        var op=Feature("move",s.nextName(copy ? "复制零部件":rotation ? "旋转零部件":"移动零部件"),parameters,piece.id)
        op.color=piece.color
        if copy{op.p["copy"]=1;op.sourcePose=s.placements[piece.id]}
        var next=s.doc
        next.insertFeature(op)
        let id=copy ? op.id:piece.id
        s.rebuild(next){s.select(Pick(id:id))}
    }
}

extension OrbitView {
    func component(at point:CGPoint,rotate:Bool,flags:NSEvent.ModifierFlags)->ComponentMouseDrag?{
        guard let s=studio,s.doc.assembly==true,!s.busy,!s.hasCommand,!s.sectionView,s.exploded==0,
              !s.zoomBox,!s.pickingPair,!s.pickingMate,s.selectionFilter == .none,MouseOptions.dragComponents,
              !flags.contains(.option),let hit=hit(point),let piece=renderMemo[hit.id],let node=partNodes[hit.id] else{return nil}
        return ComponentMouseDrag(piece:piece,start:point,rotation:rotate,copy:!rotate && flags.cadModifier,original:node.simdTransform)
    }
    func dragComponent(to point:CGPoint)->Bool{
        guard let start=componentDrag?.start else{return false}
        if dragged || hypot(point.x-start.x,point.y-start.y)>3{
            dragged=true
            componentDrag?.update(self,point)
        }
        return true
    }
    func endComponentDrag(_ point:CGPoint)->Bool{
        guard componentDrag != nil else{return false}
        if dragged{componentDrag?.update(self,point)}
        componentDrag?.finish(self,commit:dragged);componentDrag=nil
        return dragged
    }
}
