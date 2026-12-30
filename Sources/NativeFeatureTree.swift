import SwiftUI

struct SWRebuildResult: Decodable {
  struct Solution: Decodable {
    let name: String
    let mates: [String]
    let shiftMM: [Double]
  }
  let solved: [Solution]
  let mirrored: [String]?
  struct GearCheck: Decodable { let owner,name:String }
  let gearChecks:[GearCheck]?
  let drive:SWDriveReport?
  static func message(_ data: Data, assembly: Bool) -> String {
    guard assembly else { return "已保存原生零件并回读特征尺寸" }
    guard let result = try? JSONDecoder().decode(Self.self, from: data) else {
      return "已另存原生装配"
    }
    let checks = result.solved.reduce(0) { $0 + $1.mates.count }
    let offsets = result.solved.map { sqrt($0.shiftMM.reduce(0) { $0 + $1*$1 }) }.filter { $0 > 1e-6 }
    let verified = result.gearChecks?.count ?? 0
    let gears = verified > 0 ? " · 已核对 \(verified) 对齿轮转角" : ""
    if let drive=result.drive { return "已保存零件并复算 \(checks) 条定位配合 · " + drive.message }
    if let paired = result.mirrored, !paired.isEmpty {
      return "已保存装配 · 同步更新 " + paired.joined(separator:"、") + " · 保留原配合位置" + gears
    }
    if checks == 0 { return "已保存装配 · 未移动实例，保留原配合记录" + gears }
    var text = "已保存装配 · 已复算 \(checks) 条关联配合"
    if let maximum = offsets.max() {
      text += " · 移动 \(offsets.count) 个实例，最大位移 " + String(format: "%.5g mm", maximum)
    }
    return text + gears
  }
}

struct SWFeatureList: View {
  @ObservedObject var model: NativeDocument
  let history: [SWFeatureRecord]
  var instance: Int? = nil
  @State private var faces:NativeFaceSet?
  @State private var pendingProfile: Project?
  @State private var showFolders = false
  @State private var folded = Set<Int>()
  @State private var query = ""

  private var fields: [NativeDepth.Field] {
    model.selectedDepth?.fields ?? []
  }
  private var title: String {
    if let i = instance, let file = model.display?.file, file.items.indices.contains(i) { return file.items[i].title }
    return model.source.lastPathComponent
  }
  private var key: String {
    if let i = instance, let file=model.display?.file, file.items.indices.contains(i) {
      return file.items[i].component ?? ""
    }
    return model.source.lastPathComponent.lowercased()
  }

  private var mirrors: [String] {
    guard instance != nil, let lineage=model.display?.file.lineage else { return [] }
    return lineage.compactMap { member, info in
      info.kind == "镜像派生件" && info.path == model.treePart?.path ? (member as NSString).deletingPathExtension : nil
    }.sorted()
  }

  private var selectable: Bool { !model.busy && !model.hasNativeEdits && model.changes.isEmpty }
  private var visible: [Int] {
    history.indices.filter { i in
      let row = history[i]
      if !showFolders && (row.type.contains("Folder") || row.type.contains("Cabinet")) { return false }
      return query.isEmpty || row.name.localizedCaseInsensitiveContains(query)
        || row.dimensions.contains(where: { $0.name.localizedCaseInsensitiveContains(query) })
    }
  }
  private func fieldValue(_ field: NativeDepth.Field) -> Binding<String> {
    let original = String(format: "%.8g", field.mm)
    return Binding(get: { model.treeInputs[field.key] ?? original }, set: { value in
      model.previewDisplay=nil
      if original == value { model.treeInputs.removeValue(forKey:field.key) }
      else { model.treeInputs[field.key] = value }
      model.problem = ""
    })
  }

  @ViewBuilder private func dimension(_ dim: SWFeatureRecord.Dimension, row: SWFeatureRecord) -> some View {
    if let field = fields.first(where: { item in
      guard item.configuration == nil || item.configuration == row.config else { return false }
      return (item.feature == row.number && item.name == dim.name) ||
        item.linked?.contains(where: { $0.feature == row.number && $0.name == dim.name }) == true
    }) {
      HStack(spacing: 6) {
        Text(dim.name).font(.callout).foregroundStyle(.secondary)
        Text(field.title).lineLimit(1)
        Spacer(minLength: 2)
        TextField("毫米", text: fieldValue(field)).textFieldStyle(.roundedBorder)
          .monospacedDigit().multilineTextAlignment(.trailing).frame(width: 78)
          .onSubmit{model.rebuildChanges()}
          .accessibilityLabel(row.name + " " + field.title + " " + dim.name)
          .disabled(!selectable)
          .foregroundStyle(model.treeInputs[field.key] == nil ? Color.primary : Color.accentColor)
        Text("mm").font(.caption).foregroundStyle(.secondary)
      }.padding(.leading, 28).padding(.vertical, 3)
      if let linked=field.linked, !linked.isEmpty, field.feature==row.number {
        let titles = linked.compactMap { ref in history.first(where: { $0.number == ref.feature })?.name }
        Label("同时调整" + titles.joined(separator:"、") + "的孔径，保持三孔相交。", systemImage:"link")
          .font(.caption).foregroundStyle(.secondary).padding(.leading,30).padding(.bottom,5)
          .fixedSize(horizontal:false,vertical:true)
      }
      if let center=field.coordinates {
        Text("中心 · "+center).font(.caption).monospacedDigit().foregroundStyle(.secondary)
          .padding(.leading,30).padding(.bottom,5)
      }
    } else {
      HStack {
        if dim.name == "D5", row.number == "71", fields.contains(where: { $0.key == "top" }),
           let a = fields.first(where: { $0.key == "top" }), let b = fields.first(where: { $0.key == "pitch" }) {
          let y = Double((model.treeInputs["top"] ?? "").replacingOccurrences(of:",",with:".")) ?? a.mm
          let spacing = Double((model.treeInputs["pitch"] ?? "").replacingOccurrences(of:",",with:".")) ?? b.mm
          Text("D5   下端边距").lineLimit(1)
          Spacer()
          Text(String(format: "%.6g mm", dim.value * 1000 + a.mm + b.mm - y - spacing))
          Image(systemName: "link").help("随上端边距和孔距联动")
        } else {
          Text(model.currentLabel(row,dim)).lineLimit(1).onTapGesture(count:2){model.editRecord(row)}
          Spacer()
          if dim.role == "driven" { Text("参考") }
        }
      }.monospacedDigit().font(.callout).foregroundStyle(.secondary)
        .padding(.leading, 30).frame(minHeight: 22)
    }
  }

  @ViewBuilder private func profileValues(_ row: SWFeatureRecord) -> some View {
    let local = fields.filter { $0.feature == row.number && ($0.configuration == nil || $0.configuration == row.config) }
    ForEach(local.filter { $0.measured == true }, id: \.key) { item in
      HStack(spacing: 6) {
        Text(item.title).lineLimit(1)
        Spacer(minLength: 2)
        TextField("毫米", text: fieldValue(item))
          .textFieldStyle(.roundedBorder).monospacedDigit().multilineTextAlignment(.trailing)
          .frame(width: 78).accessibilityLabel(row.name + " " + item.title)
          .disabled(!selectable)
          .foregroundStyle(model.treeInputs[item.key] == nil ? Color.primary : Color.accentColor)
        Text("mm").font(.caption).foregroundStyle(.secondary)
      }.padding(.leading, 28).padding(.vertical, 3)
    }
    if let note = local.compactMap(\.note).first {
      Text(note).font(.caption).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true).padding(.leading, 30).padding(.bottom, 5)
    }
  }

  @ViewBuilder private func feature(_ i: Int) -> some View {
    let row = history[i]
    let details = !row.dimensions.isEmpty || (row.curves ?? 0) > 0
    let expanded = !folded.contains(i)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Button{if !folded.insert(i).inserted{folded.remove(i)}}label:{
          Image(systemName:expanded ? "chevron.down":"chevron.right")
            .font(.system(size:9,weight:.semibold)).frame(width:13,height:21).contentShape(Rectangle())
        }.buttonStyle(.plain).opacity(details ? 1:0).disabled(!details)
        DeskGlyph(row.glyph,row.symbol,16)
        Text(row.name).lineLimit(1).truncationMode(.middle)
        Spacer()
        if row.state == "suppressed" { Text("已压缩").foregroundStyle(.secondary).font(.caption) }
        if fields.contains(where: { ($0.configuration == nil || $0.configuration == row.config) && $0.feature == row.number }) {
          Image(systemName: "pencil").foregroundStyle(teal)
        }
      }.frame(height:23).contentShape(Rectangle())
        .background(model.selectedRow?.number==row.number && model.selectedRow?.config==row.config ? selectionBlue:Color.clear)
        .overlay{NativeRowClick(key:row.name,select:{model.selectRecord(row)},edit:{model.editRecord(row)}).padding(.leading,20)}
        .contextMenu{
          Button(row.type=="moProfileFeature_c" ? "编辑草图":"编辑特征"){model.editRecord(row)}
          Button("快捷尺寸    D"){model.editRecord(row)}
        }
        .help(row.name+" · 双击编辑")
      if expanded && details {
        if let count = row.curves, count > 0 {
          let labels = row.texts ?? []
          Text("\(count - labels.count) 条曲线 · \(row.relations ?? 0) 个几何关系")
            .font(.caption).foregroundStyle(.secondary).padding(.leading, 33).padding(.bottom, 4)
          ForEach(labels, id: \.index) { label in
            Label(label.value, systemImage: "textformat")
              .font(.caption).lineLimit(2).padding(.leading, 33).padding(.bottom, 3)
              .help("原始草图文字 · ID " + String(label.index))
          }
          ForEach(row.splines ?? [], id: \.index) { curve in
            Label("\(curve.degree) 次样条 · \(curve.poles.count) 个控制点", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
              .font(.caption).padding(.leading, 33).padding(.bottom, 3)
          }
        }
        ForEach(row.dimensions.indices, id: \.self) { j in dimension(row.dimensions[j], row: row) }
        profileValues(row)
      }
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if instance != nil {
        Button {
          model.treeInstance = nil;model.isolated=nil;model.selectedRow=nil
          model.problem = ""
        } label: { Label("返回装配树",systemImage: "chevron.left") }
          .buttonStyle(.link).padding(.horizontal,12).padding(.bottom,7)
          .disabled(!model.treeInputs.isEmpty || model.busy || model.hasNativeEdits)
      }
      HStack(spacing: 6) {
        Image(systemName: "cube").foregroundStyle(teal)
        Text(title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(title)
        Spacer()
        Menu {
          Toggle("显示文件夹", isOn: $showFolders)
          Button("展开所有特征") { folded.removeAll() }
          Button("折叠所有特征") { folded = Set(history.indices) }
        } label: { Image(systemName:"ellipsis.circle") }
          .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      }.padding(.horizontal,12).padding(.bottom,8)
      if history.count > 24 {
        TextField("查找特征或尺寸",text:$query).textFieldStyle(.roundedBorder)
          .padding(.horizontal,12).padding(.bottom,8)
      }
      Divider()
      ScrollView {
        LazyVStack(alignment:.leading,spacing:0) {
          let indices = visible
          ForEach(indices,id:\.self) { i in
            if i == indices.first || (i > 0 && history[i-1].config != history[i].config) {
              Text(history[i].config).font(.caption).foregroundStyle(.secondary).padding(.vertical,6)
            }
            feature(i)
          }
        }.padding(.horizontal,12)
      }
      Divider()
      VStack(alignment:.leading, spacing:7) {
        if fields.isEmpty {
          if let info=model.display?.file.lineage?[key] {
            HStack {
              Text(info.kind).fontWeight(.semibold)
              Spacer()
              if info.kind == "导入实体" {
                Button("识别特征…") { model.recognize(key) {faces=$0} }
                  .buttonStyle(.borderedProminent).disabled(!selectable)
              }
            }
            Text(info.profiles || info.curves ? "检测到草图数据，当前无法完整解析。" : "已核对原文件的特征记录，未发现独立建模草图。")
              .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if let path=info.path, let source=info.source {
              Button {
                if instance != nil, let file=model.display?.file,
                   let target=file.items.firstIndex(where: { $0.part==path }),
                   let component=file.items[target].component, file.catalog?[component] != nil {
                  model.inspectTree(target)
                } else {
                  model.owner?.book?.open([URL(fileURLWithPath:path)])
                }
              } label: {
                Label("查看源件 · " + (source as NSString).deletingPathExtension,systemImage:"arrow.turn.up.left")
                  .lineLimit(1).truncationMode(.middle)
              }.buttonStyle(.link).disabled(!selectable).help(source)
            } else if let source=info.source {
              Text("未匹配源文件 " + source).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
            }
          } else if !history.contains(where: { ($0.curves ?? 0) > 0 }) {
            Text("未读到可驱动的原始草图。").foregroundStyle(.secondary)
          } else {
            Text("双击草图或特征检查可写入的驱动尺寸。").foregroundStyle(.secondary)
              .fixedSize(horizontal:false,vertical:true)
          }
          if model.hasNativeEdits {
            HStack{
              Button("还原"){model.resetParameters();model.clearEditingState()}
              Spacer()
              Button("保存"){model.saveCurrent()}
            }.disabled(model.busy)
          }
        } else {
          if fields.first?.key.hasPrefix("I") == true {
            HStack {
              Text(model.selectedDepth?.embedded == nil ? "导入实体" : "内嵌零件").fontWeight(.medium)
              Spacer()
              Button("识别特征…") { model.recognize(key){faces=$0} }
                .disabled(!model.treeInputs.isEmpty || !selectable)
            }
          }
          if model.selectedDepth?.embedded != nil {
            Button("单独另存内嵌件为 SLDPRT…"){model.saveTree(detach:true)}
              .buttonStyle(.link).disabled(!selectable)
              .help("单独保存当前几何和尺寸。保留装配中的原始引用。")
          }
          if !mirrors.isEmpty {
            Text("同步镜像件 · " + mirrors.joined(separator:"、")).font(.caption).foregroundStyle(teal)
              .lineLimit(2)
          }
          if instance != nil {
            let count = model.display?.file.items.filter { $0.component == key }.count ?? 0
            Text("修改影响 \(count) 个实例 · 保存时复算可识别的关联配合")
              .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
          }
          if !model.treeInputs.isEmpty {
            if instance != nil,let drive=model.drive {
              SWDriveOffset(text:$model.driveOffset,driver:drive.driver)
            }
            Text("尺寸待应用 · 保存时重建三维模型").font(.caption).foregroundStyle(teal)
          }
          HStack {
            Button("还原") { model.driveOffset="";model.treeInputs.removeAll();model.problem="";model.clearEditingState() }
            Spacer()
            Button(instance == nil ? "保存" : "求解并保存") { model.saveCurrent() }
              .buttonStyle(.borderedProminent)
          }.disabled(!selectable || model.treeInputs.isEmpty)
        }
      }.padding(12)
    }.font(.system(size:12.5))
      .sheet(item:$faces,onDismiss:{
        guard let project=pendingProfile else{return}
        pendingProfile=nil
        DispatchQueue.main.async { model.owner?.book?.openNativeProfile(model,title:title,project:project) }
      }) { set in
        NativeFacePanel(set:set,title:title) { face,extrude in
          do {pendingProfile=try face.project(extrude:extrude)}
          catch {model.problem=error.localizedDescription}
        }
      }
  }
}
