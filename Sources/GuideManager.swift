import SwiftUI

struct GuideManager: View {
    @ObservedObject var s: Studio
    @Binding var f: Feature

    private var sources: [Feature] { f.earlier(in: s.doc) }
    private var profiles: [Feature] { sources.filter { $0.usableOutline != nil } }
    private func number(_ key:String, _ value:Double) -> Binding<Double> {
        Binding(get:{ f.p[key] ?? value }, set:{ f.p[key] = $0 })
    }
    private func flag(_ key:String, _ label:String, initial:Bool = false) -> some View {
        Toggle(label, isOn:Binding(get:{ (f.p[key] ?? (initial ? 1 : 0)) == 1 },
                                   set:{ f.p[key] = $0 ? 1 : 0 })).toggleStyle(.checkbox)
    }
    private func choose(_ value:String?, _ label:String, _ items:[Feature], _ pick:@escaping (Feature?) -> Void) -> some View {
        Picker(label,selection:Binding(get:{ value ?? "" }, set:{ id in pick(items.first { $0.id == id }) })) {
            Text(label).tag("")
            ForEach(items) { item in Text(item.name).tag(item.id) }
        }.labelsHidden().frame(maxWidth:.infinity).accessibilityLabel(label)
    }
    private func sourceTitle(_ id:String?) -> String {
        sources.first { $0.id == id }?.name ?? "缺少参考"
    }
    private var diameter: Double {
        profiles.first { $0.id == f.guides?.profile }?.usableOutline?.p["d"] ?? f.p["d"] ?? 32
    }
    private var mode: Int { Int(exactly:f.p["helixMode"] ?? 0) ?? 0 }
    private var stations: [[Double]] { f.guides?.stations ?? [] }
    private func stationValue(_ row:Int, _ col:Int) -> Binding<Double> {
        Binding(get:{
            guard stations.indices.contains(row), stations[row].indices.contains(col) else { return 0 }
            return stations[row][col]
        },set:{ v in
            var rows = stations
            guard rows.indices.contains(row), rows[row].indices.contains(col) else { return }
            rows[row][col] = v; f.editLinks { $0.stations = rows }
        })
    }
    private func stationHeight(_ last:Int) -> Double {
        var t = 0.0, z = 0.0, previous = f.p["pitch"] ?? 6
        for row in stations.prefix(last+1) where row.count == 3 {
            z += (row[0]-t) * (previous+row[1]) / 2
            t = row[0]; previous = row[1]
        }
        return z
    }
    @ViewBuilder private var stationTable: some View {
        Caption("区段参数")
        HStack {
            ForEach(["圈数","螺距","直径"], id:\.self) { label in
                Text(label).frame(maxWidth:.infinity)
            }
            Spacer().frame(width:14)
        }.foregroundStyle(infoGray)
        ForEach(stations.indices,id:\.self) { row in
            VStack(spacing:3) {
                HStack(spacing:3) {
                    ForEach(0..<3,id:\.self) { col in
                        Scalar(title:"",value:stationValue(row,col),small:true)
                    }
                    Button {
                        var rows = stations
                        guard rows.indices.contains(row) else { return }
                        rows.remove(at:row); f.editLinks { $0.stations = rows }
                    } label:{ Image(systemName:"minus.circle") }
                    .buttonStyle(.plain).disabled(stations.count < 2).help("删除区段")
                }
                Text("高度  " + fmt(stationHeight(row)) + " mm")
                    .font(.caption).foregroundStyle(infoGray).frame(maxWidth:.infinity,alignment:.trailing)
            }
        }
        Button("添加区段") {
            var rows = stations
            let last = rows.last ?? []
            rows.append([(last.first ?? 0) + 1, last.count == 3 ? last[1] : 6, last.last ?? diameter])
            f.editLinks { $0.stations = rows }
        }.disabled(stations.count >= 64)
    }
    @ViewBuilder private var helix: some View {
        Caption("基圆")
        choose(f.guides?.profile,"指定直径",profiles.filter(\.canDriveHelix)) { item in
            f.editLinks { $0.profile = item?.id }
        }
        if f.guides?.profile == nil {
            Scalar(title:"直径",value:number("d",32))
        } else {
            Text("Ø " + fmt(diameter) + " mm").foregroundStyle(teal)
        }
        Divider()
        Caption("定义方式")
        Picker("定义方式",selection:Binding(get:{ mode },set:{ value in
            let d = diameter
            var op = f
            op.p["helixMode"] = Double(value)
            if value == 4 && stations.isEmpty {
                let pitch = f.p["pitch"] ?? 6
                op.editLinks { $0.stations = [[1,pitch,d], [4,pitch*1.5,d]] }
            }
            f = op
        })) {
            Text("螺距和圈数").tag(0)
            Text("高度和圈数").tag(1)
            Text("高度和螺距").tag(2)
            Text("涡状线").tag(3)
            Text("变螺距").tag(4)
        }.labelsHidden()
        if mode == 1 || mode == 2 { Scalar(title:"高度",value:number("height",24)) }
        if mode != 1 { Scalar(title:mode == 4 ? "起始螺距":"螺距",value:number("pitch",6)) }
        if mode != 2 && mode != 4 { Scalar(title:"圈数",value:number("turns",4)) }
        if mode == 4 { stationTable }
        if mode == 0 { Text("高度  " + fmt((f.p["turns"] ?? 4)*(f.p["pitch"] ?? 6)) + " mm").foregroundStyle(infoGray) }
        Scalar(title:"起始角度 °",value:number("startAngle",0))
        Picker("方向",selection:number("clockwise",0)){
            Text("顺时针").tag(1.0); Text("逆时针").tag(0.0)
        }.labelsHidden().pickerStyle(.segmented)
        flag("reverse","反向")
        if mode < 3 {
            Divider()
            flag("tapered","锥形螺旋线")
            if f.p["tapered"] == 1 {
                Scalar(title:"锥度 °",value:number("taperAngle",0))
                flag("taperIn","向内")
            }
        }
    }
    @ViewBuilder private var sweep: some View {
        Caption("轮廓")
        choose(f.guides?.profile, "圆形轮廓", profiles.filter { $0.id != f.guides?.path }) { item in
            f.editLinks { $0.profile = item?.id }
        }
        if f.guides?.profile != nil { flag("onPath","对齐到路径起点",initial:true) }
        else { Scalar(title:"直径",value:number("d",5)) }
        Caption("路径")
        let paths = sources.filter { $0.canDrivePath && $0.id != f.guides?.profile }
        choose(f.guides?.path,"指定控制点", paths) { item in f.usePath(item) }
        if let id = f.guides?.path {
            if let path = paths.first(where:{ $0.id == id }), let outline = path.usableOutline,
               [3,4,5].contains(outline.profileIndex) { flag("openGuide","开放路径") }
            flag("guideFlip","反向")
        }
        if f.guides?.profile != nil || f.guides?.path != nil {
            flag("frenet","使用弗雷内标架")
        }
    }
    private var sections: [String] { f.guides?.sections ?? [] }
    private func changeSection(_ i:Int, _ step:Int) {
        var ids = sections
        guard ids.indices.contains(i) else { return }
        if step == 0 { ids.remove(at:i) }
        else if ids.indices.contains(i+step) { ids.swapAt(i,i+step) }
        f.editLinks { $0.sections = ids }
    }
    @ViewBuilder private var loft: some View {
        Caption("轮廓")
        Picker("截面来源",selection:Binding(get:{ !f.manualSections },set:{ linked in
            f.editLinks { $0.sections = linked ? [] : nil }
        })){
            Text("草图").tag(true); Text("尺寸表").tag(false)
        }.labelsHidden().pickerStyle(.segmented)
        if !f.manualSections {
            ForEach(Array(sections.enumerated()), id:\.offset) { i,id in
                HStack(spacing:7){
                    CommandIcon(id:"sketch",size:15)
                    Text(sourceTitle(id)).lineLimit(1)
                    Spacer(minLength:1)
                    Button { changeSection(i,-1) } label:{ Image(systemName:"arrow.up") }.disabled(i==0).help("上移")
                    Button { changeSection(i,1) } label:{ Image(systemName:"arrow.down") }.disabled(i+1==sections.count).help("下移")
                    Button { changeSection(i,0) } label:{ Image(systemName:"xmark") }.help("移除截面")
                }.buttonStyle(.plain).padding(5).background(selectionBlue)
            }
            let choices = profiles.filter { !sections.contains($0.id) }
            Menu("选择截面草图") {
                ForEach(choices) { item in Button(item.name) { f.addProfile(item.id) } }
            }.disabled(choices.isEmpty || sections.count >= 64)
            if sections.count<2 {
                Text("请按顺序选择至少两个位于不同平面的闭合草图。").font(.caption).foregroundStyle(infoGray)
            }
        }
    }
    var body: some View {
        Group {
            switch f.kind {
            case "helix": helix
            case "sweep": sweep
            case "loft": loft
            default: EmptyView()
            }
        }.font(.system(size:12)).controlSize(.small)
    }
}

struct HelixGlyph: View {
    var body: some View {
        Canvas { context,size in
            let w = size.width, h = size.height
            for i in 0..<6 {
                var p = Path()
                for j in 0...16 {
                    let a = CGFloat(i) + CGFloat(j)/16
                    let point = CGPoint(x:w*(0.5+0.39*cos(.pi*a)),y:h*(0.13+0.123*a+0.09*sin(.pi*a)))
                    if j == 0 { p.move(to:point) } else { p.addLine(to:point) }
                }
                context.stroke(p,with:.color(i.isMultiple(of:2) ? blueInk : .gray),lineWidth:max(1,w*0.07))
            }
        }
    }
}
