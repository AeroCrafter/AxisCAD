import SwiftUI

struct WizardCatalogPanel:View{
    @ObservedObject var s:Studio
    @Binding var f:Feature
    var chosen:WizardSize{f.wizardSize ?? WizardSize(type:.custom)}
    func field<T>(_ key:WritableKeyPath<WizardSize,T>)->Binding<T>{
        Binding(get:{chosen[keyPath:key]},set:{value in
            var q=chosen;q[keyPath:key]=value
            if q.type==(.custom){s.updateWizardSize(q);return}
            if q.drill==nil{q.size=6}
            if q.type != chosen.type || q.size != chosen.size{
                q.overrideSize=false
                q.pitch=q.drill?.pitch ?? 1
            }
            s.updateWizardSize(q)
        })
    }
    var body:some View{
        Caption("标准和类型")
        Picker("标准",selection:field(\.type)){
            ForEach(WizardType.allCases,id:\.self){item in
                Text(item == .custom ? item.title:"公制 · "+item.title).tag(item)
            }
        }.labelsHidden().frame(maxWidth:.infinity)
        if chosen.type != .custom{
            HStack{
                Text("大小");Spacer()
                Picker("大小",selection:field(\.size)){
                    ForEach(chosen.type.drills,id:\.size){op in Text((chosen.type == .dowel ? "Ø":"M")+fmt(op.size)).tag(op.size)}
                }.labelsHidden().frame(width:112)
            }
            if chosen.type == .tap,let drill=chosen.drill{
                HStack{
                    Text("螺距");Spacer()
                    Picker("螺距",selection:field(\.pitch)){
                        ForEach(drill.threads,id:\.self){row in
                            Text(fmt(row[0])+(row[0]==drill.pitch ? " 粗牙":" 细牙")).tag(row[0])
                        }
                    }.labelsHidden().frame(width:112)
                }
                Text("底孔 Ø"+fmt(f.p["d"] ?? 0)+" mm").foregroundStyle(blueInk)
                Text("保留螺纹规格和深度。实体仅切削底孔。").font(.caption).foregroundStyle(infoGray)
            }else if chosen.type == .clearance || chosen.type == .socket{
                Text("配合")
                Picker("配合",selection:field(\.fit)){
                    Text("紧密").tag(0);Text("正常").tag(1);Text("松配合").tag(2)
                }.pickerStyle(.segmented).labelsHidden()
                Text("通孔 Ø"+fmt(f.p["d"] ?? 0)+" mm").foregroundStyle(blueInk)
                if chosen.type == .socket && f.holeHeader==1{
                    Text("沉头 Ø"+fmt(f.p["head"] ?? 0)+" ↧ "+fmt(f.actualRecess)+" mm").foregroundStyle(blueInk)
                }
            }else{
                Text("公称直径 Ø"+fmt(chosen.size)+" mm").foregroundStyle(blueInk)
            }
            Toggle("自定义大小",isOn:field(\.overrideSize))
        }
    }
}

struct HoleOptionsPanel:View{
    @Binding var f:Feature
    private func number(_ key:String,_ title:String,_ fallback:Double)->some View{
        Scalar(title:title,value:Binding(get:{f.p[key] ?? fallback},set:{f.p[key]=$0}))
    }
    @ViewBuilder private func sink(_ key:String,_ title:String,_ d:Double)->some View{
        Toggle(title,isOn:Binding(get:{f.p[key+"Bore"] != nil},set:{on in
            var q=f
            if on{
                q.p[key+"Bore"]=d+min(2,max(0.5,d*0.2))
                q.p[key+"Angle"]=90
            }else{q.clearSink(key)}
            f=q
        }))
        if f.p[key+"Bore"] != nil{
            number(key+"Bore","直径",d+1)
            number(key+"Angle","角度 °",90)
        }
    }
    var body:some View{
        if f.holeHeader==1 || f.p["slotHole"] != 1{
            Caption("选项")
            if f.holeHeader==1{
                Toggle("头部间隙",isOn:Binding(get:{f.p["headGap"] != nil},set:{f.p["headGap"]=$0 ? 0.5:nil}))
                if f.p["headGap"] != nil{number("headGap","附加深度",0.5)}
            }
            if f.p["slotHole"] != 1{
                if f.holeHeader != 2{sink("near","近端锥形沉头",f.openingDiameter)}
                if f.holeHeader==1{sink("bottom","柱形沉头下方锥孔",f.p["d"] ?? 4)}
                if f.p["through"] != 0{sink("far","远端锥形沉头",f.p["d"] ?? 4)}
            }
        }
    }
}
