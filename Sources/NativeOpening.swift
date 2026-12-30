import AppKit

/// The same file URL may be inspected explicitly, but an ordinary open should
/// activate an editable model whenever the stored data supports it.
struct NativeOpening: Decodable {
    struct Ring: Decodable {
        let material: Material?
        var values: [String:Double]
    }
    let sha: String
    let version: Int?
    let references: [String:String]?
    let extrusion: NativeSimpleExtrusion?
    let ring: Ring?
    let replay: NativeReplay?

    struct Design {
        let project: Project
        let input: NativeOpening
        let target: NativeSaveTarget?
    }

    static func read(_ file: URL, in folder: URL) throws -> Design? {
        let json = folder.appendingPathComponent(UUID().uuidString + ".json")
        let proof=json.appendingPathExtension("brep")
        defer {
            try? FileManager.default.removeItem(at:json)
            try? FileManager.default.removeItem(at:proof)
        }
        var data = Data()
        try NativeSWEngine.run(["editable",file.path,json.path],report:{ data = $0 })
        guard let info = try JSONDecoder().decode(Self?.self, from:data) else { return nil }
        if let plan=info.replay{
            let project=try plan.verifiedProject(proof:proof,in:folder)
            return Design(project:project, input:info, target:nil)
        }
        if let spec = info.extrusion {
            var project = try spec.project()
            if let material = info.ring?.material, material.valid { project.material = material }
            return Design(project:project, input:info, target:nil)
        }
        let project = try Project.readProject(json)
        guard project.nativeExtension == file.pathExtension.uppercased(), !project.features.isEmpty else {
            throw SWFailure("设计记录与文档类型不一致。")
        }
        return Design(project:project, input:info, target:info.verifiedTarget(file))
    }

    private func verifiedTarget(_ file:URL) -> NativeSaveTarget? {
        guard let version, NativeSaveTarget.canUpdate(file) else { return nil }
        let assembly = file.pathExtension.lowercased() == "sldasm"
        let destination = assembly ? file.deletingLastPathComponent() : file
        var hashes = references ?? [:]
        hashes[file.lastPathComponent] = sha
        if assembly {
            // Only a complete AxisCAD set can be replaced atomically. A
            // directory shared with any other file is always a Save As.
            guard destination.lastPathComponent == file.deletingPathExtension().lastPathComponent,
                  hashes.count > 1,
                  (try? NativeSaveTarget.fingerprint(destination,assembly:true)) == hashes else { return nil }
        }
        return NativeSaveTarget(destination:destination, main:file, faceted:false, strict:true,
                                version:version, fingerprints:hashes)
    }
}

/// Keep the original SOLIDWORKS feature IDs, material and properties when
/// editing a verified washer. A change beyond those fields requires Save As.
struct NativeRingSource {
    let url: URL
    let baseline: Project
    let values: [String:Double]
    let sha: String

    func dimensions(in project:Project) -> [String:Double]? {
        guard project.features.count == 2, baseline.features.count == 2 else { return nil }
        var normalized = project
        let sketch = project.features[0], pad = project.features[1]
        guard sketch.kind == "sketch", pad.kind == "pad", pad.sketchID == sketch.id,
              let depth = pad.p["depth"], depth > 0, let loop = sketch.contours?.first,
              sketch.contours?.count == 1, let a = sketch.p["d"], let b = loop.p["d"],
              min(a,b) > 0, a != b else { return nil }
        let circles = [SketchContour(sketch), loop]
        for circle in circles {
            guard circle.p["profile"] == 1, circle.p.allSatisfy({ key, value in
                key == "profile" || key == "d" || (["axis","x","y","z","du","dv"].contains(key) && value == 0)
            }), circle.points.isEmpty, circle.relations == nil, circle.detail == nil, circle.net == nil
            else { return nil }
        }
        // Activating the inner contour exchanges the two circles. Compare
        // everything except their order and the three editable dimensions.
        for i in normalized.features.indices {
            for key in profileKeys { normalized.features[i].p[key] = baseline.features[i].p[key] }
            normalized.features[i].contours = baseline.features[i].contours
        }
        normalized.features[1].p["depth"] = baseline.features[1].p["depth"]
        guard normalized == baseline else { return nil }
        return ["diameter":max(a,b),"bore":min(a,b),"height":depth]
    }

    func save(_ dimensions:[String:Double], project:Project) throws -> Self {
        let fm = FileManager.default
        guard NativeSaveTarget.canUpdate(url), try NativeRequest.hash(url) == sha else {
            throw SWFailure("原件已被其他程序修改或只读，请另存为。")
        }
        let changes = dimensions.filter { abs($0.value - (values[$0.key] ?? -1)) > 1e-8 }
        if changes.isEmpty { return self }
        let stage = url.deletingLastPathComponent().appendingPathComponent(".Axis-" + UUID().uuidString + ".SLDPRT")
        defer { try? fm.removeItem(at:stage) }
        let job:Dict = ["part":url.path,"partSHA":sha,"sourceSHA":sha,"fields":changes]
        try NativeSWEngine.run(["features",url.path,stage.path],request:try JSONSerialization.data(withJSONObject:job))
        let checked = try SWDisplay(stage)
        let fields = checked.file.editable?[stage.path]?.fields ?? []
        guard checked.file.visible == 1, checked.file.faces > 0,
              dimensions.allSatisfy({ key, value in fields.contains { $0.key == key && abs($0.mm-value) < 1e-7 } }),
              NativeSaveTarget.canUpdate(url), try NativeRequest.hash(url) == sha else {
            throw SWFailure("不能确认全部尺寸，或磁盘文件已改变。已保留原件。")
        }
        _ = try fm.replaceItemAt(url, withItemAt:stage)
        return Self(url:url, baseline:project, values:dimensions, sha:checked.file.sourceSHA256)
    }
}

extension Studio {
    var nativeFileURL:URL? {
        guard let file = nativeTarget?.main ?? openedFrom,
              NativeSWEngine.formats.contains(file.pathExtension.lowercased()) else { return nil }
        return file
    }

    func openNativeFile(_ file:URL, original:Bool) {
        inspectOriginal = original
        if original { openRecords(file); return }
        busy = true
        show("正在读取草图和特征…")
        let folder = temp
        queue.async { [weak self] in
            let design = try? NativeOpening.read(file, in:folder)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.openedFrom == file else { return }
                self.busy = false
                guard let design else { self.openRecords(file); return }
                self.rebuild(design.project, mode:3, fit:true, failure:{ [weak self] _ in
                    self?.openRecords(file)
                }, success:{ [weak self] in
                    guard let self else { return }
                    if let extrusion = design.input.extrusion {
                        let mass = self.kernel.request(["action":"mass","keys":self.parts.map(\.id)])
                        guard self.parts.count == 1, let volume = mass["volume"] as? Double,
                              abs(volume - extrusion.volume) <= max(1e-9,extrusion.volume*1e-8) else {
                            self.openRecords(file)
                            return
                        }
                    }
                    self.nativeTarget = design.target
                    if let replay=design.input.replay{
                        self.nativeReplay=NativeReplaySource(url:file,sha:design.input.sha,plan:replay,baseline:self.doc)
                    }
                    if let ring = design.input.ring {
                        self.nativeRing = NativeRingSource(url:file, baseline:self.doc,
                                                           values:ring.values, sha:design.input.sha)
                    }
                    self.expandedProfiles = Set(self.doc.activeFeatures.filter { $0.sketchID != nil }.prefix(4).map(\.id))
                    self.treeVisible = true
                    self.manager = 0
                    self.remember(file)
                    if let replay=design.input.replay{
                        self.show("已核对并重建 \(replay.steps.count) 项原始草图和特征 · \(replay.fields.count) 项尺寸可回写")
                    } else if design.input.extrusion == nil {
                        self.show("已打开设计历史 · 双击草图或特征即可编辑")
                    } else if self.nativeRing != nil {
                        self.show("可编辑原始直径和拉伸深度 · 其他改动请另存为")
                    } else {
                        self.show("已重建可编辑拉伸 · 另存为可保留原文件")
                    }
                })
            }
        }
    }

    private func openRecords(_ file:URL) {
        let model = NativeDocument(file)
        model.owner = self
        if !inspectOriginal {
            model.openingReport = "原始特征树 · 仅已核对的尺寸可直接修改"
        }
        native = model
        tab=model.kind == .assembly ? 3:0
        model.load()
    }

    func saveRing(_ source:NativeRingSource, project:Project, dimensions:[String:Double]) {
        busy = true
        show("正在核对尺寸并保存原生零件…")
        queue.async { [weak self] in
            let result = Result { try source.save(dimensions, project:project) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                do {
                    let updated = try result.get()
                    self.noteSaved(project,file:source.url)
                    self.openedFrom = source.url
                    self.nativeRing = updated
                } catch { self.saveProblem(error.localizedDescription) }
            }
        }
    }
}
