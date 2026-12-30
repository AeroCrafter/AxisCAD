import SwiftUI

struct MirrorPanel:View {
    @ObservedObject var s:Studio
    @Binding var f:Feature
    private var spec:MirrorDefinition{f.mirrorSpec ?? MirrorDefinition()}
    private var available:[Feature]{f.mirrorMembers(s.doc)}
    private var canReplay:Bool{
        let seeds=available.filter{spec.features.contains($0.id)}
        return seeds.allSatisfy{$0.mirrorCanReplay && $0.target==f.target}
    }
    private var bodies:[Piece]{
        s.parts.filter{$0.id != f.id && !$0.id.hasPrefix(f.id+"_")}
    }
    private func binding(_ key:WritableKeyPath<MirrorDefinition,Bool>)->Binding<Bool>{
        Binding(get:{spec[keyPath:key]},set:{value in
            var next=spec;next[keyPath:key]=value;f.mirrorSpec=next
        })
    }
    private var secondary:Binding<Bool>{
        Binding(get:{spec.planes.count>1},set:{active in
            var next=spec,copy=f
            if active,next.planes.count==1{
                next.planes.append(MirrorPlane(axis:next.planes[0].axis==2 ? 1:2))
            }else if !active,next.planes.count>1{
                copy.shapeLinks?[next.planes[1].link]=nil
                next.planes.removeLast();next.seedOnly=false;copy.p["mirrorOffset2"]=nil
            }
            copy.mirrorSpec=next;s.mirrorSelection = .plane(active ? 1:0);f=copy
        })
    }
    private func name(_ ref:MirrorPlane)->String{
        if let id=ref.datum{return s.doc.features.first{$0.id==id}?.name ?? "缺少基准面"}
        if ref.basis != nil{return "原镜向平面"}
        if let id=ref.body,let body=s.parts.first(where:{$0.id==id}){
            return ref.label+" @ "+body.name
        }
        return ref.label
    }
    @ViewBuilder private func reference(_ i:Int)->some View{
        if spec.planes.indices.contains(i){
            let ref=spec.planes[i],key=i==0 ? "mirrorOffset":"mirrorOffset2"
            HStack(spacing:2){
                Button{s.beginMirrorPick(.plane(i))}label:{
                    HStack(spacing:4){CommandIcon(id:"reference",size:16);Text(name(ref)).lineLimit(1);Spacer()}
                        .padding(5).contentShape(Rectangle())
                }.buttonStyle(.plain).help("选择模型平面")
                Menu{
                    ForEach(ReferencePlane.allCases){plane in
                        Button(plane.title){s.selectMirrorPlane(MirrorPlane(axis:plane.rawValue),at:i)}
                    }
                    Divider()
                    ForEach(f.earlier(in:s.doc).filter{$0.kind=="reference"}){plane in
                        Button(plane.name){s.selectMirrorPlane(MirrorPlane(datum:plane.id),at:i)}
                    }
                    Button("从图形区选择面…"){s.beginMirrorPick(.plane(i))}
                }label:{Image(systemName:"chevron.down")}
                .menuStyle(.borderlessButton).fixedSize().help("基准面")
            }.background(s.mirrorSelection == .plane(i) ? selectionBlue:Color.white).border(blueInk)
            Scalar(title:"等距",value:Binding(get:{f.p[key] ?? 0},set:{f.p[key]=$0})).equationStatus(s.doc,f.id,key)
        }
    }
    private func row(_ label:String,_ on:Bool,_ select:@escaping()->Void)->some View{
        Button(action:select){
            HStack(spacing:5){
                Image(systemName:on ? "checkmark.square.fill":"square").foregroundStyle(on ? blueInk:infoGray)
                Text(label).lineLimit(1);Spacer()
            }.padding(4).contentShape(Rectangle())
        }.buttonStyle(.plain).background(on ? selectionBlue:Color.white)
    }
    @ViewBuilder private var selection:some View{
        switch spec.group{
        case .features:
            if available.isEmpty{Text("请先创建孔、切除、圆角或合并的凸台。").foregroundStyle(infoGray)}
            else{
                ForEach(available){item in
                    row(item.name,spec.features.contains(item.id)){s.toggleMirrorFeature(item)}
                }
            }
        case .bodies:
            ForEach(bodies){body in
                row(body.name,spec.bodies.contains(body.id)){s.toggleMirrorBody(body.id)}
            }
        case .faces:
            Button("在图形区中选择面"){s.beginMirrorPick(.faces)}.controlSize(.small)
            ForEach(spec.faces){item in
                row("面<"+String(item.face+1)+">",true){
                    var op=f
                    op.shapeLinks?[item.link]=nil
                    op.mirrorSpec?.faces.removeAll{$0.id==item.id}
                    f=op
                }
            }
        }
    }
    var body:some View{
        Caption("镜向面/基准面")
        reference(0)
        Toggle("第二镜向面/基准面",isOn:secondary)
        if spec.planes.count==2{
            reference(1);Toggle("仅镜向源项",isOn:binding(\.seedOnly))
        }
        ForEach(MirrorGroup.allCases,id:\.self){group in
            VStack(alignment:.leading,spacing:3){
                Button{s.changeMirrorGroup(group)}label:{
                    HStack{
                        Image(systemName:group==spec.group ? "chevron.down":"chevron.right")
                        Text(group.title).fontWeight(.semibold);Spacer()
                    }.padding(.vertical,5).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if spec.group==group{
                    VStack(alignment:.leading,spacing:1){selection}
                        .padding(3).frame(maxWidth:.infinity,alignment:.leading)
                        .background(.white).border(blueInk)
                }
            }
        }
        Caption("选项")
        if spec.group == .bodies{
            Toggle("合并实体",isOn:binding(\.merge))
            Toggle("传递视觉属性",isOn:binding(\.copyAppearance)).disabled(spec.merge)
        }else if spec.group == .features{
            if bodies.count>1 {
                Picker("目标实体",selection:Binding(get:{f.target},set:{target in
                    var op=f;op.target=target;op.mirrorSpec?.geometry=true;f=op
                })){ForEach(bodies){piece in Text(piece.name).tag(piece.id)}}
            }
            Toggle("几何体阵列",isOn:binding(\.geometry)).disabled(!canReplay)
        }
        Toggle("显示预览",isOn:Binding(get:{s.showMirrorPreview},set:{s.setMirrorPreview($0)}))
        if let error=s.edgeError{Text(error).font(.caption).foregroundStyle(.red)}
        else if spec.selectedCount==0{Text("请选择镜向项目。").font(.caption).foregroundStyle(.secondary)}
        else{Text("已选择 "+String(spec.selectedCount)+" 项 · "+String(spec.instances)+" 个镜向位置").font(.caption).foregroundStyle(infoGray)}
    }
}
