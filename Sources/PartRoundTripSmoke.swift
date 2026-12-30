#if AXIS_TEST
import AppKit

// Use the real sketch input view, extrusion command and native writers. The
// optional washer is an existing, independently authored part, never a template.
func partRoundTripSmoke(_ book: DocumentBook, _ dir: URL, washer: String?,
                        capture: @escaping (Studio, URL, String) -> Void) {
    let plate = dir.appendingPathComponent("01-Plate-80x40x10-SW24.SLDPRT")
    let ring = dir.appendingPathComponent("02-Washer-16x8x3.SLDPRT")
    let previous = dir.appendingPathComponent("Plate-2025.SLDPRT")
    let converted = dir.appendingPathComponent("Plate-rebuilt-2024.SLDPRT")
    let original = washer.map { URL(fileURLWithPath: $0).standardizedFileURL }
    let originalHash = original.map { try! NativeRequest.hash($0) }
    var steps = [() -> Void]()
    let first = book.current
    func click(_ view: NSView, _ p: CGPoint) {
        let window = view.window!
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: kind, location: view.convert(p, to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            window.sendEvent(event)
        }
    }
    steps.append {
        precondition(MacSolidWorks.has2024Box && !FileManager.default.fileExists(atPath: plate.path))
        let menu = MacSolidWorks.versionMenu(previous:nil)
        precondition(menu.selectedItem?.tag == (MacSolidWorks.available ? 0 : 2024))
        precondition(MacSolidWorks.versionMenu(previous:2024).selectedItem?.tag == 2024)
        if MacSolidWorks.available {
            precondition(MacSolidWorks.versionMenu(previous:2025).selectedItem?.tag == 2025)
        }
        for ext in ["SLDPRT", "sldprt", "SLDASM"] {
            let file = dir.appendingPathComponent("Part v1.2." + ext)
            let panel = NSSavePanel.nativeCopy(of:file, suffix:" 修改")
            precondition(panel.nameFieldStringValue == "Part v1.2 修改." + ext, panel.nameFieldStringValue)
        }
        let folder = NSSavePanel.nativeCopy(of:dir.appendingPathComponent("A.SLDASM"), suffix:" 修改", folder:true)
        precondition(folder.nameFieldStringValue == "A 修改" && folder.allowedContentTypes.isEmpty)
        book.newModel(false)
        first.ownerWindow?.setContentSize(NSSize(width: 1240, height: 800))
    }
    steps.append {
        first.name = plate.deletingPathExtension().lastPathComponent
        first.trigger("sketch")
    }
    steps.append {
        let view = first.orbit!
        let label = view.referencePlanes.first { $0.id == .top }!.label
        click(view, CGPoint(x:label.midX, y:label.midY))
        precondition(first.sketching && first.draft?.p["axis"] == 0)
        first.trigger("centerRect")
    }
    steps.append {
        let view = findSketchInput(first.ownerWindow!.contentView!)!
        let projection = first.sketchCamera.projection
        click(view, projection.screen(.zero))
        precondition(first.sketchAnchor != nil)
        click(view, projection.screen(CGPoint(x:40,y:20)))
        precondition(!first.sketchBlank && first.draft?.p["w"] == 80 && first.draft?.p["h"] == 40)
    }
    steps.append {
        capture(first,dir,"01-sketch")
        if first.editingEntity { first.apply() }
        first.trigger("sketch")
    }
    steps.append {
        precondition(first.doc.features.count == 1 && first.selectedSketch != nil)
        first.trigger("pad")
        precondition(first.draft?.kind == "pad")
        first.draft?.p["depth"] = 10
    }
    steps.append {
        capture(first,dir,"02-extrude")
        first.apply()
    }
    steps.append {
        precondition(first.parts.count == 1 && first.doc.features.count == 2)
        precondition(first.doc.features[1].sketchID == first.doc.features[0].id)
        let mass = first.kernel.request(["action":"mass","keys":first.showing.map(\.id)])
        precondition(abs((mass["volume"] as? Double ?? 0)-32000)<1e-5)
        first.orient(0)
    }
    steps.append {
        capture(first,dir,"03-solid")
        first.writeLocal2025(to:plate, strict:true)
    }
    steps.append {
        guard let saved=first.nativeTarget else {fatalError(first.problem)}
        precondition(saved.version == 2024 && saved.main == plate)
        let changed:Dict = ["parts":[["kind":"cylinder"]]]
        precondition(MacSolidWorks.outputVersion(changed,assembly:false,selected:nil,previous:saved) == 2024)
        precondition(MacSolidWorks.outputVersion(changed,assembly:false,selected:nil,previous:nil) == 2025)
        // A document tab already owns the source URL. Open an independent copy.
        let copy = dir.appendingPathComponent("Plate-reopen.SLDPRT")
        try! FileManager.default.copyItem(at:plate,to:copy)
        book.open([copy])
    }
    steps.append {
        let native = book.current.native!
        let file = native.display!.file
        precondition(native.source.lastPathComponent == "Plate-reopen.SLDPRT" && file.visible == 1)
        precondition(file.history?.contains { $0.type == "moProfileFeature_c" && $0.curves == 4 } == true)
        precondition(file.history?.contains { $0.type == "moExtrusion_c" && $0.dimensions.first?.value == 0.01 } == true)
        capture(book.current,dir,"04-plate")
        book.restoreDesign(native)
    }
    steps.append {
        let edited = book.current
        precondition(edited !== first && edited.parts.count == 1 && edited.doc.features == first.doc.features)
        edited.editSketch(edited.doc.features[1])
        edited.draft?.p["w"] = 90
        if edited.editingEntity { edited.apply() }
        edited.trigger("sketch")
    }
    steps.append {
        let edited = book.current
        precondition(abs(edited.visibleSize[0]-90)<1e-5 && edited.doc.features[1].p["w"] == 90)
        print("PASS plate: 80 x 40 x 10 mm, restored sketch drives width to 90 mm in memory")
    }
    if MacSolidWorks.available {
        steps.append {
            book.current.writeLocal2025(to:previous, strict:true, targetVersion:2025) { result in
                guard case .success(let file) = result else { fatalError("2025 export failed") }
                book.open([file])
            }
        }
        steps.append {
            let native = book.current.native!
            precondition(native.source == previous)
            book.restoreDesign(native)
        }
        steps.append {
            let edited = book.current
            precondition(edited.doc.features[1].p["w"] == 90)
            edited.writeLocal2025(to:converted, strict:true, targetVersion:2024)
        }
        steps.append {
            let edited = book.current
            precondition(edited.nativeTarget?.version == 2024 && edited.nativeTarget?.main == converted)
            precondition((try! MacSolidWorks.restore(converted)).features == edited.doc.features)
            print("PASS AxisCAD history from a 2025 box rebuilt and saved as 2024")
        }
    }
    if let original {
        steps.append { book.open([original]) }
        steps.append {
            let doc = book.current.native!
            let part = doc.display!.file.editable![original.path]!
            precondition(part.sha == originalHash && part.mm == 2)
            precondition(part.fields?.contains { $0.key == "diameter" && $0.mm == 12 } == true)
            precondition(part.fields?.contains { $0.key == "bore" && $0.mm == 8 } == true)
            capture(book.current,dir,"05-source")
            doc.treeInputs = ["diameter":"16", "height":"3"]
        }
        steps.append {
            let doc = book.current.native!
            capture(book.current,dir,"06-edit")
            let part = doc.display!.file.editable![original.path]!
            doc.saveDepth(original,part,mm:part.mm,to:ring,fields:doc.treeInputs.mapValues { Double($0)! })
        }
        steps.append {
            let doc = book.current.native!
            precondition(doc.source == ring && (try! NativeRequest.hash(original)) == originalHash)
            let part = doc.display!.file.editable![ring.path]!
            precondition(part.mm == 3 && part.fields?.contains { $0.key == "diameter" && $0.mm == 16 } == true)
            precondition(part.fields?.contains { $0.key == "bore" && $0.mm == 8 } == true)
            capture(book.current,dir,"07-washer")
            print("PASS washer: native diameters 16 / 8 mm, 3 mm extrusion, original unchanged")
        }
    }
    func tick() {
        if !book.current.working {
            let s = book.current
            print("PART",steps.count,s.native?.problem ?? s.problem,s.native?.status ?? s.status)
            fflush(stdout)
            if steps.isEmpty { print("PART ROUNDTRIP PASS"); fflush(stdout); exit(0) }
            steps.removeFirst()()
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { tick() }
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+120) { fatalError("Part round trip timeout") }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.65) { tick() }
}
#endif
