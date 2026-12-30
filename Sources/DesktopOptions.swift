import AppKit
import SwiftUI

private let optionBorder=Color(nsColor:rgb("ABADB3"))
private let optionPaper=Color(nsColor:rgb("F0F0F0"))
private let optionAccent=Color(nsColor:rgb("0067B8"))

struct DesktopOptions:View {
    @ObservedObject var s:Studio
    @State private var page:OptionsPage
    @State private var draft:OptionsDraft
    @State private var query=""
    @State private var expanded=true
    @State private var overClose=false
    @State private var askingReset=false
    @State private var lastSystem=OptionsPage.general
    @State private var lastDocument=OptionsPage.units
    @FocusState private var searching:Bool

    init(s:Studio){
        self.s=s
        _page=State(initialValue:s.optionsPage)
        _draft=State(initialValue:OptionsDraft(s))
    }
    private func select(_ next:OptionsPage){
        if page.local{lastDocument=page}else{lastSystem=page}
        if next == .relations {expanded=true}
        query="";searching=false;page=next
    }
    private var results:[OptionsPage]{
        OptionsPage.allCases.filter{(!$0.local || s.canChangeProperties) && $0.matches(query)}
    }
    private var caption:some View{
        HStack(spacing:0){
            DeskGlyph("options","gearshape",16).padding(.leading,9)
            Text(page.tab+" - "+page.rawValue).padding(.leading,7)
            Spacer()
            Button{s.panel=""}label:{
                Image(systemName:"xmark").font(.system(size:12)).frame(width:43,height:31)
                    .foregroundStyle(overClose ? .white:Color.black)
                    .background(overClose ? Color(nsColor:rgb("C42B1C")):.clear).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover{overClose=$0}.accessibilityLabel("关闭")
        }.background(.white)
    }
    private func tab(_ local:Bool)->some View{
        let active=page.local==local
        return Button{if !active{select(local ? lastDocument:lastSystem)}}label:{
            Text(local ? "文档属性":"系统选项").frame(width:87,height:active ? 27:24)
                .background(active ? .white:Color(nsColor:rgb("E5E5E5")))
                .overlay(Rectangle().strokeBorder(optionBorder))
                .overlay(alignment:.bottom){if active{Color.white.frame(height:2).padding(.horizontal,1).offset(y:1)}}
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(local && !s.canChangeProperties)
            .help(local ? (s.canChangeProperties ? "仅修改当前文档":"打开可编辑的零件、装配体或工程图后使用"):"应用于所有文档")
    }
    private var header:some View{
        HStack(alignment:.bottom,spacing:0){
            tab(false);tab(true);Spacer()
            HStack(spacing:6){
                TextField("搜索选项",text:$query).textFieldStyle(.plain).focused($searching)
                    .onSubmit{if let match=results.first{select(match)}}
                if !query.isEmpty{
                    Button{query=""}label:{Image(systemName:"xmark").font(.system(size:11))}.buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                }else{Image(systemName:"magnifyingglass").foregroundStyle(.secondary)}
            }.padding(.horizontal,7).frame(width:223,height:24).background(.white)
                .border(searching ? optionAccent:optionBorder).padding(.bottom,5)
        }.padding(.top,8)
    }
    private func row(_ item:OptionsPage)->some View{
        let on=item==page
        return HStack(spacing:0){
            if item == .sketch{
                Button{
                    if expanded && page == .relations{select(.sketch)}
                    expanded.toggle()
                }label:{
                    Image(systemName:expanded ? "chevron.down":"chevron.right")
                        .font(.system(size:9,weight:.semibold)).frame(width:19,height:21).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(expanded ? "折叠草图":"展开草图")
            }else{Color.clear.frame(width:item == .relations ? 36:19,height:21)}
            Button{select(item)}label:{
                Text(item.rawValue).padding(.horizontal,4).frame(height:21)
                    .background(on ? Color(nsColor:rgb("CDE8FF")):.clear)
                    .overlay{if on{Rectangle().strokeBorder(Color(nsColor:rgb("96C4EB")))}}
                    .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
    private var categories:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:1){
                ForEach(page.local ? OptionsPage.document:OptionsPage.system,id:\.self){item in
                    if item != .relations || expanded {row(item)}
                }
            }.padding(5)
        }.frame(width:192).background(.white).border(optionBorder)
    }
    private var searchResults:some View{
        ScrollView {
            VStack(alignment:.leading,spacing:0){
                if results.isEmpty{Text("没有匹配的选项").foregroundStyle(.secondary).padding(10)}
                ForEach(results,id:\.self){item in
                    Button{select(item)}label:{
                        Text(item.tab+"  >  "+item.rawValue)
                            .padding(.horizontal,9).frame(maxWidth:.infinity,minHeight:29,alignment:.leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(ToolButtonStyle(active:false))
                }
            }
        }.frame(width:322,height:min(239,CGFloat(max(results.count,1)*30+8)))
            .background(.white).border(optionBorder).shadow(color:.black.opacity(0.15),radius:5,y:2)
            .offset(y:-6)
    }
    private var footer:some View{
        HStack(spacing:10){
            Button("重设…"){askingReset=true}.buttonStyle(FileDialogButton(primary:false))
                .confirmationDialog("恢复默认设置",isPresented:$askingReset,titleVisibility:.visible){
                    Button("仅重设「"+page.rawValue+"」"){draft.reset(page)}
                    Button("重设全部"+page.tab){
                        if page.local{draft.document=DocumentProperties()}else{draft.system=DesktopPreferences()}
                    }
                    Button("取消",role:.cancel){}
                }
            Spacer()
            Button("确定"){
                if searching && !query.isEmpty{if let match=results.first{select(match)}}
                else{draft.commit(s)}
            }.keyboardShortcut(.defaultAction).disabled(!draft.valid || s.working)
                .buttonStyle(FileDialogButton(primary:true))
            Button("取消"){s.panel=""}.keyboardShortcut(.cancelAction).buttonStyle(FileDialogButton(primary:false))
            Button("帮助"){s.openGuide()}.buttonStyle(FileDialogButton(primary:false))
        }.padding(.vertical,12)
    }
    var body:some View {
        VStack(spacing:0){
            caption
            VStack(spacing:0){
                header.zIndex(2)
                HStack(alignment:.top,spacing:16){
                    categories
                    VStack(alignment:.leading,spacing:10){
                        ScrollView{
                            OptionControls(draft:$draft,page:page,canEdit:s.canChangeProperties,jump:select)
                                .frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,9).padding(.top,4)
                        }.id(page)
                        if page.local {
                            Divider()
                            HStack(spacing:14){
                                Text("用于新文档").foregroundStyle(.secondary)
                                Toggle("零件",isOn:$draft.useForParts)
                                Toggle("装配体",isOn:$draft.useForAssemblies)
                            }.help("同时将本次文档属性保存为所选文档类型的默认值")
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.padding(12).frame(maxWidth:.infinity,maxHeight:.infinity).background(.white).border(optionBorder)
                    .overlay(alignment:.topTrailing){if !query.isEmpty{searchResults}}
                footer
            }.padding(.horizontal,12)
        }.font(.system(size:12.5)).foregroundStyle(ink).tint(optionAccent)
            .toggleStyle(.checkbox).controlSize(.small).frame(width:811,height:564)
            .background(optionPaper).border(optionBorder).preferredColorScheme(.light)
            .onAppear{searching=false}
    }
}

private struct OptionControls:View{
    @Binding var draft:OptionsDraft
    let page:OptionsPage
    let canEdit:Bool
    let jump:(OptionsPage)->Void
    private func group(_ title:String)->some View{
        HStack(spacing:8){
            Text(title).fontWeight(.medium).fixedSize()
            optionBorder.opacity(0.65).frame(height:1)
        }.padding(.top,3)
    }
    private func hint(_ text:String)->some View{
        Text(text).fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary).lineSpacing(3)
    }
    private func color(_ name:String,_ code:Binding<String>)->some View {
        let value=Binding<Color>(get:{Color(nsColor:rgb(code.wrappedValue))},set:{v in
            guard let c=NSColor(v).usingColorSpace(.sRGB) else{return}
            code.wrappedValue=String(format:"%02X%02X%02X",Int(round(c.redComponent*255)),Int(round(c.greenComponent*255)),Int(round(c.blueComponent*255)))
        })
        return HStack(spacing:12){
            Text(name).frame(width:165,alignment:.leading)
            ColorPicker(name,selection:value,supportsOpacity:false).labelsHidden()
            Text("#"+code.wrappedValue).monospaced().foregroundStyle(.secondary)
        }
    }
    private var general:some View{
        VStack(alignment:.leading,spacing:10){
            group("最近文档")
            HStack{
                Text("显示的最近文档最大数量")
                Stepper(String(draft.system.recentCount),value:$draft.system.recentCount,in:1...50)
                    .monospacedDigit().frame(width:62)
            }.padding(.leading,15)
            group("启动")
            Picker("启动时打开",selection:$draft.system.startup){
                Text("新建文档窗口").tag(0)
                Text("欢迎对话框").tag(1)
                Text("空白工作区").tag(2)
            }.frame(width:303).onChange(of:draft.system.startup){_,v in if v==1{draft.system.welcome=true}}
            Toggle("显示启动画面",isOn:$draft.system.showLogo)
            Toggle("取消新建文档后显示欢迎对话框",isOn:$draft.system.welcome)
                .onChange(of:draft.system.welcome){_,v in if !v && draft.system.startup==1{draft.system.startup=2}}
            group("常规")
            Toggle("每选择一个命令仅一次有效",isOn:$draft.system.display.singleCommand).help("绘制矩形、圆等单个草图轮廓后退出工具")
            Toggle("启用确认角",isOn:$draft.system.display.confirmationCorner)
            Button("工具栏与快捷键…"){jump(.controls)}
        }
    }
    private var colors:some View{
        VStack(alignment:.leading,spacing:12){
            group("颜色方案设置")
            color("带边线上色模式中的边线",$draft.system.display.edgeColor)
            color("所选项目 1",$draft.system.display.selectedColor)
            color("所选面，上色",$draft.system.display.selectedFaceColor)
            color("动态高亮显示",$draft.system.display.highlightColor)
            group("背景外观")
            Picker("布景",selection:$draft.system.display.scene){
                Text("普通灰色").tag(0);Text("纯白色").tag(1);Text("渐变蓝色").tag(2)
            }.pickerStyle(.radioGroup).labelsHidden()
            if canEdit{Button("查看文档颜色…"){jump(.model)}}
        }
    }
    private func speedControl(_ label:String,_ value:Binding<Double>,range:ClosedRange<Double>,
                              step:Double,left:String,right:String,reading:String,off:Bool=false)->some View{
        HStack(alignment:.bottom,spacing:13){
            Text(label).frame(width:115,alignment:.leading).padding(.bottom,4)
            VStack(spacing:0){
                HStack(spacing:24){
                    if off{Text("关")}
                    Text(left)
                    Spacer()
                    Text(right)
                }.font(.system(size:11)).foregroundStyle(.secondary).padding(.horizontal,3)
                Slider(value:value,in:range,step:step).accessibilityLabel(label).accessibilityValue(reading)
            }.frame(width:218)
            Text(reading).monospacedDigit().frame(width:80,alignment:.leading).padding(.bottom,4)
        }
    }
    private var viewOptions:some View{
        VStack(alignment:.leading,spacing:10){
            Toggle("反转鼠标滚轮缩放方向",isOn:$draft.system.reverse)
            Toggle("在更改到标准视图时整屏显示全图",isOn:$draft.system.fitStandard)
            Toggle("绕屏幕中心缩放",isOn:$draft.system.centered)
            group("视图旋转")
            HStack(spacing:8){
                Text("方向键").frame(width:120,alignment:.leading)
                TextField("角度",value:$draft.system.arrowDegrees,format:.number.precision(.fractionLength(0...2)))
                    .frame(width:72).multilineTextAlignment(.trailing)
                Stepper("方向键旋转角度",value:$draft.system.arrowDegrees,in:0.1...180,step:1).labelsHidden()
                Text("度")
                if !(0.1...180).contains(draft.system.arrowDegrees){
                    Text("请输入 0.1 至 180 之间的角度").foregroundStyle(.red)
                }
            }
            speedControl("鼠标速度",$draft.system.rotation,range:0.2...3,step:0.1,left:"慢",right:"快",
                         reading:draft.system.rotation.formatted(.percent.precision(.fractionLength(0))))
            group("过渡")
            let level=draft.system.transition
            speedControl("视图过渡",Binding(get:{Double(draft.system.transition)},set:{draft.system.transition=Int($0)}),
                         range:0...6,step:1,left:"慢",right:"快",reading:level==0 ? "关":"\((7-level)*80) ms",off:true)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion{
                hint("macOS 已开启“减弱动态效果”，视图将直接切换。")
            }
            Toggle("显示参考三重轴",isOn:$draft.system.display.triad)
        }
    }
    private var performance:some View{
        VStack(alignment:.leading,spacing:12){
            group("动态视图")
            let level=draft.system.motionDetail
            speedControl("细节层次",Binding(get:{Double(draft.system.motionDetail)},set:{draft.system.motionDetail=Int($0)}),
                         range:0...2,step:1,left:"更多（更慢）",right:"更少（更快）",reading:["完整","自动","精简"][level])
            hint(["旋转、平移和缩放时保留全部边线。","仅在复杂模型上，移动视图时暂时隐藏上色实体的边线。","移动视图时暂时隐藏上色实体的边线，停下后恢复。"][level])
            if canEdit{Button("查看图像品质…"){jump(.quality)}}
            group("特征预览")
            Toggle("为编辑特征延缓更新",isOn:$draft.system.delayPreview)
            hint("连续输入尺寸时，暂停输入后再计算预览。拖动深度和圆角手柄时仍会实时更新。")
        }
    }
    private var display:some View{
        VStack(alignment:.leading,spacing:12){
            group("显示样式")
            Picker("显示样式",selection:$draft.system.display.style){
                ForEach(DisplayStyle.allCases,id:\.self){mode in Text(mode.name).tag(mode)}
            }.pickerStyle(.radioGroup).labelsHidden()
            group("视图设定")
            Toggle("上色模式中显示阴影",isOn:$draft.system.display.shadows)
                .disabled(!draft.system.display.style.shadedFaces)
            Toggle("环境光遮蔽",isOn:$draft.system.display.occlusion)
                .disabled(!draft.system.display.style.shadedFaces)
            Toggle("启用 Instant3D",isOn:$draft.system.display.instant)
            if canEdit{Button("图像品质…"){jump(.quality)}}
        }
    }
    private var units:some View {
        VStack(alignment:.leading,spacing:11){
            group("单位系统")
            Text("MMGS（毫米、克、秒）")
            group("基本单位")
            Grid(alignment:.leading,horizontalSpacing:28,verticalSpacing:10){
                GridRow{Text("类型");Text("单位");Text("小数位数")}.foregroundStyle(.secondary)
                GridRow{
                    Text("长度");Text("毫米")
                    Picker("长度精度",selection:$draft.document.lengthDigits){
                        ForEach(0...8,id:\.self){Text(String($0)).tag($0)}
                    }.labelsHidden().frame(width:76)
                }
                GridRow{Text("质量");Text("克");Text("—")}
                GridRow{Text("时间");Text("秒");Text("—")}
            }.padding(.leading,12)
            hint("长度精度用于模型属性和工程图尺寸。")
            group("质量 / 截面属性")
            Picker("小数位数",selection:$draft.document.massDigits){
                ForEach([2,3,4,5,6,8],id:\.self){Text(String($0)).tag($0)}
            }.frame(width:163)
        }
    }
    private var grid:some View {
        VStack(alignment:.leading,spacing:12){
            group("网格线")
            Toggle("显示网格",isOn:$draft.document.grid)
            Picker("主网格间距 (mm)",selection:$draft.document.spacing){
                ForEach([0.1,0.5,1,2,5,10,20,25,50,100,200,500,1000],id:\.self){n in Text(fmt(n)).tag(n)}
            }.frame(width:259).onChange(of:draft.document.spacing){_,value in
                draft.document.subdivisions=min(draft.document.subdivisions,Int((value*100).rounded()))
            }
            let maxCount=max(1,min(100,Int((draft.document.spacing*100).rounded())))
            Stepper("每个主网格的次网格数      "+String(draft.document.subdivisions),value:$draft.document.subdivisions,in:1...maxCount)
                .frame(width:285)
            group("捕捉")
            Toggle("捕捉到网格",isOn:$draft.document.snap)
            if draft.document.valid {Text("捕捉间距     "+fmt(draft.document.step,5)+" mm").foregroundStyle(.secondary)}
            else{Text("请增大主网格间距或减少次网格数，使捕捉间距至少为 0.01 mm。").foregroundStyle(.red)}
            Button("几何关系/捕捉…"){jump(.relations)}
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            switch page {
            case .general:general
            case .colors:colors
            case .sketch:
                group("草图")
                Toggle("创建或编辑草图时自动正视基准面",isOn:$draft.system.autoNormal)
                Toggle("上色草图轮廓",isOn:$draft.system.display.shadedContours)
                Toggle("启用 Instant2D",isOn:$draft.system.display.instant2D)
                Toggle("快速草图",isOn:$draft.system.display.rapidSketch)
                Button("几何关系/捕捉…"){jump(.relations)}
            case .relations:
                group("草图几何关系")
                Toggle("自动添加几何关系",isOn:$draft.system.display.automaticRelations)
                hint("绘制时自动推断重合、水平和竖直等关系。")
                if canEdit{Button("网格线/捕捉…"){jump(.grid)}}
            case .display:display
            case .selection:
                group("选择")
                Toggle("图形区域中的动态高亮显示",isOn:$draft.system.display.highlight)
                Toggle("显示选择过滤器工具栏 (F5)",isOn:$draft.system.display.showFilters)
                Button("设置选择颜色…"){jump(.colors)}
            case .assembly:
                group("装配体")
                Toggle("通过拖动移动零部件",isOn:$draft.system.drag)
                hint("在装配体中拖动浮动零部件。固定零部件保持原位。")
            case .tree:
                group("FeatureManager 设计树")
                Toggle("显示设计树过滤器",isOn:$draft.system.display.treeFilter)
            case .view:viewOptions
            case .performance:performance
            case .controls:
                group("菜单和工具栏")
                Toggle("固定菜单栏",isOn:$draft.system.pinned)
                Toggle("紧凑工具栏",isOn:$draft.system.compact)
                group("快捷键")
                Toggle("D 直接打开快捷尺寸",isOn:$draft.system.directD)
            case .detailing:
                group("工程图投影类型")
                Picker("投影类型",selection:$draft.document.firstAngle){
                    Text("第一角法").tag(true);Text("第三角法").tag(false)
                }.pickerStyle(.radioGroup).labelsHidden()
                group("工程图视图")
                Toggle("显示隐藏线",isOn:$draft.document.hiddenLines)
                Toggle("显示视图名称",isOn:$draft.document.viewNames)
                Button("尺寸精度…"){jump(.units)}
            case .units:units
            case .grid:grid
            case .model:
                group("模型 / 特征颜色")
                color("上色",$draft.document.shading)
                Button("将颜色重设到默认值"){draft.document.shading=ModelShading.standard}
                hint("上色仅用于未指定外观的模型。已指定的实体和面外观优先，材质和密度保持不变。")
                Button("查看系统颜色…"){jump(.colors)}
            case .quality:
                group("消除锯齿")
                Picker("多重采样",selection:$draft.document.antiAliasing){
                    Text("无").tag(0);Text("2 倍多重采样").tag(2);Text("4 倍多重采样").tag(4)
                }.pickerStyle(.radioGroup).labelsHidden()
                hint("较高的采样率可以平滑模型边缘。此设置仅影响图形区域。")
            }
        }
    }
}
