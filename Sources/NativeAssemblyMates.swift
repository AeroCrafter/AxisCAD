import SwiftUI

struct SWFeatureSource: Decodable {
  let kind: String
  let profiles, curves: Bool
  let source, path: String?
}

struct SWMateSummary: Decodable {
  let documents, verified, offset, unsupported, suppressed, folders: Int
  var attention: Int { offset + unsupported }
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
      if scope == 1 && !["offset","unsupported"].contains(row[3]) { return false }
      if scope == 2 && row[3] != "suppressed" { return false }
      return query.isEmpty || row.contains(where: { $0.localizedCaseInsensitiveContains(query) })
        || (Self.kind[row[2]] ?? "").localizedCaseInsensitiveContains(query)
    }
  }

  @ViewBuilder private func row(_ value: [String]) -> some View {
    let owner=value[0], name=value[1], type=value[2], state=value[3]
    let local=owner == model.source.lastPathComponent
    let subassembly=file.structure?.compactMap(\.path).first { URL(fileURLWithPath:$0).lastPathComponent==owner }
    VStack(alignment:.leading,spacing:4) {
      HStack {
        Image(systemName: state=="verified" ? "checkmark.circle" :
          (state=="suppressed" ? "minus.circle" : "exclamationmark.triangle"))
          .foregroundStyle(state=="verified" ? teal : (state=="suppressed" ? Color.secondary : .orange))
        if local && ["concentric","coincident"].contains(type) && state=="verified" {
          Button(name) { model.selectParameter(name) }.buttonStyle(.link)
        } else {
          Text(name).fontWeight(.medium)
        }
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
      if state != "verified" {
        Text(state=="offset" ? "保存的配合几何与定位条件不符" :
          (state=="suppressed" ? "已压缩" : "暂无法验证此配合"))
          .font(.caption).foregroundStyle(.secondary)
      }
    }.padding(.vertical,4)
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
        Picker("装配范围",selection:$selected) {
          Text("全部装配").tag("")
          ForEach(Array(Set(rows.compactMap(\.first))).sorted(),id:\.self) { file in
            Text((file as NSString).deletingPathExtension).tag(file)
          }
        }.labelsHidden()
        Picker("配合状态",selection:$scope) {
          Text("全部").tag(0)
          Text("待核对 \(summary.attention)").tag(1)
          Text("压缩 \(summary.suppressed)").tag(2)
        }.pickerStyle(.segmented).labelsHidden()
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
              row(rows[i])
              Divider()
            }
          }.padding(.horizontal,12)
        }
      }
    }.font(.system(size:12.5))
  }
}
