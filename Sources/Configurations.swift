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
    var bodyMaterials:[String:Material]?
    var equations:[DesignRule]?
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
        store[configurationName]=ModelConfig(features:features,hidden:hidden,material:material,assembly:assembly,fixed:fixed,rollbackBefore:rollbackBefore,bodyMaterials:bodyMaterials,equations:equations)
        if let next=store.removeValue(forKey:newName){
            features=next.features;hidden=next.hidden;material=next.material;assembly=next.assembly;fixed=next.fixed;rollbackBefore=next.rollbackBefore;bodyMaterials=next.bodyMaterials;equations=next.equations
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
