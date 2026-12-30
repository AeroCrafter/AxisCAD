import SwiftUI

struct ArrayPanel:View {
    @ObservedObject var s:Studio
    @Binding var f:Feature
    var spec:InstancePattern{f.arraySpec ?? InstancePattern()}
    var source:[Feature]{f.mirrorMembers(s.doc)}
    var bodies:[Piece]{s.parts.filter{$0.id != f.id && !$0.id.hasPrefix(f.id+"_")}}
    var linear:Bool{f.arrayLinear}
    var replay:Bool{
        source.filter{spec.features.contains($0.id)}.allSatisfy{$0.mirrorCanReplay && $0.target==f.target}
    }
    func flag(_ key:WritableKeyPath<InstancePattern,Bool>)->Binding<Bool>{
        Binding(get:{spec[keyPath:key]},set:{v in f.arraySpec?[keyPath:key]=v})
    }
    func number(_ key:String,_ title:String,_ initial:Double)->some View{
        Scalar(title:title,value:Binding(get:{f.p[key] ?? initial},set:{f.p[key]=$0}))
            .equationStatus(s.doc,f.id,key)
    }
    func label(_ d:ArrayDirection)->String{
        if let edge=d.edge{return "边线<"+String(edge)+">"}
        if let face=d.face{return "面<"+String(face+1)+">"}
        if let id=d.plane{return s.doc.features.first{$0.id==id}?.name ?? "未找到基准面"}
        if d.vector != nil{return "自定义向量"}
        return (0...2).contains(d.axis) ? ["X 轴","Y 轴","Z 轴"][d.axis]:"选择方向"
    }
    @ViewBuilder func direction(_ i:Int,_ ref:ArrayDirection)->some View{
        let active=s.arrayPick == .direction(i,true) || s.arrayPick == .direction(i,false)
        HStack(spacing:4){
            Button{
                var q=ref;q.reversed.toggle()
                if i==0{f.arraySpec?.first=q}else{f.arraySpec?.second=q}
            }label:{Image(systemName:ref.reversed ? "arrow.left":"arrow.right").frame(width:23,height:20)}
            .controlSize(.small).help("反转方向")
            HStack(spacing:3){
                Button{s.chooseArrayPick(.direction(i,true))}label:{
                    HStack{Text(label(ref)).lineLimit(1);Spacer()}.padding(4).contentShape(Rectangle())
                }.buttonStyle(.plain).help("单击后选择直线或圆边")
                Menu{
                    ForEach(0..<3,id:\.self){axis in
                        Button(["X 轴","Y 轴","Z 轴"][axis]){s.assignArrayDirection(ArrayDirection(axis:axis),index:i)}
                    }
                    Divider()
                    ForEach(f.earlier(in:s.doc).filter{$0.kind=="reference"}){datum in
                        Button(datum.name){s.assignArrayDirection(ArrayDirection(axis:0,plane:datum.id),index:i)}
                    }
                    Button("选边线或圆边…"){s.chooseArrayPick(.direction(i,true))}
                    Button("选平面、圆柱或圆锥面…"){s.chooseArrayPick(.direction(i,false))}
                }label:{Image(systemName:"chevron.down")}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }.background(active ? selectionBlue:Color.white).border(blueInk)
        }
    }
    var secondary:Binding<Bool>{
        Binding(get:{spec.second != nil},set:{enabled in
            var op=f,next=spec
            if let old=next.second{op.shapeLinks?[old.link]=nil}
            if enabled{
                next.second=ArrayDirection(axis:spec.first.axis==1 ? 0:1)
                if (op.p["rows"] ?? 0)<2{op.p["rows"]=2}
                if op.p["pitch"]==nil{op.p["pitch"]=25}
                if !linear{
                    if spec.equal && (op.p["angle"] ?? 360)>=359.999{op.p["angle"]=120}
                    if op.p["angle2"]==nil{op.p["angle2"]=spec.equal ? 120:30}
                }
            }else{
                next.removeSecond()
            }
            op.arraySpec=next;f=op;s.arrayStation=nil
        })
    }
    var equal:Binding<Bool>{
        Binding(get:{spec.equal},set:{enabled in
            guard spec.equal != enabled else{return}
            var op=f
            for (key,n) in [("angle","count"),("angle2","rows")]{
                guard let a=op.p[key],let count=op.p[n],count>=2 else{continue}
                if enabled{
                    op.p[key]=abs(a*count-360)<1e-6 ? 360:a*(count-1)
                }else{op.p[key]=a/(abs(a-360)<1e-6 ? count:count-1)}
            }
            op.arraySpec?.equal=enabled;f=op
        })
    }
    @ViewBuilder var axes:some View{
        Caption(linear ? "方向 1":"阵列轴")
        direction(0,spec.first)
        if !linear && spec.first.owner==nil && spec.first.plane==nil{
            DisclosureGroup("轴上一点"){
                ForEach(["x","y","z"],id:\.self){key in number(key,key.uppercased(),0)}
            }
        }
        if linear{number("spacing","间距",35)}
        else{
            Toggle("等间距",isOn:equal)
            number("angle",spec.equal ? "总角度 °":"角间距 °",360)
        }
        number("count","实例数",4)
        Toggle("方向 2",isOn:secondary)
        if let ref=spec.second{
            if linear{
                direction(1,ref)
                number("pitch","间距",25)
                number("rows","实例数",2)
                Toggle("仅阵列源",isOn:flag(\.seedOnly))
            }else{
                Toggle("对称",isOn:flag(\.symmetric))
                if !spec.symmetric{
                    number("angle2",spec.equal ? "总角度 °":"角间距 °",120)
                    number("rows","实例数",2)
                }
            }
        }
    }
    func line(_ title:String,_ on:Bool,_ action:@escaping()->Void)->some View{
        Button(action:action){
            HStack(spacing:4){
                Image(systemName:on ? "checkmark.square.fill":"square").foregroundStyle(on ? blueInk:infoGray)
                Text(title).lineLimit(1);Spacer()
            }.padding(4).contentShape(Rectangle())
        }.buttonStyle(.plain).background(on ? selectionBlue:Color.white)
    }
    @ViewBuilder var seeds:some View{
        Caption("要阵列的项目")
        Picker("阵列对象",selection:Binding(get:{spec.group},set:{s.arrayGroup($0)})){
            Text("特征").tag(MirrorGroup.features);Text("面").tag(MirrorGroup.faces);Text("实体").tag(MirrorGroup.bodies)
        }.pickerStyle(.segmented).labelsHidden()
        VStack(alignment:.leading,spacing:1){
            switch spec.group{
            case .features:
                if source.isEmpty{Text("先创建切除、孔或合并的凸台。").foregroundStyle(infoGray)}
                ForEach(source){item in
                    line(item.name,spec.features.contains(item.id)){s.toggleArraySeed(item)}
                }
            case .bodies:
                ForEach(bodies){item in
                    line(item.name,spec.bodies.contains(item.id)){s.toggleArrayBody(item.id)}
                }
            case .faces:
                Button("在图形区选择面"){s.chooseArrayPick(.face)}.controlSize(.small)
                ForEach(spec.faces){item in
                    line("面<"+String(item.face+1)+">",true){
                        var op=f
                        op.shapeLinks?["arrayFace."+item.id.uuidString]=nil
                        op.arraySpec?.faces.removeAll{$0.id==item.id};f=op
                    }
                }
            }
        }.padding(3).frame(maxWidth:.infinity,alignment:.leading).background(.white).border(blueInk)
        if spec.group == .features{
            if bodies.count>1{
                Picker("目标实体",selection:Binding(get:{f.target},set:{id in
                    var op=f;op.target=id;op.arraySpec?.geometry=true;f=op
                })){
                    ForEach(bodies){piece in Text(piece.name).tag(piece.id)}
                }
            }
            Toggle("几何体阵列",isOn:flag(\.geometry)).disabled(!replay)
        }
        if spec.group == .bodies{Toggle("传递视觉属性",isOn:flag(\.copyAppearance))}
    }
    @ViewBuilder func choice(_ title:String,_ mode:ArraySelection)->some View{
        Button{s.chooseArrayPick(s.arrayPick==mode ? .off:mode)}label:{
            HStack{Image(systemName:s.arrayPick==mode ? "chevron.down":"chevron.right");Text(title).bold();Spacer()}
                .padding(.vertical,4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    func adjustment(_ cell:ArrayCell,_ first:Bool)->Binding<Double>{
        Binding(get:{
            let e=spec.changes.first{$0.cell==cell}
            return (first ? e?.first:e?.second) ?? 0
        },set:{v in
            if first{f.arraySpec?.adjust(cell,first:v)}else{f.arraySpec?.adjust(cell,second:v)}
        })
    }
    @ViewBuilder var copies:some View{
        choice("要跳过的实例",.skip)
        if s.arrayPick == .skip{
            Text("单击紫色圆点跳过，单击带斜线的圆点恢复。").font(.caption).foregroundStyle(.secondary)
            Menu("选择实例…"){
                ForEach(f.arrayPositions){cell in
                    Button(cell.title(linear:linear)){s.selectStation(cell)}
                }
            }.controlSize(.small)
        }
        choice("要变化的实例",.vary)
        if s.arrayPick == .vary{
            Menu(s.arrayStation?.title(linear:linear) ?? "选择实例…"){
                ForEach(f.arrayPositions){cell in
                    Button(cell.title(linear:linear)){s.selectStation(cell)}
                }
            }.controlSize(.small)
            if let cell=s.arrayStation,f.arrayPositions.contains(cell){
                Scalar(title:linear ? "方向 1 偏移":"角偏移 °",value:adjustment(cell,true))
                if linear && spec.second != nil{Scalar(title:"方向 2 偏移",value:adjustment(cell,false))}
            }
        }
        if !spec.changes.isEmpty{
            ForEach(spec.changes){entry in
                HStack{
                    Text(entry.cell.title(linear:linear))
                    Spacer()
                    Text(entry.skip ? "跳过":fmt(entry.first)+(linear && spec.second != nil ? ", "+fmt(entry.second):""))
                    Button{f.arraySpec?.changes.removeAll{$0.cell==entry.cell}}label:{Image(systemName:"xmark")}.buttonStyle(.plain)
                }.font(.caption)
            }
            Button("清除所有修改"){f.arraySpec?.changes=[]}.controlSize(.small)
        }
    }
    var body:some View{
        axes
        seeds
        copies
        Toggle("显示预览",isOn:Binding(get:{s.showArrayPreview},set:{s.previewArray($0)}))
        if let message=s.edgeError{Text(message).font(.caption).foregroundStyle(.red)}
        else{Text("包含源在内共 "+String(f.arrayTotal)+" 个位置").font(.caption).foregroundStyle(infoGray)}
    }
}
