import AppKit
import SceneKit

// A pick can carry a supporting face as well as a vertex or edge. Only a
// real face pick changes the fill. Keep all of this out of the document.
struct BodySelection {
    var whole=false
    var faces=Set<Int>()
    var edges=Set<Int>()

    mutating func include(_ pick:Pick){
        if pick.vertex>0{return}
        if pick.edge>0{edges.insert(pick.edge)}
        else if pick.face>=0{faces.insert(pick.face)}
        else{whole=true}
    }

    static func collect(_ studio:Studio)->[String:Self] {
        guard !studio.sketching,studio.draft?.kind != "paint",studio.draft?.edgeTreatment != true else{return [:]}
        var result=[String:Self]()
        for id in studio.boxIDs{result[id,default:Self()].whole=true}
        if let first=studio.focus,studio.draft?.usesCutter != true{result[first.id,default:Self()].include(first)}
        if let second=studio.second{result[second.id,default:Self()].include(second)}
        for p in studio.morePicks{result[p.id,default:Self()].include(p)}
        return result
    }

    // Reuse shade()'s ordered material ranges. Every triangle is drawn once,
    // with its original normals, instead of depth-testing a coplanar copy.
    func apply(to look:inout Look,options:DisplayOptions){
        guard options.style.shadedFaces else{return}
        if whole{look=Look(baseColor:options.selectedColor)}
        for face in faces{look.faces[face] = .plain(options.selectedFaceColor)}
    }

    // The OCCT edge table is one-based. Each entry spans a range of vertices
    // in the existing line buffer, shared even when the face has inner loops.
    func outline(_ body:SCNNode,piece:Piece,color:String,order:Int)->SCNNode? {
        guard !faces.isEmpty || !edges.isEmpty,
              let vertex=body.childNode(withName:"edges",recursively:false)?.geometry?.sources(for:.vertex).first,
              let loops=piece.surf["faceEdges"] as? NSArray,let ends=piece.surf["edgeEnds"] as? NSArray else{return nil}
        var ids=edges
        for face in faces where face>=0 && face<loops.count {
            if let ring=loops[face] as? [Int]{ids.formUnion(ring)}
        }
        var indices=[UInt32]()
        for id in ids.sorted() where id>0 && id<ends.count {
            guard let start=ends[id-1] as? Int,let end=ends[id] as? Int,
                  start>=0,start<end,end<=vertex.vectorCount else{continue}
            indices.append(contentsOf:UInt32(start)..<UInt32(end))
        }
        guard !indices.isEmpty else{return nil}
        let lines=SCNGeometryElement(indices:indices,primitiveType:.line)
        let geometry=SCNGeometry(sources:[vertex],elements:[lines])
        let ink=SCNMaterial()
        ink.lightingModel = .constant;ink.diffuse.contents=rgb(color)
        ink.writesToDepthBuffer=false
        geometry.materials=[ink]
        let node=SCNNode(geometry:geometry)
        node.renderingOrder=order;node.castsShadow=false;node.categoryBitMask=2
        for _ in 0..<2 {
            let extra=SCNNode(geometry:geometry)
            extra.renderingOrder=order;extra.castsShadow=false;extra.categoryBitMask=2
            node.addChildNode(extra)
        }
        body.addChildNode(node)
        return node
    }
}

extension OrbitView {
    func updateHover(_ next:Pick?){
        guard next?.id != hover?.id || next?.face != hover?.face else{return}
        hover=next
        hoverNode?.removeFromParentNode();hoverNode=nil
        if let next,let body=partNodes[next.id],let piece=renderMemo[next.id],let options=studio?.displayOptions{
            var selection=BodySelection()
            selection.include(next)
            hoverNode=selection.outline(body,piece:piece,color:options.highlightColor,order:12)
            if let hoverNode{refreshEdges(only:hoverNode)}
        }
        needsDisplay=true
    }
}
