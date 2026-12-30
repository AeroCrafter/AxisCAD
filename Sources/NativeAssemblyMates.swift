import SwiftUI

struct SWFeatureSource: Decodable {
  let kind: String
  let profiles, curves: Bool
  let source, path: String?
}

struct SWMateSummary: Decodable {
  let documents, verified, offset, unsupported, suppressed, folders, inactive, ratio: Int
  var attention: Int { offset + unsupported + ratio }
}

struct SWAssemblyMates: View {
  @ObservedObject var model: NativeDocument
  let file: NativeSWFile
  let summary: SWMateSummary
  let rows: [[String]]
  @State private var scope = 0
  @State private var query = ""
  @State private var selected = ""

  private static let kind = [
    "coincident":"重合", "concentric":"同心", "parallel":"平行", "perpendicular":"垂直",
    "distance":"距离", "angle":"角度", "width":"宽度", "gear":"齿轮", "path":"路径",
    "slot":"槽口", "unknown":"未识别"
  ]

  private var visible: [Int] {
    rows.indices.filter { i in
      let row=rows[i]
      guard row.count >= 4 else { return false }
      if !selected.isEmpty && row[0] != selected { return false }
      if scope == 1 && !["offset","unsupported","ratio"].contains(row[3]) { return false }
      if scope == 2 && !["inactive","suppressed"].contains(row[3]) { return false }
      return query.isEmpty || row.contains(where: { $0.localizedCaseInsensitiveContains(query) })
        || (Self.kind[row[2]] ?? "").localizedCaseInsensitiveContains(query)
    }
  }

  @ViewBuilder private func row(_ value: [String], _ i:Int) -> some View {
    let owner=value[0], name=value[1], type=value[2], state=value[3]
    let muted = state=="suppressed" || state=="inactive"
    let local=owner == model.source.lastPathComponent
    let subassembly=file.structure?.compactMap(\.path).first { URL(fileURLWithPath:$0).lastPathComponent==owner }
    VStack(alignment:.leading,spacing:4) {
      HStack {
        Image(systemName: state=="verified" ? "checkmark.circle" :
          (muted ? "minus.circle" : "exclamationmark.triangle"))
          .foregroundStyle(state=="verified" ? teal : (muted ? Color.secondary : .orange))
        Text(name).fontWeight(.medium)
        Spacer()
        Text(Self.kind[type] ?? type).foregroundStyle(.secondary)
      }
      if !local, let path=subassembly {
        Button { model.owner?.book?.open([URL(fileURLWithPath:path)]) } label: {
          Label((owner as NSString).deletingPathExtension, systemImage:"arrow.up.right.square")
        }.buttonStyle(.link).font(.callout)
      } else {
        Text((owner as NSString).deletingPathExtension).font(.callout).foregroundStyle(.secondary)
      }
      ForEach(Array(value.dropFirst(4).enumerated()), id:\.offset) { _, component in
        Text(component).lineLimit(1).truncationMode(.middle).help(component).font(.caption)
      }
      if let notes=file.mateDetails, notes.indices.contains(i), !notes[i].isEmpty {
        Text(notes[i]).font(.caption).foregroundStyle(.secondary)
      } else if state != "verified" {
        Text(state=="offset" ? "保存的配合几何与定位条件不符" :
          (state=="suppressed" ? "已压缩" : "暂无法验证此配合"))
          .font(.caption).foregroundStyle(.secondary)
      }
      if file.drives == nil,let gear=file.gearPairs?[String(i)],gear.count==3, gear[1]>0 {
        SWGearTrial(teeth:gear)
      }
    }.padding(.vertical,4).contentShape(Rectangle())
      .background(model.selectedMate==name ? selectionBlue:.clear)
      .overlay(alignment:.top){
        NativeRowClick(key:name,select:{model.selectedMate=name;model.selectedRow=nil},edit:{
          if let path=subassembly,!local && type != "gear" {model.owner?.book?.open([URL(fileURLWithPath:path)])}
          else{model.editMate(name,type:type,ownerName:owner)}
        }).frame(height:20)
      }
      .contextMenu{Button("编辑配合"){model.editMate(name,type:type,ownerName:owner)}}
  }

  var body: some View {
    let indices=visible
    VStack(alignment:.leading, spacing:8) {
      VStack(alignment:.leading, spacing:6) {
        HStack {
          Text("装配配合").fontWeight(.semibold)
          Spacer()
          Text("\(rows.count) 条").foregroundStyle(.secondary)
        }
        Text("\(summary.documents) 个装配文件 · \(summary.verified) 条位置核对通过")
          .font(.caption).foregroundStyle(.secondary)
        if let drive=file.drives?.first {
          DisclosureGroup("齿轮传动",isExpanded:Binding(get:{model.driveOpen},set:{flag in
            model.driveOpen=flag
            model.showDriveGroup(flag ? 0 : -1)
          })) {
            SWDriveControls(model:model,preview:model.drivePreview,drive:drive)
              .padding(.vertical,6)
          }.disabled(!model.changes.isEmpty || !model.parameterInputs.isEmpty || model.busy)
        }
        Picker("装配范围",selection:$selected) {
          Text("全部装配").tag("")
          ForEach(Array(Set(rows.compactMap(\.first))).sorted(),id:\.self) { file in
            Text((file as NSString).deletingPathExtension).tag(file)
          }
        }.labelsHidden()
        Picker("配合状态",selection:$scope) {
          Text("全部").tag(0)
          Text("传动及待核对 \(summary.attention)").tag(1)
          Text("停用 \(summary.suppressed+summary.inactive)").tag(2)
        }.pickerStyle(.segmented).labelsHidden()
        if scope==2 {
          Text("配合压缩 \(summary.suppressed) · 参与件压缩 \(summary.inactive)").font(.caption).foregroundStyle(.secondary)
        }
        TextField("搜索配合、类型或零件",text:$query).textFieldStyle(.roundedBorder)
      }.padding(.horizontal,12)
      Divider()
      if indices.isEmpty {
        Text("没有匹配的配合").foregroundStyle(.secondary).padding()
        Spacer()
      } else {
        ScrollView {
          LazyVStack(alignment:.leading,spacing:4) {
            ForEach(indices,id:\.self) { i in
              row(rows[i],i)
              Divider()
            }
          }.padding(.horizontal,12)
        }
      }
    }.font(.system(size:12.5))
  }
}


private struct SWGearTrial: View {
  let teeth:[Int]
  @State private var driver="360"

  var body:some View {
    VStack(alignment:.leading,spacing:4) {
      Text("固定轴转角试算").fontWeight(.medium)
      HStack(spacing:4) {
        Text("第一件")
        TextField("角度",text:$driver).frame(width:59).textFieldStyle(.roundedBorder)
        Text("° →")
        if let d=Double(driver), d.isFinite, abs(d)<1e8 {
          Text(String(format:"%.7g°",d*Double(teeth[0]*teeth[2])/Double(teeth[1])))
            .monospacedDigit().foregroundStyle(teal)
        }
      }
      Text("按齿形和原配合比计算第二件的相对转角。试算不转动装配。")
        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }.font(.caption)
  }
}
