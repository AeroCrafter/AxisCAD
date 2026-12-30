import SwiftUI

struct NativeManagerTabs:View {
    @ObservedObject var model:NativeDocument
    private func pane(_ index:Int,_ glyph:String,_ fallback:String,_ name:String)->some View{
        Button{model.pane=index}label:{
            DeskGlyph(glyph,fallback,18).frame(width:31,height:24)
                .background(model.pane==index ? Color.white:Color(nsColor:rgb("E5E5E5"))).border(lineColor)
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
    var body:some View{
        HStack(spacing:0){
            if model.kind == .assembly {
                pane(0,"tree","list.bullet.indent","装配树").disabled(model.driveEdited)
                pane(1,"mate","link","配合")
            }else{
                pane(1,"tree","list.bullet.indent","特征")
                pane(0,"bodyFolder","cube","零件").disabled(model.driveEdited)
            }
            pane(3,"smart","ruler","原生尺寸").disabled(!model.changes.isEmpty || model.driveEdited)
            pane(2,"properties","list.bullet.rectangle","属性").disabled(model.hasNativeEdits)
            Spacer()
            Button{model.owner?.treeVisible=false}label:{
                Image(systemName:"chevron.left").frame(width:20,height:22)
            }.buttonStyle(.plain).help("隐藏设计树  F9")
        }.disabled(!model.treeInputs.isEmpty || model.busy).background(barColor)
    }
}

struct NativeCommands:View {
    @ObservedObject var s:Studio
    @ObservedObject var model:NativeDocument
    let display:SWDisplay
    @Binding var reset:Int
    @AppStorage("AxisCompactCommands",store:CommandLayout.preferences) private var compact=false
    private var assembly:Bool{model.kind == .assembly}
    private var part:URL? {
        if !assembly{return model.source}
        guard let i=model.isolated,display.file.items.indices.contains(i),let path=display.file.items[i].part else{return nil}
        return URL(fileURLWithPath:path)
    }
    private func icon(_ glyph:String,_ symbol:String,_ title:String)->some View{
        VStack(spacing:3){
            DeskGlyph(glyph,symbol,compact ? 20:22)
            if !compact{Text(title).fixedSize().multilineTextAlignment(.center).frame(height:31,alignment:.top)}
        }.padding(.horizontal,5).frame(minWidth:compact ? 31:51).frame(height:compact ? 29:66).contentShape(Rectangle())
    }
    private func command(_ glyph:String,_ symbol:String,_ title:String,_ action:@escaping ()->Void)->some View{
        Button(action:action){icon(glyph,symbol,title)}.buttonStyle(ToolButtonStyle())
            .help(title.replacingOccurrences(of:"\n",with:"")).accessibilityLabel(title.replacingOccurrences(of:"\n",with:""))
    }
    private func show(_ pane:Int){s.treeVisible=true;model.pane=pane}
    private var editors:some View {
        HStack(spacing:3){
            command(assembly ? "asm":"tree","list.bullet.indent",assembly ? "装配树":"特征树"){
                show(assembly ? 0:1)
            }.disabled(assembly && model.driveEdited)
            if assembly{command("mate","link","配合"){show(1)}}
            command("smart","ruler","编辑\n尺寸"){show(3)}.disabled(!model.changes.isEmpty || model.driveEdited)
            command("properties","list.bullet.rectangle","属性"){show(2)}.disabled(model.hasNativeEdits)
            if assembly,let i=model.isolated,model.treeInstance==nil,display.file.items.indices.contains(i),
               let key=display.file.items[i].component,display.file.catalog?[key] != nil {
                command("tree","list.bullet.indent","零部件\n特征树"){s.treeVisible=true;model.inspectTree(i)}
            }
        }.disabled(!model.treeInputs.isEmpty)
    }
    private var views:some View{
        HStack(spacing:3){
            command("fit","arrow.up.left.and.arrow.down.right","整屏显示\n全图"){s.goView(5)}.disabled(model.original)
            Menu{ViewCommands(s:s)}label:{icon("orient","cube","视图定向")}.fixedSize().disabled(model.original).help("视图定向")
            Menu{
                Picker("显示样式",selection:$s.displayOptions.style){
                    ForEach(DisplayStyle.allCases,id:\.self){mode in Text(mode.name).tag(mode)}
                }.pickerStyle(.inline).labelsHidden()
                Divider()
                Toggle("显示文件内嵌预览",isOn:$model.original).disabled(display.image==nil || display.nodes.isEmpty)
                Button("还原视角和可见零件"){
                    if model.treeInputs.isEmpty{model.treeInstance=nil;model.isolated=nil}
                    model.original=false;model.showHidden=false;model.saved=true
                    display.frameVisible();reset+=1
                }
            }label:{icon("shadedEdges","cube.fill","显示样式")}.fixedSize().help("显示样式")
        }
    }
    private var conversion:some View{
        Menu{
            Button("恢复 AxisCAD 设计历史…"){s.book?.restoreDesign(model)}
            if model.canRebuildExtrusion{
                Button("重建为可编辑拉伸副本"){model.rebuildExtrusion()}.disabled(s.unsaved)
            }
            Divider()
            if let part{Button("经 STEP 转为独立实体副本…"){model.editSolid(part)}}
            Button(model.exchange==nil ? "打开配套 STEP…":"打开同名 STEP"){model.importSolid()}
        }label:{icon("insert","square.and.arrow.down","导入实体")}.help("导入实体或恢复设计历史").fixedSize()
    }
    var body:some View{
        HStack(spacing:4){
            editors
            Divider().padding(.vertical,4)
            views
            Divider().padding(.vertical,4)
            conversion
            command("save","externaldrive","另存为"){model.save()}
            Spacer(minLength:5)
            Text(display.file.configurations.joined(separator:" · ")).foregroundStyle(.secondary).lineLimit(1)
            Button{compact.toggle()}label:{Image(systemName:compact ? "chevron.down":"chevron.up").frame(width:24,height:22)}
                .buttonStyle(.plain).help("切换带文字的大按钮与紧凑工具栏")
        }.padding(.horizontal,5).frame(height:compact ? 34:75)
            .font(.system(size:12)).menuStyle(.borderlessButton).menuIndicator(.hidden)
            .background(Color(nsColor:rgb("F7F7F7"))).border(lineColor).disabled(model.busy)
    }
}
