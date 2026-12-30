import SwiftUI

enum OptionsPage:String,CaseIterable {
    case general="一般", colors="颜色", sketch="草图", relations="几何关系/捕捉"
    case display="显示", selection="选择", performance="性能", assembly="装配体"
    case tree="FeatureManager", view="视图", controls="工具栏与快捷键"
    case detailing="出详图", units="单位", grid="网格线/捕捉", model="模型显示", quality="图像品质"
    static let system:[Self]=[.general,.colors,.sketch,.relations,.display,.selection,.performance,.assembly,.tree,.view,.controls]
    static let document:[Self]=[.detailing,.units,.grid,.model,.quality]
    var local:Bool {Self.document.contains(self)}
    var tab:String{local ? "文档属性":"系统选项"}
    var terms:String{
        switch self {
        case .general:return "最近文档 显示的最近文档最大数量 启动 欢迎对话框 画面 每选择一个命令仅一次有效 确认角"
        case .colors:return "背景 布景 普通灰色 纯白色 渐变蓝色 带边线上色 颜色方案 所选项目 所选面 上色 选择 动态高亮 边线"
        case .sketch:return "正视于 基准面 自动正视 快速草图 上色草图轮廓 Instant2D"
        case .relations:return "自动添加几何关系 自动几何关系 捕捉 网格线"
        case .display:return "显示样式 线架图 线框 消除隐藏线 隐藏线可见 上色 带边线上色 阴影 环境光遮蔽 AO Instant3D"
        case .selection:return "选择过滤器 动态高亮显示 F5"
        case .performance:return "细节层次 旋转 平移 缩放 拖动 速度 图像品质 边线 延缓更新 特征预览"
        case .assembly:return "拖动 移动 零部件"
        case .tree:return "设计树 过滤器 筛选"
        case .view:return "鼠标 反转滚轮缩放方向 绕屏幕中心缩放 视图切换动画 视图过渡 方向键 视图旋转 鼠标速度 旋转速度 标准视图 整屏显示全图 参考三重轴 坐标轴"
        case .controls:return "固定菜单栏 紧凑工具栏 命令管理器 快捷尺寸 D"
        case .detailing:return "工程图 投影 第一角法 第三角法 隐藏线 视图名称"
        case .units:return "毫米 克 秒 MMGS 小数位数 精度 质量属性 长度 截面属性"
        case .grid:return "草图 显示网格 网格捕捉 间距 每个主网格的次网格数"
        case .model:return "上色 零件 默认颜色 材质 外观 模型 特征颜色 纹理 拉丝"
        case .quality:return "图像质量 上色 抗锯齿 消除锯齿 多重采样 MSAA"
        }
    }
    func matches(_ query:String)->Bool {
        let searchable=tab+" "+rawValue+" "+terms
        return query.split(whereSeparator:{$0.isWhitespace}).allSatisfy{searchable.localizedCaseInsensitiveContains(String($0))}
    }
}

extension Studio {
    var canChangeProperties:Bool {!atStart && native==nil && !working}
    func openOptions(_ page:OptionsPage = .general){
        guard panel.isEmpty,chooser==nil,!working else{return}
        optionsPage=page.local && !canChangeProperties ? .general:page
        panel="options"
    }
}

// Keep edits isolated, including reset and template changes, until OK.
struct OptionsDraft {
    var system:DesktopPreferences
    var document:DocumentProperties
    var useForParts=false
    var useForAssemblies=false
    init(_ s:Studio){
        system=DesktopPreferences(s)
        document=s.doc.documentProperties
    }
    mutating func reset(_ page:OptionsPage) {
        let settings=DesktopPreferences(),defaults=settings.display,props=DocumentProperties()
        switch page{
        case .general:
            system.startup=settings.startup;system.showLogo=settings.showLogo;system.welcome=settings.welcome
            system.recentCount=settings.recentCount;system.display.singleCommand=defaults.singleCommand
            system.display.confirmationCorner=defaults.confirmationCorner
        case .colors:
            system.display.scene=defaults.scene;system.display.edgeColor=defaults.edgeColor
            system.display.selectedColor=defaults.selectedColor;system.display.highlightColor=defaults.highlightColor
            system.display.selectedFaceColor=defaults.selectedFaceColor
        case .sketch:
            system.autoNormal=settings.autoNormal;system.display.instant2D=defaults.instant2D;system.display.rapidSketch=defaults.rapidSketch
            system.display.shadedContours=defaults.shadedContours
        case .relations:system.display.automaticRelations=defaults.automaticRelations
        case .display:
            system.display.style=defaults.style;system.display.shadows=defaults.shadows
            system.display.occlusion=defaults.occlusion;system.display.instant=defaults.instant
        case .selection:system.display.highlight=defaults.highlight;system.display.showFilters=defaults.showFilters
        case .performance:
            system.motionDetail=settings.motionDetail;system.delayPreview=settings.delayPreview
        case .assembly:system.drag=settings.drag
        case .tree:system.display.treeFilter=defaults.treeFilter
        case .view:
            system.reverse=settings.reverse;system.centered=settings.centered;system.rotation=settings.rotation
            system.display.triad=defaults.triad;system.transition=settings.transition
            system.arrowDegrees=settings.arrowDegrees;system.fitStandard=settings.fitStandard
        case .controls:system.pinned=settings.pinned;system.compact=settings.compact;system.directD=settings.directD
        case .detailing:document.firstAngle=props.firstAngle;document.hiddenLines=props.hiddenLines;document.viewNames=props.viewNames
        case .units:document.lengthDigits=props.lengthDigits;document.massDigits=props.massDigits
        case .grid:document.grid=props.grid;document.snap=props.snap;document.spacing=props.spacing;document.subdivisions=props.subdivisions
        case .model:document.shading=props.shading
        case .quality:document.antiAliasing=props.antiAliasing
        }
    }
    var valid:Bool{document.valid && (0.1...180).contains(system.arrowDegrees)}
    func commit(_ s:Studio) {
        guard valid,!s.working else{return}
        if s.canChangeProperties {
            s.applyProperties(document)
            guard s.doc.documentProperties==document else{return}
            if useForParts{document.saveTemplate(false)}
            if useForAssemblies{document.saveTemplate(true)}
        }
        system.commit(s)
        s.panel=""
    }
}
