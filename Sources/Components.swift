import AppKit
import CryptoKit
import SceneKit
import UniformTypeIdentifiers

extension Project {
    static func readProject(_ file: URL) throws -> Project {
        let project = try JSONDecoder().decode(Project.self,from:Data(contentsOf:file))
        guard (1...24).contains(project.revision),project.properties?.valid != false,Set(project.features.map(\.id)).count==project.features.count else {
            throw StatusError("项目版本或特征 ID 无效。")
        }
        return project
    }
    mutating func buildRequest(in temp:URL,referenceKernel:AxisKernel?=nil)throws -> Dict {
        guard properties?.valid != false else{throw StatusError("无效的文档属性。")}
        guard material?.valid != false,bodyMaterials?.values.contains(where:{!$0.valid}) != true else{
            throw StatusError("材质名称或密度无效。")
        }
        try applyEquations()
        if rollbackBefore != nil {return try historyRequest(in:temp,referenceKernel:referenceKernel)}
        var records=[Dict]()
        var geometry=referenceKernel
        for i in features.indices {
            if !features[i].skip {
                let f=features[i]
                guard f.finish?.valid != false else{throw StatusError("外观参数无效。")}
                if f.kind=="strip"{
                    guard f.points.allSatisfy({$0.count==3}), (f.openings ?? []).allSatisfy({$0.count==5 && $0.allSatisfy({$0.isFinite && abs($0)<1e6})}) else{throw StatusError("无效的折弯或孔槽表")}
                }
                guard f.points.allSatisfy({$0.count>=2 && $0.allSatisfy({$0.isFinite && abs($0)<1e6})}),
                      f.p.values.allSatisfy({$0.isFinite && abs($0)<1e6}),
                      f.basis.isEmpty || f.basis.count==9 else {throw StatusError("模型含缺失或不合理的参数")}
                if f.convertInner != nil{
                    let engine=geometry ?? AxisKernel()
                    geometry=engine
                    try features[i].refreshBoundary(in:engine,prefix:records)
                }
                try resolveSketch(at:i)
            }
            let op=features[i]
            var path=""
            if op.kind=="import" {
                guard let data=assets[op.asset],UUID(uuidString:op.id) != nil,["step","stp","igs","iges","brep"].contains(op.asset.components(separatedBy:".").last ?? "") else {throw StatusError("项目内缺少导入数据或文件格式无效。")}
                let file=temp.appendingPathComponent(op.id+"-"+SHA256.hash(data:data).prefix(16).map{String(format:"%02x",$0)}.joined()+"."+(op.asset.components(separatedBy:".").last ?? "step"))
                if !FileManager.default.fileExists(atPath:file.path){try data.write(to:file,options:.atomic)}
                path=file.path
            }
            records.append(try op.buildRecord(in:self,file:path))
        }
        return ["action":"build","features":records,"fixed":fixed ?? [:],"trackSelections":true]
    }
    // Rebuild in an independent kernel. A missing reference or invalid source cannot
    // replace the active assembly. Embed only the active configuration's visible bodies.
    static func snapshot(_ file:URL,in temp:URL,design:((Data)->Void)?=nil)throws->Data {
        var source:Project
        if NativeSWEngine.formats.contains(file.pathExtension.lowercased()) {
            source=try MacSolidWorks.restore(file)
        } else {
            source=try readProject(file)
        }
        let folder=temp.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        defer{try? FileManager.default.removeItem(at:folder)}
        let kernel=AxisKernel()
        let result=kernel.request(try source.buildRequest(in:folder))
        if let why=result["error"] as? String {throw StatusError(why)}
        let sketches=Set(source.activeFeatures.filter{$0.kind=="sketch" || $0.kind=="reference" || $0.kind=="helix"}.map(\.id))
        let ids=(result["bodies"] as? [Dict] ?? []).compactMap{$0["key"] as? String}
            .filter{!source.hidden.contains($0) && !sketches.contains($0)}
        guard !ids.isEmpty else{throw StatusError("插入的工程没有可见零件。")}
        let brep=folder.appendingPathComponent("shape.brep")
        let exported=kernel.request(["action":"export","format":"brep","keys":ids,"file":brep.path])
        if let why=exported["error"] as? String {throw StatusError(why)}
        let shape=try Data(contentsOf:brep)
        if ids.count==1,source.assembly != true,let design {
            let recipe=try source.nativeDesign(keys:ids,complete:source.hidden.isEmpty,kernel:kernel)
            design(try JSONSerialization.data(withJSONObject:recipe,options:[.sortedKeys]))
        }
        return shape
    }
}

extension Studio {
    static let formats=["step","stp","brep","igs","iges","axis"]
    func isFixed(_ id:String)->Bool {doc.fixed?[id] != nil}

    func insertComponents(_ files:[URL]){
        guard modeling,!busy,!hasCommand,!files.isEmpty else{return}
        let initial=doc
        let groundFirst=parts.isEmpty
        busy=true;show("正在读取 \(files.count) 个零部件…")
        queue.async { [self] in
            do {
                var next=initial
                next.assembly=true
                for (index,file) in files.enumerated() {
                    let ext=file.pathExtension.lowercased()
                    let native=NativeSWEngine.formats.contains(ext)
                    guard native || Self.formats.contains(ext) else{throw StatusError("请选择 SLDPRT、SLDASM、STEP、IGES、BREP 或 AxisCAD 工程。")}
                    var part=Feature("import",file.deletingPathExtension().lastPathComponent,["component":1])
                    let kind:String, data:Data
                    if native || ext=="axis" {
                        do {
                            data=try Project.snapshot(file,in:temp){part.componentDesign=$0}
                            kind="brep"
                        } catch {
                            // Legacy models without embedded history still use the paired STEP.
                            guard native else{throw error}
                            guard let exchange=NativeDocument.exchangeFile(file) else{
                                throw StatusError("无法插入 "+file.lastPathComponent+"。"+error.localizedDescription+" 可打开原件查看，或提供同名 STEP。")
                            }
                            data=try Data(contentsOf:exchange)
                            kind=exchange.pathExtension.lowercased()
                        }
                    }else{
                        data=try Data(contentsOf:file)
                        kind=ext
                    }
                    part.asset=part.id+"."+kind
                    next.assets[part.asset]=data
                    if groundFirst && index==0 { next.fixed=[part.id:[]] }
                    next.insertFeature(part)
                }
                let updated=next
                DispatchQueue.main.async {
                    self.busy=false
                    self.rebuild(updated,fit:true){
                        self.tab=3;self.manager=0
                        if self.url==nil && self.name=="零件1"{self.name="装配体1"}
                        if let id=updated.activeFeatures.last?.id{self.select(Pick(id:id))}
                        self.show("已插入 \(files.count) 个零部件"+(groundFirst ? " · 首件已固定":"")+" · G 移动，J 配合")
                    }
                }
            } catch {
                DispatchQueue.main.async{self.busy=false;self.notice(error.localizedDescription)}
            }
        }
    }

    func toggleFixed(_ id:String) {
        guard !busy,!hasCommand,parts.contains(where:{$0.id==id}) else{return}
        var next=doc
        next.assembly=true
        var locked=next.fixed ?? [:]
        let pin=locked[id]==nil
        if pin {locked[id]=placements[id] ?? []}
        else {locked.removeValue(forKey:id)}
        next.fixed=locked
        rebuild(next){
            self.tab=3;self.select(Pick(id:id))
            self.show(pin ? "已固定当前位置":"零部件已浮动 · 现有配合仍生效")
        }
    }
    func duplicateComponent(_ id:String) {
        guard !busy,!hasCommand,let piece=parts.first(where:{$0.id==id}) else{return}
        let offset=piece.hi[0]-piece.lo[0]+5
        var op=Feature("move",piece.name+" 副本",["copy":1,"x":offset,"y":0,"z":0,"rx":0,"ry":0,"rz":0],id)
        op.color=piece.color
        exploded=0;tab=3;draft=op;manager=1;treeVisible=true
        show("调整副本的偏移和旋转，按 Enter 确认。")
    }
}

extension OrbitView {
    static func moveTransform(_ piece:Piece,_ p:Params) -> simd_float4x4 {
        let low=piece.lo, high=piece.hi
        let center=SIMD3<Float>(zip(low,high).map {Float(($0+$1)*0.5)})
        let offset=SIMD3<Float>(["x","y","z"].map{Float(p[$0] ?? 0)})
        let axes:[SIMD3<Float>]=[[1,0,0],[0,1,0],[0,0,1]]
        var rotation=simd_quatf(real:1,imag:.zero)
        for (key,axis) in zip(["rx","ry","rz"],axes) {
            rotation=simd_quatf(angle:Float(p[key] ?? 0)*(.pi/180),axis:axis)*rotation
        }
        var transform=simd_float4x4(rotation)
        transform.columns.3=SIMD4(center+offset-rotation.act(center),1)
        return transform
    }
}

extension Studio {
    // Exclude separated bounding boxes before asking OCCT for exact common solids.
    func checkInterference() {
        if focus != nil && second != nil { measurePair(true);return }
        let bodies=showing.filter{($0.surf["solids"] as? Int ?? 0)>0}.sorted{$0.lo[0]<$1.lo[0]}
        guard bodies.count>=2 else{notice("请至少显示两个实体零部件。");return}
        busy=true;show("正在检查 \(bodies.count) 个可见零部件…")
        queue.async { [self] in
            var hits=[Dict]()
            for i in bodies.indices {
                let a=bodies[i]
                for b in bodies.dropFirst(i+1) {
                    if b.lo[0]>=a.hi[0]{break}
                    if (1...2).contains(where:{b.lo[$0]>=a.hi[$0] || b.hi[$0]<=a.lo[$0]}) {continue}
                    let r=kernel.request(["action":"collision","id":a.id,"other":b.id])
                    guard let volume=r["volume"] as? Double else {
                        let message=r["error"] as? String ?? "干涉计算失败"
                        DispatchQueue.main.async {self.busy=false;self.notice(message)}
                        return
                    }
                    if volume>1e-6 {
                        hits.append(["a":a.id,"b":b.id,"first":a.name,"second":b.name,"volume":volume])
                    }
                }
            }
            let results=hits
            DispatchQueue.main.async {
                self.busy=false
                self.panelData=["pairs":results,"count":bodies.count]
                self.panel="interference"
                self.show("已检查 \(bodies.count) 个零部件，共 \(results.count) 对干涉")
            }
        }
    }
}

import SwiftUI
struct InterferencePanel:View {
    @ObservedObject var s:Studio
    var body:some View {
        let pairs=s.panelData["pairs"] as? [Dict] ?? []
        VStack(alignment:.leading,spacing:14) {
            HStack{
                Text("干涉检查").font(.headline)
                Spacer()
                Button("完成"){s.panel=""}.keyboardShortcut(.defaultAction)
            }
            Text(s.status).foregroundStyle(.secondary)
            if pairs.isEmpty {
                Label("未检出正体积干涉",systemImage:"checkmark.circle").foregroundStyle(.green)
            } else {
                List(pairs.indices,id:\.self){i in
                    let pair=pairs[i]
                    HStack{
                        Text(pair["first"] as? String ?? "").lineLimit(1)
                        Image(systemName:"arrow.left.and.right").foregroundStyle(.secondary)
                        Text(pair["second"] as? String ?? "").lineLimit(1)
                        Spacer()
                        Text(fmt(pair["volume"] as? Double ?? 0,5)+" mm³").monospacedDigit()
                        Button("定位"){
                            guard let a=pair["a"] as? String,let b=pair["b"] as? String else{return}
                            s.panel="";s.exploded=0;s.select(Pick(id:a));s.second=Pick(id:b);s.orient(5)
                        }
                    }
                }.frame(height:min(260,CGFloat(pairs.count)*34+20))
            }
            Text("只检查可见实体。相切、共面接触不计入干涉。").font(.caption).foregroundStyle(.secondary)
        }.padding(20).frame(width:490)
    }
}
