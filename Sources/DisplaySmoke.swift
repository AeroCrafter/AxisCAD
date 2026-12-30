#if AXIS_TEST
import Cocoa
import SceneKit
import PDFKit
import simd

// Real tabs, the same mouse dispatch used for sketches, and real Metal
// geometry. All writes use the validation app and its private test folder.
func displaySmoke(_ book:DocumentBook,_ dir:URL,capture:@escaping (Studio,URL,String)->Void){
    Task{@MainActor in
        let part=book.current
        @MainActor func pause(_ delay:UInt64=320) async{
            try? await Task.sleep(nanoseconds:delay*1_000_000)
            for _ in 0..<200 where book.current.working {try? await Task.sleep(nanoseconds:40_000_000)}
            precondition(!book.current.working && book.current.problem.isEmpty,book.current.problem)
        }
        @MainActor func shot(_ name:String){capture(book.current,dir,name)}
        @MainActor func panel(_ name:String){
            guard let view=book.current.ownerWindow?.attachedSheet?.contentView else{preconditionFailure("missing options")}
            view.layoutSubtreeIfNeeded()
            let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name+".png"))
        }
        let store=DisplayOptions.store
        precondition(!part.canChangeProperties && OptionsPage.display.matches("带边线") && OptionsPage.model.matches("材质"))
        let originalD=UserDefaults.standard.bool(forKey:"AxisDirectD")
        part.ownerWindow?.setContentSize(NSSize(width:1250,height:820))
        part.newDocument(false)
        await pause()
        part.choosePlane(.top);part.trigger("sketch");part.trigger("centerRect")
        await pause(850)
        guard let window=part.ownerWindow,let root=window.contentView,let pointer=findSketchInput(root) else{preconditionFailure("missing sketch input")}
        @MainActor func click(_ x:CGFloat,_ y:CGFloat){
            let p=part.sketchCamera.projection.screen(CGPoint(x:x,y:y))
            for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp]{
                let event=NSEvent.mouseEvent(with:kind,location:pointer.convert(p,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
                window.sendEvent(event)
            }
        }
        click(0,0);click(40,20)
        precondition(part.draft?.p["w"]==80 && part.draft?.p["h"]==40)
        part.finishSketch()
        await pause()
        part.trigger("pad");part.draft?.p["depth"]=12
        await pause()
        precondition(part.previewMesh != nil && part.parts.isEmpty)
        shot("extrusion-preview");part.apply()
        await pause(500)
        let id=part.parts.first!.id
        @MainActor func neutral(_ s:Studio){
            let piece=s.parts.first!
            let look=s.look(piece)
            precondition(s.doc.material(for:piece.id)==nil && look.body==nil && look.faces.isEmpty)
            precondition(s.doc.features.allSatisfy{$0.kind != "paint" && $0.finish==nil})
            let stage=s.orbit!,m=stage.partNodes[piece.id]!.geometry!.firstMaterial!
            precondition(stage.preview.geometry==nil && m.lightingModel == .lambert && m.multiply.contents is NSColor)
            precondition(stage.partNodes[piece.id]!.geometry!.sources(for:.texcoord).isEmpty)
            let c=(m.diffuse.contents as! NSColor).usingColorSpace(.sRGB)!,expected=rgb(look.baseColor)
            precondition(abs(c.redComponent-expected.redComponent)<0.001 && abs(c.greenComponent-expected.greenComponent)<0.001 && abs(c.blueComponent-expected.blueComponent)<0.001)
        }
        neutral(part)
        let mass=part.kernel.request(["action":"mass","keys":[id]])
        precondition(abs((mass["volume"] as! Double)-38400)<0.001 && mass["mass"]==nil)
        shot("extrusion")
        let before=part.doc
        part.select(Pick(id:id));part.trigger("paint")
        precondition(part.draft?.finish==nil && part.look(part.parts[0]).body==nil)
        part.apply();precondition(part.doc==before && !part.hasCommand)
        part.clearSelection()
        print("PASS 80 x 40 x 12, preview removed, no material or implicit paint, 38400 cubic millimetres")
        let newFile=dir.appendingPathComponent("Extrusion.axis")
        part.archive(to:newFile)
        let saved=try! Project.readProject(newFile)
        precondition(saved.properties==nil && saved.material==nil && saved.features.last?.finish==nil)
        part.openOptions()
        await pause(480);panel("options")
        part.panel=""
        await pause()
        part.openOptions(.display)
        await pause(480);panel("display")
        part.panel=""
        await pause()
        for page in [OptionsPage.view,.performance]{
            part.openOptions(page)
            await pause(380);panel(page == .view ? "view":"performance")
            part.panel=""
            await pause()
        }
        part.openOptions(.model)
        await pause(480);panel("model")
        part.panel=""
        await pause()
        var draft=OptionsDraft(part)
        draft.system.display.scene=1;draft.system.display.style = .shaded
        draft.system.display.shadows=true;draft.document.shading="5577AA"
        precondition(part.drawEdges && part.sceneStyle==0 && part.doc.properties==nil)
        draft.reset(.colors)
        precondition(draft.system.display.scene==0 && draft.system.display.shadows)
        draft.reset(.display)
        draft.reset(.model)
        precondition(draft.system==DesktopPreferences(part) && draft.document==DocumentProperties())
        let depth=part.history.count
        part.newDocument(true)
        await pause()
        let assembly=book.current
        precondition(assembly !== part && assembly.doc.assembly==true)
        draft=OptionsDraft(assembly)
        draft.system.display.style = .shaded
        draft.system.display.scene=1;draft.system.display.shadows=true
        draft.system.display.triad=false;draft.system.display.automaticRelations=false
        draft.commit(assembly)
        precondition(!part.drawEdges && part.shadows && part.sceneStyle==1 && !part.curves.automatic)
        precondition(!assembly.dirty && !part.dirty && part.history.count==depth)
        precondition(DisplayOptions.load()==part.displayOptions && part.displayOptions==assembly.displayOptions)
        book.activate(part)
        await pause()
        precondition(part.orbit?.partNodes[id]?.childNode(withName:"edges",recursively:false)?.isHidden==true)
        shot("shared")
        for mode in DisplayStyle.allCases {
            part.displayOptions.style=mode
            await pause(120)
            guard let body=part.orbit?.partNodes[id],let m=body.geometry?.firstMaterial else{preconditionFailure("lost body")}
            precondition(m.colorBufferWriteMask.isEmpty == !mode.shadedFaces && m.writesToDepthBuffer == (mode != .wire))
            precondition((body.childNode(withName:"hiddenEdges",recursively:false) != nil) == (mode == .hiddenVisible))
            if !mode.shadedFaces {shot("style-"+String(mode.rawValue))}
        }
        print("PASS common settings propagated across existing tabs and five display styles")
        part.displayOptions=DisplayOptions()
        draft=OptionsDraft(part)
        draft.document.shading="5577AA";draft.document.spacing=5;draft.document.antiAliasing=2
        draft.document.firstAngle=true;draft.document.hiddenLines=false;draft.document.lengthDigits=1
        draft.useForAssemblies=true
        draft.commit(part)
        await pause()
        precondition(part.sketchStep==0.5 && part.drawPoint(UV(4.67,7.29),in:SketchNetwork())==UV(4.5,7.5))
        precondition(part.orbit?.antialiasingMode == .multisampling2X)
        precondition(assembly.doc.properties==nil && part.dirty && !assembly.dirty)
        precondition(part.look(part.parts[0]).baseColor=="5577AA")
        shot("custom-color")
        let settings=dir.appendingPathComponent("Settings.axis")
        part.archive(to:settings)
        let read=try! Project.readProject(settings)
        precondition(read.revision==20 && read.documentProperties==draft.document)
        part.historyStep(false);await pause()
        precondition(part.doc.properties==nil)
        part.historyStep(true);await pause()
        precondition(part.doc.documentProperties==draft.document)
        part.projectViews(wholeModel:true);await pause()
        shot("first-angle")
        let drawing=PDFDocument(url:part.drawingFile!)!
        precondition(drawing.string?.contains("第一角法")==true)
        try! Data(contentsOf:part.drawingFile!).write(to:dir.appendingPathComponent("first-angle.pdf"))
        draft=OptionsDraft(part);draft.document.firstAngle=false;draft.commit(part)
        precondition(PDFDocument(url:part.drawingFile!)?.string?.contains("第三角法")==true)
        part.drawingFile=nil
        print("PASS document-only shading, grid snapping, antialiasing, undo, redo, file round trip and projection")
        part.newDocument(true)
        await pause()
        precondition(book.current.doc.documentProperties==read.documentProperties)
        precondition(!book.current.dirty && book.current.drawEdges && !book.current.shadows)
        book.current.newDocument(false)
        await pause()
        let current=book.current
        precondition(current.doc.properties==nil && current.displayOptions==part.displayOptions)
        var legacy=Project.constrained()
        legacy.features[0].color="A5AFBE"
        current.rebuild(legacy,mode:3,fit:true)
        await pause(450)
        neutral(current);shot("plate")
        let p=current.parts[0]
        current.select(Pick(id:p.id));current.trigger("paint")
        current.draft?.finish=Finish.library[0];current.draft?.color=Finish.library[0].color
        current.apply();await pause()
        precondition(current.look(p).body==Finish.library[0])
        precondition(current.orbit?.partNodes[p.id]?.geometry?.firstMaterial?.lightingModel == .physicallyBased)
        shot("explicit-aluminium")
        current.applyMaterial(Material.examples[1],to:[])
        current.removeAppearances(p.id);await pause()
        precondition(current.look(p).body==nil && current.doc.material==Material.examples[1])
        current.historyStep(false);await pause()
        precondition(current.look(p).body==Finish.library[0])
        print("PASS legacy gray, explicit brushed aluminum, removable appearance, independent density, undo and new templates")
        if let path=ProcessInfo.processInfo.environment["AXIS_DISPLAY_SAMPLE"] {
            let sample=try! Project.readProject(URL(fileURLWithPath:path))
            current.rebuild(sample,mode:3,fit:true)
            await pause(500)
            let item=current.parts.first!
            precondition(current.look(item).body != nil && !current.look(item).faces.isEmpty)
            shot("existing-finishes")
            print("PASS existing project with explicit body and face finishes")
        }
        if let path=ProcessInfo.processInfo.environment["AXIS_DISPLAY_PART"] {
            // Restrict the in-place edit to our own disposable copy.
            let work=dir.appendingPathComponent(UUID().uuidString)
            try! FileManager.default.createDirectory(at:work,withIntermediateDirectories:false)
            let sample=URL(fileURLWithPath:path)
            let copy=work.appendingPathComponent(sample.lastPathComponent)
            try! FileManager.default.copyItem(at:sample,to:copy)
            let source=try! MacSolidWorks.restore(copy)
            precondition(source.features.map(\.kind)==["sketch","pad"])
            book.open([copy])
            await pause(700)
            let tab=book.current
            precondition(tab.native==nil && tab.modeling && tab.nativeTarget?.main==copy)
            precondition(tab.doc.features.map(\.id)==source.features.map(\.id) && tab.doc.features[1].sketchID==source.features[0].id)
            precondition(tab.treeVisible && tab.ribbonVisible && !tab.dirty)
            neutral(tab);shot("reopened")
            let width=source.features[0].p["w"]!,depth=source.features[1].p["depth"]!
            let previousNormal=tab.orbit!.projection.normal
            tab.editSketch(tab.doc.features[1]);await pause(550)
            precondition(tab.sketching && tab.editing==source.features[0].id)
            precondition(tab.orbit?.partNodes[source.features[1].id]?.isHidden==true)
            tab.draft?.p["w"]=width+4
            await pause()
            shot("edit-sketch");tab.finishSketch()
            await pause(480)
            precondition(abs(tab.visibleSize[0]-width-4)<0.001)
            precondition(simd_distance(previousNormal,tab.orbit!.projection.normal)<1e-6)
            precondition(tab.orbit?.partNodes[source.features[1].id]?.isHidden==false)
            tab.edit(tab.doc.features[1]);tab.draft?.p["depth"]=depth+2
            await pause()
            shot("edit-depth");tab.apply();await pause()
            precondition(tab.dirty && tab.native==nil)
            tab.save();await pause(850)
            precondition(!tab.dirty && tab.nativeTarget?.main==copy && tab.savePanel==nil)
            book.close(tab)
            await pause()
            book.open([copy])
            await pause(700)
            let reopened=book.current
            precondition(reopened !== tab && reopened.modeling && reopened.native==nil)
            precondition(reopened.doc.features[0].p["w"]==width+4 && reopened.doc.features[1].p["depth"]==depth+2)
            precondition(abs(reopened.visibleSize[0]-width-4)<0.001 && abs(reopened.visibleSize[2]-depth-2)<0.001)
            neutral(reopened);shot("resaved")
            book.open([copy])
            precondition(book.current===reopened)
            print("PASS same modeling workspace, sketch and depth, Save and reopen",width,depth,reopened.visibleSize,copy.path)
            book.open([copy],original:true)
            await pause(650)
            let records=book.current
            precondition(records !== reopened && records.native?.display?.file.visible==1)
            shot("source-records")
            records.sceneStyle=1
            precondition(reopened.sceneStyle==1)
            records.displayOptions=DisplayOptions()
            book.open([copy])
            await pause()
            precondition(book.current===reopened && reopened.modeling)
            print("PASS explicit file inspection and switch back to editable model")
        }
        precondition(UserDefaults.standard.bool(forKey:"AxisDirectD")==originalD)
        store.removePersistentDomain(forName:CommandLayout.testDomain)
        for tab in book.tabs{tab.dispose()}
        print("DISPLAY PASS");fflush(stdout);exit(0)
    }
}
#endif
