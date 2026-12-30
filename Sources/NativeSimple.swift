import Foundation

/// Standalone rebuild of a single verified extrusion. The source stays open
/// with its original attributes and history, independent of this new project.
struct NativeSimpleExtrusion: Decodable {
    let kind, sketch, boss: String
    let depth, volume: Double
    let width, height, x, y, diameter, bore: Double?

    func project() throws -> Project {
        var outline = Feature("sketch", sketch, ["axis":0])
        switch kind {
        case "box":
            guard let width, let height, let x, let y else { throw SWFailure("矩形尺寸不完整。") }
            outline.p = ["axis":0,"profile":0,"w":width,"h":height,"du":x,"dv":y]
        case "cylinder", "tube":
            guard let diameter, let bore else { throw SWFailure("圆形尺寸不完整。") }
            outline.p = ["axis":0,"profile":1,"d":diameter]
            if bore > 0 {
                outline.contours = [SketchContour(Feature("sketch", "", ["profile":1,"d":bore]))]
            }
        default: throw SWFailure("此轮廓无法重建为基本拉伸。")
        }
        var pad = Feature("pad", boss, ["depth":depth,"oneWay":1])
        pad.useSketch(outline)
        return Project(features:[outline,pad],revision:18,assembly:false)
    }
}

extension NativeDocument {
    var canRebuildExtrusion: Bool {
        guard kind == .part, let file=display?.file, file.items.count == 1, file.visible == 1,
              let rows=file.history else { return false }
        let active=rows.filter { $0.state == "active" }
        let sketches=active.filter { $0.type == "moProfileFeature_c" }
        return sketches.count == 1 && sketches[0].editableOutline
            && active.filter { $0.type == "moExtrusion_c" }.count == 1
    }

    func rebuildExtrusion() {
        guard canRebuildExtrusion, !busy, let file=display?.file,
              let owner, owner.unsaved == false else { return }
        let path = source.path
        busy=true
        problem=""
        status="正在核对原始草图、拉伸深度和实体重合体积…"
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result = Result { () -> NativeSimpleExtrusion in
                var output = Data()
                let data = try JSONSerialization.data(withJSONObject:[
                    "sourceSHA":file.sourceSHA256, "simpleExtrusion":true
                ])
                try NativeSWEngine.run(["recognize",path],request:data,report:{output=$0})
                return try JSONDecoder().decode(NativeSimpleExtrusion.self,from:output)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else {return}
                self.busy=false
                self.status=""
                guard owner.native === self, !owner.unsaved, owner.book?.current === owner else {return}
                do {
                    let spec = try result.get()
                    let model = try spec.project()
                    let title = self.source.deletingPathExtension().lastPathComponent
                    owner.book?.openNativeProfile(self, title:title, project:model, extrusion:spec)
                } catch { self.problem=error.localizedDescription }
            }
        }
    }
}
