import SwiftUI

struct NativeProfile: Decodable {
  let number, body, loops, skipped: Int
  let area: Double
  let basis: [Double]
  let edges: [[Double]]
  let diameters: [Double]
  let depth: Double?

  static func geometry(_ segments: [[Double]], guides: [Bool] = []) throws -> SketchNetwork {
    guard !segments.isEmpty, segments.count <= 4096, guides.isEmpty || guides.count == segments.count else {
      throw SWFailure("草图没有可读取的轮廓或曲线过多。")
    }
    var network = SketchNetwork()
    for (i,row) in segments.enumerated() {
      guard [4,7].contains(row.count), row.allSatisfy({ $0.isFinite && abs($0) < 1e6 }) else {
        throw SWFailure("草图线段格式无效。")
      }
      let center: UV? = row.count == 7 ? UV(row[4],row[5]) : nil
      var curve = PlanarCurve(a: UV(row[0],row[1]), b: UV(row[2],row[3]), center:center,
                              clockwise: row.count == 7 && row[6] != 0)
      // Only the seam of a complete circle is arbitrary. The solver constrains it horizontally.
      if curve.isCircle, let center {
        curve.a = center + UV(curve.radius,0)
        curve.b = curve.a
      }
      network.append(curve,guide:!guides.isEmpty && guides[i])
    }
    try network.validate()
    return network
  }

  static func sketch(_ segments: [[Double]], _ guides:[Bool], _ basis:[Double], _ name:String) throws -> Feature {
    guard basis.count == 9, basis.allSatisfy({ $0.isFinite && abs($0) < 1e6 }) else {
      throw SWFailure("原草图基准面无法验证。")
    }
    var f = Feature("sketch",name)
    f.basis = basis
    let network = try geometry(segments,guides:guides)
    if network.nodes.count > 120 && guides.isEmpty {
      // Keep independent circles as editable sibling contours on the same support plane.
      var independent = [[Double]]()
      var main = [[Double]]()
      for row in segments {
        if row.count == 7 && row[0] == row[2] && row[1] == row[3] { independent.append(row) }
        else { main.append(row) }
      }
      if main.isEmpty { main.append(independent.removeFirst()) }
      f.adopt(try geometry(main))
      f.contours = try independent.map { SketchContour(try sketch([$0],[],basis,name)) }
    } else {
      f.adopt(network)
    }
    return f
  }

  func project(extrude:Bool) throws -> Project {
    let f = try Self.sketch(edges,[],basis,"识别草图 · 面 \(number)")
    var result=Project(features:[f],revision:2,assembly:false)
    if extrude, let d=depth, abs(d)>1e-6 && skipped==0 {
      _=try f.net?.paths(allowOpen:false)
      var pad=Feature("pad","识别拉伸",["depth":d,"oneWay":1])
      pad.useSketch(f)
      result.features.append(pad)
    }
    return result
  }
}

struct NativeFaceSet: Decodable, Identifiable {
  var id: Int { found }
  let bodies,found:Int
  let profiles:[NativeProfile]
}

extension SWFeatureRecord {
  var editableOutline:Bool {
    guard let segments, let guides, let plane, plane.count==3,
          segments.count==curves, !segments.isEmpty, guides.contains(false), partial != true else { return false }
    return state != "suppressed" && plane.allSatisfy({$0.count==3})
  }
  func sketchCopy() throws -> Project {
    guard editableOutline, let plane, let segments, let guides else { throw SWFailure("该轮廓没有完整的草图几何。") }
    let basis = plane[0].map{$0*1000} + plane[1] + plane[2]
    let sketch=try NativeProfile.sketch(segments,guides,basis,name)
    return Project(features:[sketch],revision:2,assembly:false)
  }
}

extension NativeDocument {
  func recognize(_ key:String, completion:@escaping (NativeFaceSet)->Void) {
    guard !busy, let file=display?.file, treeInputs.isEmpty else {return}
    let path=source.path
    busy=true
    status="正在读取实体的平面、直线与圆弧…"
    problem=""
    DispatchQueue.global(qos:.userInitiated).async { [weak self] in
      let result = Result { () -> NativeFaceSet in
        var output=Data()
        let data=try JSONSerialization.data(withJSONObject:["component":key,"sourceSHA":file.sourceSHA256])
        try NativeSWEngine.run(["recognize",path],request:data,report:{output=$0})
        let set=try JSONDecoder().decode(NativeFaceSet.self,from:output)
        guard !set.profiles.isEmpty else {throw SWFailure("未找到可用轮廓。")}
        return set
      }
      DispatchQueue.main.async {
        guard let self else {return}
        self.busy=false
        self.status=""
        switch result {
        case .success(let faces):completion(faces)
        case .failure(let error):self.problem=error.localizedDescription
        }
      }
    }
  }
}

struct NativeFacePanel: View {
  let set:NativeFaceSet
  let title:String
  let open:(NativeProfile,Bool)->Void
  @Environment(\.dismiss) var dismiss
  @State private var index=0
  @State private var wantBody=true
  private var profile:NativeProfile {self.set.profiles[index]}
  private var extrude:Bool {wantBody && profile.depth != nil && profile.skipped==0}

  private func preview(_ profile:NativeProfile) -> some View {
    Canvas { ctx,size in
      guard let graph=try? NativeProfile.geometry(profile.edges) else{return}
      var path=Path()
      for e in graph.edges {
        let curve=graph.curve(e)
        path.move(to:curve.a.cg)
        if curve.center != nil {
          let count=max(8,Int(ceil(abs(curve.sweep)*18)))
          for i in 1...count {path.addLine(to:curve.at(Double(i)/Double(count)).cg)}
        } else {path.addLine(to:curve.b.cg)}
      }
      let b=path.boundingRect
      guard b.width>0 && b.height>0 else{return}
      let scale=min((size.width-50)/b.width,(size.height-50)/b.height)
      let t=CGAffineTransform(translationX:size.width/2,y:size.height/2)
        .scaledBy(x:scale,y:-scale).translatedBy(x:-b.midX,y:-b.midY)
      let drawing=path.applying(t)
      ctx.stroke(drawing,with:.color(teal),lineWidth:1.6)
    }.background(.quaternary.opacity(0.55)).clipShape(RoundedRectangle(cornerRadius:6))
  }

  var body: some View {
    VStack(alignment:.leading,spacing:12) {
      Text("识别特征").font(.title2.bold())
      Text(title).lineLimit(1).truncationMode(.middle)
      HStack(alignment:.top,spacing:16) {
        VStack(alignment:.leading) {
          Text("\(set.bodies) 个实体 · \(set.found) 个候选面").fontWeight(.medium)
          Text("按轮廓完整度和面积列出前 \(set.profiles.count) 个").font(.caption).foregroundStyle(.secondary)
          List(set.profiles.indices,id:\.self,selection:$index) { i in
            let face=set.profiles[i]
            HStack {
              Image(systemName:face.depth == nil ? "pencil.and.ruler":"cube")
              Text("实体 \(face.body) · 面 \(face.number)")
              Spacer()
              Text("\(face.loops) 环").foregroundStyle(.secondary)
            }.tag(i)
          }.border(Color.secondary.opacity(0.25))
        }.frame(width:230)
        VStack(alignment:.leading,spacing:9) {
          preview(profile).frame(height:265)
          Text("\(profile.loops) 个闭合轮廓 · \(profile.edges.count) 条曲线")
          if profile.skipped>0 {
            Text("仅提取完整轮廓，另有 \(profile.skipped) 个轮廓未识别。").foregroundStyle(.orange)
          }
          if let d=profile.depth {
            Toggle("同时生成拉伸 · \(String(format:"%.6g",abs(d))) mm",isOn:$wantBody)
          } else if !profile.diameters.isEmpty {
            Text("圆直径 " + profile.diameters.prefix(5).map {String(format:"%.5g",$0)}.joined(separator:"、") + " mm")
              .lineLimit(1).foregroundStyle(.secondary)
          }
        }.frame(width:390)
      }.frame(height:362)
      Text("在新标签编辑识别出的轮廓。原导入件和装配引用保持不变。").foregroundStyle(.secondary)
      HStack {
        Spacer()
        Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
        Button(extrude ? "重建拉伸" : "编辑草图") {
          let chosen=profile, body=extrude
          dismiss()
          open(chosen,body)
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(22).frame(width:685)
  }
}
