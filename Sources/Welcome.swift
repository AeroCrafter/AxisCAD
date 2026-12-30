import AppKit
import SwiftUI
import CryptoKit

enum RecentModels {
    private static let pins="AxisPinnedPaths"
    private static let removed="AxisHiddenRecent"
    private static func read(_ key:String)->[String]{UserDefaults.standard.stringArray(forKey:key) ?? []}
    private static func set(_ file:URL,_ key:String,_ add:Bool){
        var list=read(key).filter{$0 != file.path}
        if add{list.insert(file.path,at:0)}
        UserDefaults.standard.set(Array(list.prefix(80)),forKey:key)
    }
    static func isPinned(_ file:URL)->Bool{read(pins).contains(file.path)}
    static func pin(_ file:URL){set(file,pins,!isPinned(file))}
    static func remove(_ file:URL){set(file,pins,false);set(file,removed,true)}
    static func remember(_ file:URL,nativePreview:NSImage?=nil){
        set(file,removed,false);set(file.deletingLastPathComponent(),removed,false)
        if let image=nativePreview{
            Task{_=await ModelArtwork.shared.image(file,sample:nil,provided:image)}
        }
    }
    static func ordered(_ urls:[URL],folders:Bool)->[URL]{
        var seen=Set(read(removed))
        let pinned=read(pins).map{URL(fileURLWithPath:$0)}.filter{$0.hasDirectoryPath==folders}
        return (pinned+urls).filter{seen.insert($0.path).inserted}
    }
    static func thumbnail(_ file:URL)->URL{
        let key=SHA256.hash(data:Data(file.path.utf8)).map{String(format:"%02x",$0)}.joined()
        return ModelArtwork.directory.appendingPathComponent(key+".png")
    }
    static func cache(_ file:URL,view:OrbitView?){
        guard let view,view.bounds.width>0,view.bounds.height>0 else{return}
        let rect=NSRect(x:0,y:0,width:224,height:150)
        let raw=view.snapshot(),small=NSImage(size:rect.size)
        let scale=min(rect.width/raw.size.width,rect.height/raw.size.height)
        let w=raw.size.width*scale,h=raw.size.height*scale
        small.lockFocus()
        raw.draw(in:NSRect(x:(224-w)/2,y:(150-h)/2,width:w,height:h))
        small.unlockFocus()
        guard let t=small.tiffRepresentation else{return}
        let dest=thumbnail(file)
        DispatchQueue.global(qos:.utility).async{
            guard let png=NSBitmapImageRep(data:t)?.representation(using:.png,properties:[:]) else{return}
            try? FileManager.default.createDirectory(at:dest.deletingLastPathComponent(),withIntermediateDirectories:true)
            try? png.write(to:dest,options:.atomic)
        }
    }
}
extension Studio{
    var recentFiles:[URL]{
        #if AXIS_TEST
        if let dir=ProcessInfo.processInfo.environment["AXIS_SMOKE"]{
            let root=URL(fileURLWithPath:dir)
            return ["11-圆角安装框.axis","10-双槽联轴盘.axis","01-法兰安装板.axis","02-定位轴.axis","08-多道折弯.axis"].map{root.appendingPathComponent($0)}
        }
        #endif
        return RecentModels.ordered(NSDocumentController.shared.recentDocumentURLs,folders:false)
    }
    var recentFolders:[URL]{
        #if AXIS_TEST
        if ProcessInfo.processInfo.environment["AXIS_SMOKE"] != nil{return []}
        #endif
        return RecentModels.ordered(recentFiles.map{$0.deletingLastPathComponent()},folders:true)
    }
    func presentHome(_ page:Int=0){
        if busy{return}
        NSApp.keyWindow?.makeFirstResponder(nil)
        welcomePage=page
    }
    func openGuide(){
        if let url=Bundle.main.url(forResource:"Guide",withExtension:"txt"){NSWorkspace.shared.open(url)}
    }
    func startDrawing(){
        if showing.isEmpty{open(forDrawing:true)}
        else{welcomePage=nil;trigger("drawing")}
    }
    func cachePreview(_ file:URL){
        #if !AXIS_TEST
        guard !showing.isEmpty else{return}
        let generation=viewID
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25){[weak self] in
            guard let self,self.viewID==generation,!self.hasCommand,!self.busy else{return}
            RecentModels.cache(file,view:self.orbit)
        }
        #endif
    }
}

struct WelcomeDialog:View{
    @ObservedObject var s:Studio
    @AppStorage("AxisSkipWelcome") private var skip=false
    @State private var folders=false
    @State private var query=""
    @State private var reload=0
    @State private var list=false
    @State private var category=DocumentCategory.all
    private let tabs=["主页","最近","学习","提醒"]
    private var page:Int{s.welcomePage ?? 0}
    private var files:[URL]{folders ? s.recentFolders:s.recentFiles}
    private func reveal(_ url:URL){
        if url.hasDirectoryPath{s.open(inFolder:url)}else{s.open(url)}
    }
    private func pinned(_ u:URL)->some View{
        Button{RecentModels.pin(u);reload+=1}label:{
            DeskGlyph(RecentModels.isPinned(u) ? "pinOn":"pin","pin",15)
        }.buttonStyle(.plain).help(RecentModels.isPinned(u) ? "取消固定":"固定到顶部")
    }
    @ViewBuilder private func context(_ url:URL)->some View{
        Button("打开"){reveal(url)}
        Button(RecentModels.isPinned(url) ? "取消固定":"固定"){RecentModels.pin(url);reload+=1}
        Button("在文件夹中显示"){NSWorkspace.shared.activateFileViewerSelecting([url])}
        Divider()
        Button("从最近列表移除"){RecentModels.remove(url);reload+=1}
    }
    private func fileRow(_ url:URL)->some View{
        HStack(spacing:5){
            Button{reveal(url)}label:{
                HStack(spacing:7){
                    let type=DocumentCategory.kind(url)
                    DeskGlyph(url.hasDirectoryPath ? "plainFolder":type.image,url.hasDirectoryPath ? "folder":type.symbol,18)
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:2)
                }.padding(5).contentShape(Rectangle())
            }.buttonStyle(ToolButtonStyle())
            pinned(url)
        }.contextMenu{context(url)}.help(url.path)
    }
    private func document(_ url:URL)->some View{
        VStack(alignment:.leading,spacing:2){
            Button{reveal(url)}label:{
                let existing=s.book?.tabs.first(where:{$0.native?.source==url})?.native?.display?.image
                ModelTile(file:url,provided:existing)
                    .frame(maxWidth:.infinity).frame(height:83)
                    .background(Color(nsColor:rgb("F6F7F8"))).border(lineColor.opacity(0.5))
            }.buttonStyle(ToolButtonStyle()).help(url.path)
            HStack(spacing:3){
                Button(url.deletingPathExtension().lastPathComponent){reveal(url)}
                    .lineLimit(1).truncationMode(.middle).buttonStyle(.plain).foregroundStyle(blueInk)
                Spacer(minLength:0);pinned(url)
            }.frame(height:21)
        }.contextMenu{context(url)}.onDrag{NSItemProvider(object:url as NSURL)}
    }
    private func launch(_ icon:String,_ fallback:String,_ label:String,_ action:@escaping()->Void)->some View{
        Button(action:action){
            HStack(spacing:8){
                DeskGlyph(icon,fallback,32)
                Text(label).font(.system(size:14)).foregroundStyle(blueInk)
                Spacer(minLength:0)
            }.padding(6).frame(width:110,height:49)
        }.buttonStyle(ToolButtonStyle()).accessibilityLabel(label)
    }
    private func more(_ title:String,_ isFolder:Bool)->some View{
        HStack{Text(title).font(.system(size:15,weight:.medium))
            Spacer()
            Button("查看全部"){folders=isFolder;query="";s.welcomePage=1}.foregroundStyle(blueInk).buttonStyle(.plain)
        }.padding(.bottom,4)
    }
    private var home:some View{
        HStack(alignment:.top,spacing:22){
            VStack(alignment:.leading,spacing:12){
                Text("新建").font(.system(size:15,weight:.medium))
                HStack(spacing:6){
                    launch("partTemplate","cube","零件"){s.newDocument(false)}
                    launch("asmTemplate","square.stack.3d.up","装配体"){s.newDocument(true)}
                    launch("drawingTemplate","doc.text","工程图"){s.startDrawing()}
                    Spacer(minLength:0)
                    Button("高级…"){s.chooseDocument(advanced:true)}.buttonStyle(.plain).foregroundStyle(blueInk)
                }
                Divider()
                more("最近使用的文档",false)
                if s.recentFiles.isEmpty{
                    Text("打开或保存模型后，可在此处继续编辑。").foregroundStyle(infoGray).padding(.vertical,6)
                }
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:14),count:3),spacing:15){
                    ForEach(s.recentFiles.prefix(6),id:\.self){url in document(url)}
                }
                Spacer(minLength:8)
            }
            Divider()
            VStack(alignment:.leading,spacing:12){
                Text("打开").font(.system(size:15,weight:.medium))
                launch("open","folder","打开…"){s.open()}
                Divider()
                more("最近使用的文件夹",true)
                if s.recentFolders.isEmpty{Text("没有最近使用的文件夹").foregroundStyle(infoGray)}
                ForEach(s.recentFolders.prefix(3),id:\.self){url in fileRow(url)}
                Divider().padding(.vertical,2)
                Text("AxisCAD 资源").font(.system(size:15,weight:.medium))
                Button("打开样例模型"){s.welcomePage=2}
                Button("使用手册"){s.openGuide()}
                Button("系统选项…"){s.panel="options"}
                Spacer()
            }.buttonStyle(.plain).foregroundStyle(blueInk).frame(width:218,alignment:.leading)
        }.id(reload)
    }
    private var recent:some View{
        VStack(spacing:14){
            HStack{
                Picker("",selection:$folders){Text("文档").tag(false);Text("文件夹").tag(true)}
                    .labelsHidden().pickerStyle(.segmented).frame(width:175)
                Spacer()
                if !folders{
                    Picker("文档类型",selection:$category){
                        ForEach(DocumentCategory.allCases,id:\.self){kind in Text(kind.title).tag(kind)}
                    }.labelsHidden().frame(width:124)
                }
                TextField("筛选名称或路径",text:$query).frame(width:164)
                Button{list.toggle()}label:{Image(systemName:list ? "square.grid.2x2":"list.bullet")}.disabled(folders)
                Menu("移除"){
                    Button("未固定项目"){for u in files where !RecentModels.isPinned(u){RecentModels.remove(u)};reload+=1}
                    Button("所有项目"){for u in files{RecentModels.remove(u)};reload+=1}
                }.fixedSize()
            }
            ScrollView{
                let results=files.filter{url in
                    (folders || category == .all || DocumentCategory.kind(url)==category) &&
                    (query.isEmpty || url.path.localizedCaseInsensitiveContains(query))
                }
                if results.isEmpty{Text("没有匹配的项目").foregroundStyle(infoGray).padding(.top,40)}
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:14),count:list || folders ? 1:5),spacing:10){
                    ForEach(results,id:\.self){url in
                        if list || folders{fileRow(url)}else{document(url)}
                    }
                }.id(reload)
            }
        }
    }
    private var learning:some View{
        VStack(alignment:.leading,spacing:18){
            HStack{Text("样例").font(.headline);Spacer();Button("打开使用手册"){s.openGuide()}}
            Divider()
            ScrollView{
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:4),spacing:12){
                    ForEach(Studio.samples.indices.reversed().filter{$0 != 4},id:\.self){i in
                        let e=Studio.samples[i]
                        Button{s.openSample(i)}label:{
                            VStack(alignment:.leading,spacing:4){
                                ModelTile(sample:i,icon:e.icon)
                                    .frame(maxWidth:.infinity).frame(height:106)
                                    .background(Color(nsColor:rgb("F6F7F8"))).border(lineColor.opacity(0.55))
                                HStack(spacing:6){
                                    CommandIcon(id:e.icon,size:17)
                                    Text(e.name).lineLimit(1).foregroundStyle(blueInk)
                                    Spacer(minLength:1)
                                }
                            }.padding(4)
                        }.buttonStyle(ToolButtonStyle()).help("打开 "+e.name)
                    }
                }
                .padding(.horizontal,3).padding(.bottom,8)
            }
        }
    }
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:0){
                ForEach(tabs.indices,id:\.self){i in
                    Button{s.welcomePage=i}label:{
                        Text(tabs[i]).font(.system(size:14,weight:page==i ? .medium:.regular))
                            .foregroundStyle(page==i ? blueInk:ink).frame(width:83,height:42)
                            .overlay(alignment:.bottom){if page==i{Rectangle().fill(blueInk).frame(height:3)}}
                    }.buttonStyle(ToolButtonStyle())
                }
                Spacer()
                Text("AxisCAD").font(.system(size:18,weight:.bold)).italic().foregroundStyle(Color(nsColor:rgb("B52229"))).padding(.trailing,18)
                Button{s.welcomePage=nil}label:{Image(systemName:"xmark").frame(width:35,height:32)}
                    .buttonStyle(ToolButtonStyle()).accessibilityLabel("关闭欢迎窗口")
            }.padding(.leading,10).background(barColor)
            Divider()
            Group{
                switch page{
                case 1:recent
                case 2:learning
                case 3:VStack(alignment:.leading,spacing:14){
                    Text("文档提醒").font(.headline);Divider()
                    Text(s.problem.isEmpty ? s.dirty ? "当前文档有未保存的更改。":"当前没有文档提醒。":s.problem)
                    if s.dirty{Button("返回文档"){s.welcomePage=nil}}
                    Spacer()
                }
                default:home
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(.horizontal,26).padding(.vertical,18)
            Divider()
            HStack{
                Toggle("取消新建后不显示欢迎页",isOn:$skip).toggleStyle(.checkbox)
                if !s.problem.isEmpty{Text(s.problem).foregroundStyle(.red).lineLimit(1).help(s.problem)}
                Spacer()
                Text("AxisCAD  "+(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")).foregroundStyle(infoGray)
                Button("关闭"){s.welcomePage=nil}.frame(width:70)
            }.padding(.horizontal,18).frame(height:42).background(barColor)
        }.font(.system(size:12.5)).frame(width:836,height:528)
            .background(.white).border(Color(nsColor:rgb("848789"))).compositingGroup().shadow(color:.black.opacity(0.27),radius:14,y:6)
    }
}
