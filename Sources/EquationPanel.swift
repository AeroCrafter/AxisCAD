import SwiftUI
import UniformTypeIdentifiers

extension Studio {
    func saveEquations(_ rules:[DesignRule]){
        guard modeling,!busy,!hasCommand else{return}
        var next=doc
        next.equations=rules.isEmpty ? nil:rules
        do{try next.applyEquations()}catch{notice(error.localizedDescription);return}
        if next==doc{panel="";show("方程式已核对");return}
        rebuild(next,mode:0,fit:false,failure:{[weak self] text in self?.notice(text)}){[self] in
            panel="";manager=0;show("已重建　\(rules.filter{!$0.disabled}.count) 条有效方程式")
        }
    }
}

extension View{
    @ViewBuilder func equationStatus(_ doc:Project,_ feature:String,_ key:String)->some View{
        if let rule=doc.equations?.first(where:{!$0.disabled && $0.target==EquationTarget(feature,key)}){
            HStack(spacing:3){
                Image(systemName:"function").foregroundStyle(blueInk).font(.caption)
                self.disabled(true)
            }.help("由方程式控制　"+rule.input+"　请在「工具 → 方程式」修改。")
        }else{self}
    }
}

private func formatted(_ value:EquationValue)->String{
    let n=value.number
    let digits=(abs(n)>0 && abs(n)<1e-6) || abs(n)>1e9 ? String(format:"%.6g",n):fmt(n,6)
    return value.unit.isEmpty ? digits:digits+" "+value.unit
}

struct EquationTree:View{
    @ObservedObject var s:Studio
    var body:some View{
        let rules=s.doc.equations ?? []
        let solution=s.doc.computedRules(rules)
        let dims=s.doc.designDimensions
        ForEach(rules){r in
            let target=r.target.flatMap{t in dims.first{$0.id==t}?.name} ?? r.variable
            let v=solution.values[r.id].map(formatted) ?? "已压缩"
            HStack(spacing:5){
                Text(r.target==nil ? "Σ":"ƒ").foregroundStyle(blueInk).font(.system(size:12,weight:.medium))
                Text(target+" = "+v).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:0)
            }.padding(.leading,45).frame(height:22).opacity(r.disabled ? 0.5:1)
                .contentShape(Rectangle()).help(target+" = "+r.input+"　"+r.note)
                .onTapGesture(count:2){s.trigger("equations")}
                .contextMenu{
                    Button("管理方程式…"){s.trigger("equations")}
                    Button(r.disabled ? "解除压缩":"压缩"){
                        var next=rules
                        if let i=next.firstIndex(where:{$0.id==r.id}){next[i].disabled.toggle();s.saveEquations(next)}
                    }
                }
        }
    }
}

struct EquationPanel:View {
    @ObservedObject var s:Studio
    @State private var rules=[DesignRule]()
    @State private var dimensions=[DesignDimension]()
    @State private var mode=0
    @State private var selected:String?
    @State private var issue=""
    @State private var priorNames=[String:String]()
    @State private var find=""
    @State private var loaded=false
    @FocusState private var typing:String?
    private var activeIndex:Int?{rules.firstIndex{$0.id==selected}}
    private var error:String{issue.isEmpty ? s.problem:issue}
    private var variables:[DesignRule]{rules.filter{$0.target==nil}}
    private func prepare(){
        guard !loaded else{return}
        loaded=true
        var doc=s.doc
        doc.rewriteDimensionNames()
        rules=doc.equations ?? []
        dimensions=doc.designDimensions
        selected=rules.first?.id
    }
    private func dimension(_ rule:DesignRule)->DesignDimension?{
        guard let id=rule.target else{return nil}
        return dimensions.first{$0.id==id}
    }
    private func field<T>(_ r:DesignRule,_ path:WritableKeyPath<DesignRule,T>)->Binding<T>{
        Binding(get:{(rules.first{$0.id==r.id} ?? r)[keyPath:path]},set:{value in
            guard let index=rules.firstIndex(where:{$0.id==r.id}) else{return}
            if path == \DesignRule.variable,let name=value as? String {
                var old=rules[index]
                old.variable=priorNames[old.id] ?? old.variable
                let renamed=DesignRule.renaming(old,to:name,in:rules)
                if renamed[index].variable==name && !name.isEmpty {
                    priorNames[old.id]=name
                    rules=renamed
                }else if priorNames[old.id]==nil{priorNames[old.id]=old.variable}
            }
            rules[index][keyPath:path]=value
            issue="";s.problem=""
            selected=r.id
        })
    }
    private func add(_ d:DesignDimension?=nil){
        guard rules.count<256 else{issue="当前配置已达到 256 条方程式。";return}
        mode=0
        if let d,let prior=rules.first(where:{$0.target==d.id && !$0.disabled}){
            selected=prior.id;typing=prior.id;return
        }
        var item=DesignRule()
        if let d{
            item.target=d.id
            item.input=String(d.value.number)+d.value.unit
        }else{
            var suffix=1
            while rules.contains(where:{$0.variable=="变量\(suffix)"}){suffix+=1}
            item.variable="变量\(suffix)"
        }
        rules.append(item);selected=item.id;issue="";s.problem=""
        typing=d==nil ? "name"+item.id:item.id
    }
    private func remove(_ id:String){
        rules.removeAll{$0.id==id}
        if selected==id{selected=nil}
        issue="";s.problem=""
    }
    private func position(_ step:Int){
        guard let index=activeIndex,rules.indices.contains(index+step) else{return}
        rules.swapAt(index,index+step)
    }
    private func insert(_ term:String){
        guard let i=activeIndex else{return}
        rules[i].input+=term
        typing=rules[i].id
        issue="";s.problem=""
    }
    private func chooseFile(importing:Bool){
        do{
            if importing {
                let chooser=NSOpenPanel()
                chooser.allowedContentTypes=[.plainText]
                chooser.prompt="导入"
                guard chooser.runModal() == .OK,let file=chooser.url else{return}
                let new=try EquationFile.read(file,dimensions:dimensions,existing:rules)
                rules=new;priorNames=[:];selected=nil;mode=0
            }else{
                let chooser=NSSavePanel()
                chooser.allowedContentTypes=[.plainText]
                chooser.nameFieldStringValue=s.basename+"-方程式.txt"
                guard chooser.runModal() == .OK,let file=chooser.url else{return}
                let text=try EquationFile.text(rules,dimensions:dimensions)
                try text.write(to:file,atomically:true,encoding:.utf8)
            }
            issue="";s.problem=""
        }catch{issue=error.localizedDescription}
    }
    private func groupTitle(_ text:String)->some View{
        HStack(spacing:6){
            Image(systemName:"chevron.down").font(.system(size:9,weight:.medium))
            Text(text).font(.system(size:12,weight:.semibold));Spacer()
        }.foregroundStyle(blueInk).padding(.horizontal,9).frame(height:24).background(Color(nsColor:rgb("E9F1F9")))
    }
    private func list(_ r:DesignRule,_ answer:SolvedRules,_ number:Int?=nil)->some View{
        let target=dimension(r)
        let result=answer.values[r.id].map(formatted) ?? (r.disabled ? "已压缩":"—")
        let active=selected==r.id
        return HStack(spacing:0){
            if let number{Text(String(number)).monospacedDigit().foregroundStyle(.secondary).frame(width:34)}
            else{Toggle("",isOn:Binding(get:{!r.disabled},set:{field(r,\.disabled).wrappedValue = !$0}))
                .labelsHidden().toggleStyle(.checkbox).controlSize(.small).frame(width:34).help("启用或压缩这条方程式")}
            Divider()
            Group{
                if r.target==nil{
                    TextField("变量名称",text:field(r,\.variable)).focused($typing,equals:"name"+r.id)
                }else{
                    Text(target?.name ?? "目标尺寸已丢失").lineLimit(1).truncationMode(.middle)
                        .help(target?.caption ?? "请删除失效引用或重新选择。")
                }
            }.padding(.horizontal,7).frame(width:167,alignment:.leading)
            Divider()
            HStack(spacing:4){
                Text("=").foregroundStyle(.secondary)
                TextField("键入数值或表达式",text:field(r,\.input)).focused($typing,equals:r.id)
            }.padding(.horizontal,7)
            Divider()
            Text(result).monospacedDigit().foregroundStyle(infoGray).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal,7).frame(width:124,alignment:.trailing).help(result)
            Divider()
            TextField("注释",text:field(r,\.note)).padding(.horizontal,6).frame(width:130)
            Button{remove(r.id)}label:{Image(systemName:"xmark").foregroundStyle(.secondary).frame(width:26,height:26)}
                .buttonStyle(.plain).help("删除该行")
        }.textFieldStyle(.plain).frame(height:28).opacity(r.disabled ? 0.56:1)
            .background(active ? selectionBlue:Color.white)
            .contentShape(Rectangle()).simultaneousGesture(TapGesture().onEnded{selected=r.id})
            .contextMenu{
                Button(r.disabled ? "解除压缩":"压缩"){field(r,\.disabled).wrappedValue.toggle()}
                Divider()
                Button("删除"){remove(r.id)}
            }
            .overlay(alignment:.bottom){Divider()}
            .id(r.id)
    }
    private var chooseDimension:some View{
        Menu{
            ForEach(dimensions){d in
                Button(d.name+"    "+d.caption+"    "+formatted(d.value)){add(d)}
            }
        }label:{Label("添加方程式",systemImage:"plus")}
        .menuStyle(.borderlessButton).fixedSize().disabled(dimensions.isEmpty)
    }
    private var insertMenu:some View{
        Menu{
            if !variables.isEmpty{
                Menu("全局变量"){
                    ForEach(variables){r in
                        Button(r.variable){insert("\""+r.variable+"\"")}.disabled(r.id==selected || r.disabled)
                    }
                }
            }
            if !dimensions.isEmpty{
                Menu("尺寸"){
                    ForEach(dimensions){d in
                        Button(d.name+"    "+d.caption){insert("\""+d.name+"\"")}
                    }
                }
            }
            Menu("函数"){
                ForEach(["IF(","SIN(","COS(","TAN(","SQRT(","ABS(","MIN(","MAX(","ROUND(","PI"],id:\.self){name in
                    Button(name){insert(name)}
                }
            }
        }label:{Text("插入引用或函数")}.fixedSize().disabled(activeIndex==nil || mode==1)
    }
    private func table(_ answer:SolvedRules)->some View{
        VStack(alignment:.leading,spacing:0){
            HStack(spacing:0){
                Text(mode==2 ? "序号":"启用").frame(width:34)
                Divider();Text("名称").padding(.horizontal,7).frame(width:167,alignment:.leading)
                Divider();Text("数值 / 方程式").padding(.horizontal,7).frame(maxWidth:.infinity,alignment:.leading)
                Divider();Text("估算到").frame(width:124)
                Divider();Text("注释").frame(width:156)
            }.font(.system(size:11.5)).frame(height:26).background(Color(nsColor:rgb("F4F4F4")))
            Divider()
            ScrollViewReader{proxy in
                ScrollView{
                    VStack(alignment:.leading,spacing:0){
                        if mode==2{
                            ForEach(Array(answer.order.enumerated()),id:\.element){i,id in
                                if let r=rules.first(where:{$0.id==id}){list(r,answer,i+1)}
                            }
                            if answer.order.isEmpty{Text("没有已求解的方程式。").foregroundStyle(.secondary).padding(10)}
                        }else{
                            groupTitle("全局变量")
                            ForEach(variables){r in list(r,answer)}
                            Button{add()}label:{Label("添加全局变量",systemImage:"plus").foregroundStyle(blueInk)}
                                .buttonStyle(.plain).padding(.leading,40).frame(height:30)
                            groupTitle("方程式")
                            ForEach(rules.filter{$0.target != nil}){r in list(r,answer)}
                            chooseDimension.padding(.leading,40).frame(height:30)
                        }
                    }
                }
                .onChange(of:selected){_,id in if let id{proxy.scrollTo(id)}}
            }
        }.background(.white).overlay(Rectangle().strokeBorder(lineColor,lineWidth:0.7))
    }
    private func sizes(_ answer:SolvedRules)->some View{
        VStack(alignment:.leading,spacing:0){
            HStack{
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("按特征名或尺寸名筛选",text:$find).textFieldStyle(.plain)
            }.padding(8)
            Divider()
            ScrollView{
                LazyVStack(alignment:.leading,spacing:0){
                    ForEach(dimensions.filter{find.isEmpty || ($0.name+$0.caption).localizedCaseInsensitiveContains(find)}){d in
                        let bound=rules.first{$0.target==d.id && !$0.disabled}
                        HStack{
                            Text(d.name).frame(width:220,alignment:.leading)
                            Text(d.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(formatted(bound.flatMap{answer.values[$0.id]} ?? d.value)).monospacedDigit().frame(width:126,alignment:.trailing)
                            Button(bound==nil ? "添加方程式":"查看方程式"){add(d)}
                        }.lineLimit(1).truncationMode(.middle).padding(.horizontal,10).frame(height:30)
                            .background(bound==nil ? Color.white:selectionBlue.opacity(0.5))
                        Divider()
                    }
                }
            }
            if dimensions.isEmpty{Text("当前文档还没有可用尺寸。").foregroundStyle(.secondary).padding()}
        }.background(.white).overlay(Rectangle().strokeBorder(lineColor,lineWidth:0.7))
    }
    var body:some View{
        let answer=s.doc.computedRules(rules)
        let problem=error.isEmpty ? answer.error:error
        VStack(alignment:.leading,spacing:10){
            HStack{
                CommandIcon(id:"equations",size:21)
                Text("方程式、全局变量和尺寸").font(.headline)
                Spacer()
                Text(s.basename+"    ·    "+s.doc.configurationName).lineLimit(1).foregroundStyle(infoGray)
            }
            HStack(spacing:10){
                Picker("",selection:$mode){
                    Text("方程式视图").tag(0);Text("尺寸视图").tag(1);Text("求解顺序").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(width:296)
                insertMenu
                Spacer()
                Button{position(-1)}label:{Image(systemName:"arrow.up")}.disabled((activeIndex ?? 0)==0 || mode != 0).help("上移")
                Button{position(1)}label:{Image(systemName:"arrow.down")}.disabled(activeIndex==nil || activeIndex==rules.count-1 || mode != 0).help("下移")
            }
            Group{if mode==1{sizes(answer)}else{table(answer)}}.frame(height:400)
            HStack(alignment:.top,spacing:7){
                Image(systemName:problem.isEmpty ? "checkmark.circle.fill":"exclamationmark.triangle.fill")
                    .foregroundStyle(problem.isEmpty ? Color(nsColor:rgb("248251")):.orange)
                Text(problem.isEmpty ? "自动求解顺序    ·    \(answer.order.count) 条有效    ·    只应用于当前配置":problem)
                    .lineLimit(2).help(problem).textSelection(.enabled)
            }.foregroundStyle(infoGray).frame(minHeight:20,alignment:.top)
            HStack{
                Button("导入…"){chooseFile(importing:true)}
                Button("导出…"){chooseFile(importing:false)}.disabled(!answer.error.isEmpty || rules.isEmpty)
                Spacer()
                Button("取消"){s.panel="";s.show("已取消方程式修改")}.keyboardShortcut(.cancelAction)
                Button("确定"){s.saveEquations(rules)}.keyboardShortcut(.defaultAction).disabled(!answer.error.isEmpty)
            }
        }.font(.system(size:12.5)).padding(14).frame(width:810).background(barColor)
            .onAppear{prepare()}.onChange(of:typing){_,id in
                if let id{selected=rules.first(where:{$0.id==id || "name"+$0.id==id})?.id}
            }.disabled(s.busy)
    }
}
