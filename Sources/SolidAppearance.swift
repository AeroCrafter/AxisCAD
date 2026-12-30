import AppKit
import SceneKit
import SwiftUI
import simd

enum SWLook {
  static let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Application Support/StepRelay/Native/Textures")
  static func texture(_ name: String?) -> NSImage? {
    guard let name, ["carbonfiber.jpg", "pplastic2.jpg", "cast_fine.jpg"].contains(name) else {
      return nil
    }
    return NSImage(contentsOf: support.appendingPathComponent(name))
  }

  // Legacy meshes without face UVs use a local planar projection.
  @_optimize(speed)
  static func uv(_ data: Data, _ normals: [SIMD3<Float>]) -> SCNGeometrySource {
    var pairs = [SIMD2<Float>]()
    pairs.reserveCapacity(normals.count)
    data.withUnsafeBytes { buffer in
      let p = buffer.bindMemory(to: Float.self)
      for i in normals.indices {
        let n = simd_abs(normals[i])
        let x = p[3 * i]
        let y = p[3 * i + 1]
        let z = p[3 * i + 2]
        let uv: SIMD2<Float>
        if n.x > max(n.y, n.z) {
          uv = SIMD2(y, z)
        } else if n.y > n.z {
          uv = SIMD2(x, z)
        } else {
          uv = SIMD2(x, y)
        }
        pairs.append(uv / 32)
      }
    }
    return SCNGeometrySource(
      data: pairs.withUnsafeBytes { Data($0) }, semantic: .texcoord, vectorCount: normals.count,
      usesFloatComponents: true, componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0,
      dataStride: 8)
  }

  static func apply(_ paint: SCNMaterial, _ item: NativeSWFile.Item, _ image: NSImage?) {
    if let image {
      paint.diffuse.contents = image
      paint.diffuse.wrapS = .repeat
      paint.diffuse.wrapT = .repeat
    }
    if item.texture == "carbonfiber.jpg" {
      paint.diffuse.intensity = 0.36
      paint.shininess = 0.35
      paint.specular.contents = NSColor(white: 0.085, alpha: 1)
      if image == nil { paint.diffuse.contents = NSColor(white: 0.18, alpha: 1) }
    }
    if item.texture == "pplastic2.jpg" { paint.shininess = 0.42 }
    if item.appearance == "glossy rubber" {
      paint.diffuse.contents = NSColor(white: 0.12, alpha: 1)
    }
    if item.appearance == "polycarbonate" { paint.shininess = 0.6 }
    if item.appearance?.contains("polished") == true || item.texture == "cast_fine.jpg" {
      paint.shininess = 0.7
      paint.specular.contents = NSColor(white: 0.72, alpha: 1)
    }
    // Light transmission is a viewport aid. The saved preview retains the original rendering.
    if item.texture == "pplastic2.jpg" && item.appearance == nil {
      paint.transparency = 0.57
      paint.writesToDepthBuffer = false
      paint.transparencyMode = .dualLayer
    }
  }

  static func convert(_ part: URL, to output: URL) throws {
    let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: work) }
    let step = work.appendingPathComponent("part.step")
    try NativeSWEngine.run(["solid", part.path, step.path])
    var feature = Feature("import", part.deletingPathExtension().lastPathComponent)
    feature.asset = feature.id + ".step"
    var doc = Project(features: [feature], assets: [feature.asset: try Data(contentsOf: step)])
    let validation = AxisKernel().request(try doc.buildRequest(in: work))
    guard validation["error"] == nil, let bodies = validation["bodies"] as? [Dict], !bodies.isEmpty
    else {
      throw StatusError("AxisCAD 实体读回失败，未写入工程。")
    }
    doc.revision = doc.fileRevision
    try JSONEncoder().encode(doc).write(to: output, options: .withoutOverwriting)
  }
}

struct SWRecords: View {
  let file: NativeSWFile
  let assembly: Bool
  @ObservedObject var model:NativeDocument
  let labels = [
    "coincident": "重合", "concentric": "同心", "parallel": "平行", "perpendicular": "垂直",
    "tangent": "相切", "distance": "距离", "angle": "角度", "sketch": "草图", "lock": "锁定",
    "width": "宽度", "symmetric": "对称", "gear": "齿轮",
  ]
  var body: some View {
    let rows = file.records ?? []
    VStack(alignment: .leading, spacing: 6) {
      if rows.isEmpty {
        Text("没有读到可识别的记录。").foregroundStyle(.secondary).padding()
        Spacer()
      } else {
        Text(assembly ? "原装配配合 · \(rows.count)" : "原文件特征与尺寸").font(.headline).padding(
          .horizontal, 14)
        Text(assembly ? "双击配合编辑，按 J 打开配合" : "点选草图，检查可编辑的原生尺寸").font(.caption).foregroundStyle(.secondary)
          .padding(.horizontal, 14)
        TextField(assembly ? "查找配合或零部件":"查找草图或特征",text:$model.mateFilter)
          .textFieldStyle(.roundedBorder).padding(.horizontal,10)
        let visible=rows.indices.filter{i in model.mateFilter.isEmpty || rows[i].contains{$0.localizedCaseInsensitiveContains(model.mateFilter)}}
        List(visible, id: \.self) { i in
          let r = rows[i]
          if r.count >= 3 {
            VStack(alignment: .leading, spacing: 4) {
              HStack {
                DeskGlyph(assembly ? "mate":"sketch",assembly ? "link":"pencil.and.ruler",16)
                Text(r[0]).lineLimit(1).fontWeight(.medium)
                Spacer()
                Text(labels[r[1]] ?? r[1]).foregroundStyle(.secondary)
              }
              if r[2] != "active" { Text(r[2] == "suppressed" ? "已压缩" : r[2]).monospacedDigit() }
              ForEach(Array(r.dropFirst(3).enumerated()), id: \.offset) { _, part in
                Text(part.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lineLimit(1)
                  .font(.caption).foregroundStyle(.secondary).help(part)
              }
            }.padding(.vertical, 3).contentShape(Rectangle())
              .background(model.selectedMate==r[0] ? selectionBlue:Color.clear)
              .overlay{
                NativeRowClick(key:r[0],select:{model.selectedMate=r[0];model.selectedRow=nil},edit:{
                  if assembly{model.editMate(r[0],type:r[1])}else{model.editPickedDimension(sketchOnly:true)}
                })
              }
              .contextMenu{
                Button(assembly ? "编辑配合":"编辑草图"){
                  if assembly{model.editMate(r[0],type:r[1])}else{model.editPickedDimension(sketchOnly:true)}
                }
              }
          }
        }.listStyle(.sidebar)
      }
    }
  }
}
