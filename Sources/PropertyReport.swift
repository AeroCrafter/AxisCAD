import SwiftUI

private struct ReportGroup {
    let title:String
    var entries:[(String,String)]
    init(_ title:String,_ entries:[(String,String)]){
        self.title=title
        self.entries=entries
    }
}

struct PropertyReport {
    let data:Dict
    let document:Project
    let parts:[Piece]
    let digits:Int
    var section:Bool{data["isSection"] as? Bool==true}
    var count:Int{data["count"] as? Int ?? 0}
    var title:String{section ? "截面属性":"质量属性"}
    var hasMass:Bool{data["mass"] is Double}
    var missing:[String]{data["missing"] as? [String] ?? []}
    var keys:[String]{data["keys"] as? [String] ?? []}
    var overview:String{
        if section{return "\(count) 个面"}
        let n=data["solidCount"] as? Int ?? count
        return (data["selected"] as? Bool==true ? "选择":"合计")+" \(n) 个实体"
    }
    func scalar(_ value:Double)->String {
        if value != 0 && abs(value)<0.5*pow(10,-Double(digits)) && abs(value)>1e-10{
            return String(format:"%.*e",digits,value)
        }
        if abs(value)>=1e9{return String(format:"%.*e",digits,value)}
        return String(format:"%.*f",digits,abs(value)<0.5*pow(10,-Double(digits)) ? 0:value)
    }
    func vector(_ values:[Double],_ unit:String="")->String{
        values.map{scalar($0)}.joined(separator:"    ")+(unit.isEmpty ? "":" "+unit)
    }
    func number(_ key:String,_ unit:String)->String{
        guard let v=data[key] as? Double else{return "—"}
        return scalar(v)+" "+unit
    }
    func row(_ key:String,_ unit:String="")->String{vector(data[key] as? [Double] ?? [],unit)}
    fileprivate var sectionGroups:[ReportGroup]{
        let angle=data["hasDirection"] as? Bool==true ? number("angle","°"):"任意方向"
        return [
            ReportGroup("截面",[
                ("面积",number("area","mm²")),("周长",number("perimeter","mm")),
                ("形心 X, Y, Z",row("center","mm"))]),
            ReportGroup("通过形心的截面轴",[
                ("U",row("u")),("V",row("v")),("法向",row("normal"))]),
            ReportGroup("截面二次矩",[
                ("Iᵤ",number("iu","mm⁴")),("Iᵥ",number("iv","mm⁴")),
                ("惯性积 Iᵤᵥ",number("iuv","mm⁴")),("极惯性矩",number("polar","mm⁴")),
                ("主惯性矩  大、小",row("principal","mm⁴")),("最大主轴与 U 的夹角",angle),
                ("惯性半径  U, V",row("radii","mm"))])
        ]
    }
    fileprivate var massGroups:[ReportGroup]{
        let weights=keys.compactMap{document.material(for:$0)}
        let selected=weights.first
        let one=selected != nil && weights.allSatisfy{$0==selected} && weights.count==keys.count
        let material=one ? (selected?.name ?? ""):weights.isEmpty ? "未指定":missing.isEmpty ? "多种材质":"部分未指定"
        var metrics=[("材质",material)]
        if one,let value=selected{metrics.append(("密度",scalar(value.density)+" g/cm³"))}
        metrics.append(("质量",hasMass ? number("mass","g"):"还有 \(missing.count) 个对象未指定材质"))
        metrics.append(("体积",number("volume","mm³")))
        metrics.append(("表面积",number("area","mm²")))
        metrics.append(("体积形心 X, Y, Z",row("volumeCenter","mm")))
        if hasMass{metrics.append(("质心 X, Y, Z",row("center","mm")))}
        var groups=[ReportGroup("计算结果",metrics)]
        if let principal=data["principal"] as? [Double],let axes=data["axes"] as? [[Double]],axes.count==3,principal.count==3{
            let rows=principal.enumerated().map{ (i,v) in
                ("P\(i+1)    "+scalar(v),vector(axes[i]))
            }
            groups.append(ReportGroup("主惯性矩 (g·mm²) 与主轴方向",rows))
        }
        if let t=data["inertia"] as? [[Double]],t.count==3{
            groups.append(ReportGroup("关于质心的惯性张量 (g·mm²)    X, Y, Z",[
                ("X",vector(t[0])),("Y",vector(t[1])),("Z",vector(t[2]))]))
        }
        return groups
    }
    fileprivate var components:[(String,String)] {
        let names=Dictionary(parts.map{($0.id,$0.name)},uniquingKeysWith:{a,_ in a})
        return (data["components"] as? [Dict] ?? []).compactMap{ entry -> (String,String)? in
            guard let id=entry["key"] as? String,let volume=entry["volume"] as? Double else{return nil}
            let m=document.material(for:id)
            let label=entry["mass"].flatMap{$0 as? Double}.map{scalar($0)+" g"} ?? "—"
            return (names[id] ?? id,(m?.name ?? "未指定")+"    "+scalar(volume)+" mm³    "+label)
        }
    }
    fileprivate var groups:[ReportGroup]{section ? sectionGroups:massGroups}
    var note:String{
        if section{return "按选中区域的并集计算，周长包含内孔。角度绕法向按右手定则测量。"}
        if !hasMass{return "请为全部参与计算的实体指定材质，再计算质量和惯性矩。"}
        return "坐标以模型原点为基准。相交实体分别计入，爆炸视图不改变实际位置。"
    }
    func plainText(_ file:String)->String{
        var lines=[title,file+"    "+document.configurationName+"    "+overview]
        var all=groups
        if !section{all.append(ReportGroup("实体明细",components))}
        for g in all{
            lines.append(g.title)
            lines.append(contentsOf:g.entries.map{$0.0+"\t"+$0.1})
        }
        return (lines+[note]).joined(separator:"\n")
    }
}

struct MassPanel:View{
    @ObservedObject var s:Studio
    @State private var digits:Int
    init(s:Studio){
        self.s=s
        _digits=State(initialValue:s.doc.documentProperties.massDigits)
    }
    @State private var details=false
    @State private var copied=false
    private var report:PropertyReport{PropertyReport(data:s.panelData,document:s.doc,parts:s.parts,digits:digits)}
    private var marker:PropertyMarker?{PropertyMarker(s.panelData)}
    private var mark:Binding<Bool>{
        Binding(get:{marker != nil && marker==s.propertyMarker},set:{s.propertyMarker=$0 ? marker:nil})
    }
    private func grid(_ entries:[(String,String)])->some View{
        Grid(alignment:.leading,horizontalSpacing:20,verticalSpacing:6){
            ForEach(entries.indices,id:\.self){i in
                GridRow{
                    Text(entries[i].0).foregroundStyle(infoGray)
                    let text=entries[i].1
                    let fields=text.components(separatedBy:"    ")
                    if fields.count==3 && Double(fields[0]) != nil {
                        HStack(spacing:6){
                            ForEach(0..<3,id:\.self){j in
                                Text(fields[j]).monospacedDigit().frame(minWidth:90,alignment:.trailing)
                            }
                        }
                    }else{Text(text).monospacedDigit()}
                }
            }
        }.textSelection(.enabled).font(.system(size:12.5)).frame(maxWidth:.infinity,alignment:.leading)
    }
    private func copy(_ report:PropertyReport){
        let board=NSPasteboard.general
        board.clearContents()
        copied=board.setString(report.plainText(s.basename),forType:.string)
    }
    private func reportBody(_ report:PropertyReport)->some View{
        let groups=report.groups
        return VStack(alignment:.leading,spacing:11){
            ForEach(groups.indices,id:\.self){i in
                let g=groups[i]
                HStack{Text(g.title).font(.system(size:12.5,weight:.semibold)).foregroundStyle(blueInk);Rectangle().fill(lineColor).frame(height:0.5)}
                grid(g.entries)
            }
            if !report.section {
                DisclosureGroup("实体明细 (\(report.count))",isExpanded:$details){
                    if details{grid(report.components).padding(.top,5)}
                }.font(.callout)
            }
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
    }
    var body:some View{
        let r=report
        VStack(alignment:.leading,spacing:10){
            HStack{
                CommandIcon(id:r.section ? "sectionProps":"mass",size:23)
                Text(r.title).font(.headline)
                Spacer()
                Text(s.basename+"   ·   "+s.doc.configurationName+"   ·   "+r.overview)
                    .font(.callout).foregroundStyle(infoGray).lineLimit(1).truncationMode(.middle)
            }
            HStack{
                if !r.section && (s.showing.count != s.parts.count) {
                    Toggle("包括隐藏实体",isOn:Binding(get:{s.panelData["includeHidden"] as? Bool==true},set:{s.massProperties(includeHidden:$0)}))
                }
                if marker != nil{
                    Toggle(r.section ? "显示形心":"显示质心",isOn:mark)
                        .disabled(s.sectionView || s.exploded != 0)
                }
                Spacer()
                Picker("小数位数",selection:$digits){
                    ForEach([2,3,4,5,6,8],id:\.self){n in Text(String(n)).tag(n)}
                }.fixedSize().onChange(of:digits){_,_ in copied=false}
            }.font(.callout)
            ScrollView([.horizontal,.vertical]){reportBody(r).frame(minWidth:534)}.frame(height:r.hasMass || r.section ? 384:240)
                .background(Color.white).overlay(Rectangle().strokeBorder(lineColor,lineWidth:0.7))
            Text(r.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack{
                if !r.section {
                    Button("编辑材质…"){
                        let keys = !r.missing.isEmpty && r.missing.count<r.count ? Set(r.missing):
                            (s.selectedBodies.isEmpty ? Set<String>():Set(r.keys))
                        s.editMaterial(keys,recalculate:true)
                    }
                }
                Button(copied ? "已复制":"复制到剪贴板"){copy(r)}
                Spacer()
                Button("关闭"){s.panel=""}.keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width:580).background(barColor).disabled(s.busy).onChange(of:r.count){_,_ in copied=false}
    }
}
