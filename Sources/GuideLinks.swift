import SwiftUI

// Stable IDs only. Section shapes are derived from the enabled upstream history
// for each build, so an edit cannot leave a cached copy of an old outline.
struct GuideLinks: Codable, Equatable {
    var profile: String?
    var path: String?
    var sections: [String]?
    // Each station gives cumulative turns, local pitch and pitch-circle diameter.
    var stations: [[Double]]?
}

extension Feature {
    var hasGuides: Bool { kind == "helix" || guides != nil }
    var linkedIDs: [String] {
        [sketchID, holeLocations?.source, guides?.profile, guides?.path].compactMap { $0 } + (guides?.sections ?? []) + (extraSketchIDs ?? [])
    }
    var usesGuideEditor: Bool { ["helix", "sweep", "loft"].contains(kind) }
    var manualPath: Bool { kind == "curve" || (kind == "sweep" && guides?.path == nil) }
    var manualSections: Bool { kind == "loft" && guides?.sections == nil }
    var hasPlacement: Bool {
        if kind == "helix" { return guides?.profile == nil }
        if kind == "sweep" { return manualPath }
        if kind == "loft" { return manualSections }
        return placed
    }
    func earlier(in doc: Project) -> [Feature] {
        doc.activeFeatures.prefix { $0.id != id }.filter { !$0.skip }
    }
    var usableOutline: Feature? {
        guard kind == "sketch", !skip else { return nil }
        if hasNetwork{
            guard let graph=try? unifiedNetwork(),(try? graph.paths(allowOpen:false).count)==1 else{return nil}
            var single=self;single.adopt(graph);return single
        }
        var list = construction ? [] : [self]
        list += (contours ?? []).filter { $0.detail?.construction != true }.map { $0.feature(basis) }
        return list.count == 1 ? list[0] : nil
    }
    var canDriveHelix: Bool { usableOutline?.profileIndex == 1 }
    var canDrivePath: Bool { kind == "curve" || kind == "helix" || usableOutline != nil }

    func mergeGuideInputs(_ rec: inout Dict, project: Project) throws {
        guard !skip, usesGuideEditor else { return }
        let prior = earlier(in: project)
        func source(_ key: String) throws -> Feature {
            guard let item = prior.first(where: { $0.id == key }) else {
                throw StatusError("关联的草图或路径已删除、已压缩或排在本特征之后。")
            }
            return item
        }
        func outline(_ id: String) throws -> Dict {
            guard let shape = try source(id).usableOutline else {
                throw StatusError("请选择仅含一个普通闭合轮廓的草图。")
            }
            var record = try shape.wireRecords(sketch:false)[0]
            record["kind"] = "sketch"
            record["sketchSource"] = id
            return record
        }
        if kind == "helix" {
            if let id = guides?.profile {
                guard try source(id).canDriveHelix else { throw StatusError("螺旋线需要单圆草图。") }
                rec["circle"] = try outline(id)
            }
            if p["helixMode"] == 4 {
                let rows = guides?.stations ?? []
                guard !rows.isEmpty, rows.count <= 64,
                      rows.allSatisfy({ $0.count == 3 && $0.allSatisfy { $0.isFinite && $0 > 0 && $0 < 1e5 } })
                else { throw StatusError("请检查变螺距区段的圈数、螺距和直径。") }
                rec["regions"] = rows
            }
            return
        }
        if p["solid"] == 0 && (p["subtract"] == 1 || p["merge"] == 1) {
            throw StatusError("合并或切除需要实体截面，请先封闭为实体。")
        }
        if kind == "loft", let ids = guides?.sections {
            guard (2...64).contains(ids.count), Set(ids).count == ids.count else {
                throw StatusError("请依次选择至少两个不同的截面草图。")
            }
            rec["sections"] = try ids.map(outline)
        }
        if kind == "sweep" {
            if let id = guides?.path {
                let item = try source(id)
                guard item.canDrivePath, id != guides?.profile else {
                    throw StatusError("请选取独立的扫描路径和截面草图。")
                }
                if item.kind == "sketch" {
                    var rail = try outline(id)
                    var settings = rail["p"] as? Params ?? [:]
                    settings["openGuide"] = p["openGuide"] ?? 0
                    rail["p"] = settings
                    rec["rail"] = rail
                } else {
                    rec["rail"] = try item.buildRecord(in: project)
                }
            }
            if let id = guides?.profile { rec["section"] = try outline(id) }
        }
    }

    mutating func editLinks(_ update: (inout GuideLinks) -> Void) {
        var next = guides ?? GuideLinks()
        update(&next)
        guides = next == GuideLinks() ? nil : next
    }

    mutating func addProfile(_ id: String) {
        var ids = guides?.sections ?? []
        guard ids.count < 64, !ids.contains(id) else { return }
        ids.append(id)
        editLinks { $0.sections = ids }
    }

    mutating func usePath(_ path: Feature?) {
        editLinks { $0.path = path?.id }
        if let path, path.id == target { target = ""; p["merge"] = 0 }
        if let path, path.kind == "helix" {
            let pitch = path.p["pitch"] ?? 6
            if (p["d"] ?? 5) >= pitch { p["d"] = pitch * 0.45 }
        }
    }
}

extension Studio {
    func prepareGuides(_ op: inout Feature) {
        switch op.kind {
        case "helix":
            op.name = nextName("螺旋线/涡状线")
            op.target = ""
            op.p.merge(["d":32, "pitch":6, "turns":4, "height":24, "startAngle":0, "helixMode":0]) { _, new in new }
            if let plane = selectedPlane { op.p["axis"] = Double(plane.rawValue) }
            if let sketch = selectedSketch, sketch.canDriveHelix {
                op.editLinks { $0.profile = sketch.id }
            }
        case "loft":
            if let sketch = selectedSketch, sketch.usableOutline != nil { op.addProfile(sketch.id) }
        case "sweep":
            if let item = activeFeature, !item.skip, item.canDrivePath {
                op.usePath(item)
            } else if let curve = doc.activeFeatures.last(where: { !$0.skip && ["curve", "helix"].contains($0.kind) }) {
                op.usePath(curve)
            }
        default: break
        }
    }

    // The feature tree and the list in the property manager share this selection.
    func selectGuide(_ feature: Feature) -> Bool {
        guard var op = draft, op.usesGuideEditor, !sketching, op.id != feature.id else { return false }
        guard op.earlier(in: doc).contains(where: { $0.id == feature.id }) else {
            notice("只能选择上游未被压缩的特征。"); return true
        }
        switch op.kind {
        case "helix" where feature.canDriveHelix:
            op.editLinks { $0.profile = feature.id }
        case "loft" where feature.usableOutline != nil:
            op.addProfile(feature.id)
        case "sweep" where feature.usableOutline != nil && op.guides?.path != nil && op.guides?.path != feature.id:
            op.editLinks { $0.profile = feature.id }
        case "sweep" where feature.canDrivePath:
            op.usePath(feature)
        default: return false
        }
        draft = op; manager = 1; show(feature.name)
        return true
    }
}

extension Project {
    static func spring() -> Project {
        let circle = Feature("sketch", "草图1", ["axis":0, "profile":1, "d":32], "", "diameter")
        var path = Feature("helix", "螺旋线/涡状线1", ["turns":5.5, "pitch":7, "startAngle":90], "", "coil")
        path.guides = GuideLinks(profile:circle.id)
        var coil = Feature("sweep", "扫描1", ["d":3.6, "solid":1], "", "wire")
        coil.guides = GuideLinks(path:path.id)
        coil.color = "A6AEB8"
        return Project(features:[circle,path,coil],revision:6)
    }
    static func nozzle() -> Project {
        var list = [Feature]()
        for (i, pair) in [(0.0,56.0), (16,52), (38,27), (57,20)].enumerated() {
            let key = "section-\(i)"
            let plane = Feature("reference", "基准面\(i+1)", ["axis":0, "distance":pair.0], "", "plane-\(i)")
            var circle = Feature("sketch", "草图\(i+1)", ["axis":0, "profile":1, "d":pair.1, "du":Double(i*i)], "", key)
            circle.planeID = plane.id
            list += [plane, circle]
        }
        var body = Feature("loft", "放样1", ["solid":1], "", "nozzle")
        body.guides = GuideLinks(sections:list.filter { $0.kind == "sketch" }.map(\.id))
        body.color = "8EA3B1"
        return Project(features:list+[body], revision:6)
    }
}

extension Feature {
    var helixSummary: String {
        let mode = Int(exactly:p["helixMode"] ?? 0) ?? 0
        let height = p["height"] ?? 24, pitch = p["pitch"] ?? 6
        let turns = mode == 2 && pitch > 0 ? height / pitch : (p["turns"] ?? 4)
        if mode == 4 { return "变螺距  " + fmt(guides?.stations?.last?.first ?? 0) + " 圈" }
        return fmt(turns) + " 圈   螺距 " + fmt(mode == 1 && turns > 0 ? height/turns : pitch)
    }
}
