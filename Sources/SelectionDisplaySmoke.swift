#if AXIS_TEST
import AppKit
import SceneKit

// Exercise actual Metal pixels. A valid pick and a nonempty scene graph alone
// do not detect tiles that disappear only at particular camera orientations.
func selectionDisplaySmoke(_ book:DocumentBook,_ dir:URL){
    Task{@MainActor in
        let s=book.current
        @MainActor func pause(_ ms:UInt64) async{try? await Task.sleep(nanoseconds:ms*1_000_000)}
        await pause(350)
        let palette=DisplayOptions()
        precondition(palette.selectedFaceColor=="0080FF" && palette.selectedColor=="53A9FF")
        precondition(palette.highlightColor=="FF8000" && palette.edgeColor=="000000")
        var old=try! JSONSerialization.jsonObject(with:JSONEncoder().encode(palette)) as! [String:Any]
        old["selectedFaceColor"]=nil;old["selectedColor"]="348AFF"
        old["edgeColor"]="101010";old["highlightColor"]="FF9B2D";old["scene"]=2
        var migrated=try! DisplayOptions.decode(JSONSerialization.data(withJSONObject:old))
        precondition(migrated.scene==2)
        migrated.scene=0;precondition(migrated==palette)
        old["selectedColor"]="AB1234";old["highlightColor"]="334455"
        migrated=try! DisplayOptions.decode(JSONSerialization.data(withJSONObject:old))
        precondition(migrated.selectedFaceColor=="AB1234" && migrated.selectedColor=="AB1234" && migrated.highlightColor=="334455")
        let window=s.ownerWindow!
        window.setContentSize(NSSize(width:1360,height:814))
        let pad=Feature("pad","Plate",["w":180,"h":48,"depth":21],"","plate")
        let cut=Feature("cut","Slot",["w":72,"h":25,"depth":-22,"z":21,"through":1],"plate","slot")
        s.rebuild(Project(features:[pad,cut]),mode:3,fit:true)
        await pause(700)
        for _ in 0..<200 where s.working{await pause(40)}
        guard let v=s.orbit,let piece=s.parts.first,let body=v.partNodes[piece.id],
              let ends=piece.surf["ends"] as? [Int] else{preconditionFailure("Missing plate")}
        let original=s.doc,history=s.history.count
        let volume=s.kernel.request(["action":"mass","keys":[piece.id]])["volume"] as! Double
        precondition(abs(volume-143640)<0.001)
        precondition(v.renderingAPI == .metal)
        v.endMotion();v.eye = -0.1;v.lift=0.34;v.roll = -0.055;v.orient(5)
        await pause(180)
        let frontPoint=SIMD3<Double>(0,-24,10),topPoint=SIMD3<Double>(60,0,21)
        let front=v.hit(v.projection.project(frontPoint))!,top=v.hit(v.projection.project(topPoint))!
        precondition(front.face>=0 && top.face>=0 && top.face != front.face)
        s.select(front);await pause(100);v.update(s)
        let selected=body.geometry!
        precondition(selected.elements.map(\.primitiveCount).reduce(0,+)==ends.last!)
        precondition(v.selectedOutlines.first?.geometry?.elements.first?.primitiveCount==4)
        @MainActor func checkPixels(_ filled:Bool,save:String?=nil){
            let bitmap=NSBitmapImageRep(data:v.snapshot().tiffRepresentation!)!
            if let save{try! bitmap.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(save+".png"))}
            for x in stride(from:-86,through:86,by:3){
                for z in stride(from:2,through:19,by:2){
                    let p=v.projection.project([Double(x),-24,Double(z)])
                    let px=Int(p.x/v.bounds.width*CGFloat(bitmap.pixelsWide))
                    let py=Int((1-p.y/v.bounds.height)*CGFloat(bitmap.pixelsHigh))
                    let c=bitmap.colorAt(x:px,y:py)!.usingColorSpace(.sRGB)!
                    precondition((c.blueComponent-c.redComponent>0.3)==filled,"Incorrect coverage at \(px), \(py): \(c)")
                }
            }
        }
        for i in 0..<40 {
            v.eye = -0.1 + Double(i)*0.019
            v.lift = 0.34 + 0.16*sin(Double(i)*0.34);v.locate()
            await pause(20)
            precondition(body.geometry===selected && v.hit(v.projection.project(frontPoint))?.face==front.face)
            autoreleasepool{checkPixels(true,save:i==9 ? "selected":nil)}
        }
        print("PASS 40 shaded face rotations");fflush(stdout)
        v.updateHover(top)
        precondition(v.hoverNode?.geometry?.elements.first?.primitiveCount==8 && body.geometry===selected)
        checkPixels(true,save:"hover")
        v.clearHover()
        precondition(v.hoverNode==nil)
        s.selectPointer(top,adding:true);await pause(140);v.update(s)
        precondition(v.selectedOutlines.count==1 && v.selectedOutlines.first?.geometry?.elements.first?.primitiveCount==11)
        precondition(v.hit(v.projection.project(topPoint))?.face==top.face)
        print("PASS selected and hovered outlines, top and front hit tests");fflush(stdout)
        v.orient(1);await pause(150)
        let center=v.hit(v.projection.project([0,0,21]))
        precondition(center==nil,"Unexpected hit through slot: \(String(describing:center))")
        s.clearSelection();await pause(140);v.update(s)
        precondition(v.selectedOutlines.isEmpty && body.geometry?.elements.count==1)
        var edge=front;edge.edge=(piece.surf["faceEdges"] as! [[Int]])[front.face][0]
        s.select(edge);await pause(140);v.update(s)
        precondition(body.geometry?.elements.count==1 && v.selectedOutlines.first?.geometry?.elements.first?.primitiveCount==1)
        print("PASS through hole and edge selection");fflush(stdout)
        s.select(front);await pause(140);v.orient(6);v.update(s);await pause(140)
        checkPixels(false)
        v.orient(2);v.update(s)
        for mode in DisplayStyle.allCases{
            print("Checking display",mode.name);fflush(stdout)
            s.displayOptions.style=mode;await pause(160);v.update(s)
            checkPixels(mode.shadedFaces)
        }
        s.displayOptions=palette
        v.orient(2);v.update(s);await pause(100)
        @MainActor func middle(_ type:NSEvent.EventType,_ dx:CGFloat){
            let pos=CGPoint(x:v.bounds.midX+dx,y:v.bounds.midY)
            let event=NSEvent.mouseEvent(with:type,location:v.convert(pos,to:nil),modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                context:nil,eventNumber:1,clickCount:1,pressure:1)!
            let cg=event.cgEvent!
            cg.setIntegerValueField(.mouseEventButtonNumber,value:2)
            window.sendEvent(NSEvent(cgEvent:cg)!)
        }
        print("PASS occlusion and all display styles");fflush(stdout)
        let initial=v.projection.normal
        middle(.otherMouseDown,0)
        for i in 1...12 {
            middle(.otherMouseDragged,CGFloat(i*4));await pause(40)
            autoreleasepool{checkPixels(true)}
        }
        middle(.otherMouseUp,48)
        precondition(v.projection.normal != initial && s.focus==front)
        print("PASS drag");fflush(stdout)
        s.clearSelection();await pause(160);v.update(s);checkPixels(false)
        precondition(s.doc==original && s.history.count==history)
        DisplayOptions.store.removePersistentDomain(forName:CommandLayout.testDomain)
        print("SELECTION PASS 40 rotations, face and hole outlines, hover, multi-select, edge, 5 display styles, preference migration and clear")
        fflush(stdout);exit(0)
    }
}
#endif
