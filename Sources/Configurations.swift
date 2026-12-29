import SwiftUI

struct Material:Codable,Equatable{
    var name:String
    var density:Double   // g/cm³
    static let examples=[
        Material(name:"铝合金",density:2.7),Material(name:"钢",density:7.85),
        Material(name:"黄铜",density:8.5),Material(name:"ABS",density:1.05)
    ]
}
struct ModelConfig:Codable,Equatable{
    let features:[Feature]
    let hidden:Set<String>
    let material:Material?
    let assembly:Bool?
    var fixed:[String:[Double]]?
    var rollbackBefore:String?
}
extension Project{
    var configurationName:String{currentConfig ?? "默认"}
    var configurationNames:[String]{([configurationName]+(configurations ?? [:]).map{$0.key}).sorted()}
    mutating func switchConfig(_ name:String,create:Bool=false)throws{
        let newName=name.trimmingCharacters(in:.whitespacesAndNewlines)
        var store=configurations ?? [:]
        guard !newName.isEmpty,newName != configurationName,create == (store[newName]==nil) else{
            throw StatusError("请输入新的配置名称。")
        }
        store[configurationName]=ModelConfig(features:features,hidden:hidden,material:material,assembly:assembly,fixed:fixed,rollbackBefore:rollbackBefore)
        if let next=store.removeValue(forKey:newName){
            features=next.features;hidden=next.hidden;material=next.material;assembly=next.assembly;fixed=next.fixed;rollbackBefore=next.rollbackBefore
        }
        currentConfig=newName
        configurations=store
    }
}
extension Studio {
    func configure(_ name:String,create:Bool=false){
        guard !hasCommand else{notice("请先确认或取消当前操作。");return}
        var next=doc
        do{
            try next.switchConfig(name,create:create)
            rebuild(next,fit:true){self.manager=3;self.tab=next.assembly==true ? 3:0}
        }catch{notice(error.localizedDescription)}
    }
    func massProperties(){
        let ids=showing.filter{selectedBodies.isEmpty || selectedBodies.contains($0.id)}.map(\.id)
        guard !ids.isEmpty else{notice("请先建立或显示实体。");return}
        run(["action":"mass","keys":ids],"正在计算质量属性…"){[self] result in
            panelData=result
            panelData["count"]=ids.count
            panel="mass"
            show("质量属性已更新")
        }
    }
}
struct ConfigManager:View{
    @ObservedObject var s:Studio
    @State private var name=""
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            Text("配置").bold()
            HStack{
                TextField("配置名称",text:$name)
                Button("添加"){s.configure(name,create:true);name=""}.disabled(name.isEmpty || s.hasCommand)
            }
            Text("新配置复制当前参数，双击名称切换。").font(.caption).foregroundStyle(infoGray)
            Divider()
            ScrollView{
                ForEach(s.doc.configurationNames,id:\.self){key in
                    let on=key==s.doc.configurationName
                    HStack{
                        Image(systemName:on ? "checkmark.circle.fill":"cube").foregroundStyle(on ? Color.green:infoGray)
                        Text(key);Spacer()
                    }.padding(5).background(on ? selectionBlue:.clear).contentShape(Rectangle())
                    .onTapGesture(count:2){if !on{s.configure(key)}}
                    .contextMenu{
                        Button("激活"){s.configure(key)}.disabled(on)
                        Button("删除",role:.destructive){
                            var next=s.doc;next.configurations?.removeValue(forKey:key)
                            s.rebuild(next){s.manager=3}
                        }.disabled(on || s.hasCommand)
                    }
                }
            }
        }.font(.system(size:12.5)).padding(10)
    }
}
struct MaterialPanel:View{
    @ObservedObject var s:Studio
    @State var m=Material.examples[0]
    func save(_ material:Material?){
        var next=s.doc;next.material=material;s.panel=""
        if s.doc != next {s.rebuild(next)}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("编辑材质").font(.headline)
            HStack{ForEach(Material.examples,id:\.name){v in Button(v.name){m=v}}}
            TextField("名称",text:$m.name)
            Scalar(title:"密度 (g/cm³)",value:$m.density)
            Text("整份配置使用同一种材料。示例密度仅供估算，可输入实际密度。").font(.callout).foregroundStyle(infoGray)
            Divider()
            HStack{
                Button("移除材质"){save(nil)};Spacer()
                Button("取消"){s.panel=""}.keyboardShortcut(.cancelAction)
                Button("应用"){save(m)}.disabled(m.density<=0 || m.name.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:390).onAppear{if let current=s.doc.material{m=current}}
    }
}
struct MassPanel:View{
    @ObservedObject var s:Studio
    var body:some View{
        let v=s.panelData["volume"] as? Double ?? 0
        let a=s.panelData["area"] as? Double ?? 0
        let center=s.panelData["center"] as? [Double] ?? []
        VStack(alignment:.leading,spacing:11){
            Text("质量属性").font(.headline)
            Text(s.basename+"  ·  "+s.doc.configurationName+"  ·  \(s.panelData["count"] as? Int ?? 0) 个对象")
            Divider()
            Grid(alignment:.leading,horizontalSpacing:24,verticalSpacing:8){
                GridRow{Text("材质");Text(s.doc.material?.name ?? "未指定")}
                GridRow{Text("质量");Text(s.doc.material.map{fmt($0.density*v/1000,5)+" g"} ?? "请先指定材质")}
                GridRow{Text("体积");Text(fmt(v,5)+" mm³")}
                GridRow{Text("表面积");Text(fmt(a,5)+" mm²")}
                GridRow{Text("质心 X, Y, Z");Text(center.map{fmt($0,4)}.joined(separator:", ")+" mm")}
            }.monospacedDigit().textSelection(.enabled)
            Text("均匀密度，体积按实体求和。相交区域会重复计入。").font(.caption).foregroundStyle(infoGray)
            HStack{Button("编辑材质…"){s.panel="material"};Spacer();Button("关闭"){s.panel=""}.keyboardShortcut(.defaultAction)}
        }.padding(18).frame(minWidth:400)
    }
}
