# AxisCAD for macOS

A mechanical CAD workbench for Apple silicon, built with SwiftUI, AppKit, SceneKit and Open CASCADE. Sketch a part, position components, apply a finish, and generate a three-view drawing. The interface is in Simplified Chinese.

**[Build on a Mac](#build-and-run--构建运行) · [Start contributing](CONTRIBUTING.md) · [Report a problem](https://github.com/AeroCrafter/AxisCAD/issues/new/choose) · [Local SOLIDWORKS export](Docs/Mac-Save.md)**

**[开发者与 AI Agent 必读 · Contributor and agent guide](AGENTS.md)**　功能对齐目标、界面风格、本机参考介质与验收方法。

## 0.7.0 · 从零件到装配体

启动时，在独立的「新建 AxisCAD 文件」窗口选择零件、装配体或工程图。双击模板直接创建，也可用方向键选择后按回车。Esc 取消。⌘N 或 Ctrl+N 再次打开。双击已有工程或交换文件可直接打开。新建、打开或多选文件会在同一窗口顶部生成独立标签。按 ⇧⌘] 或 ⇧⌘[ 切换，⌘W 只关闭当前文档。

![AxisCAD document chooser with part, assembly and drawing templates](Docs/new-file.png)

- [零件功能区](Docs/PART_TOOLS.md)提供草图镜向和阵列、结构构件、网格检查、三维标注、保存视角与 PDF。
- **装配**。选择装配体，点左侧「开始装配体 → 浏览…」或按 ⌘I 一次插入多个 STEP、IGES、BREP 或 AxisCAD 工程。第一件自动固定。用 G 拖动或输入变换，J 依次选两个面来配合。未预选一对时，干涉检查会检测全部可见实体。设计库提供「定位轴装配」和「三层闭环装配」。
- 在「异型孔安装板」中切换[公制孔规格](Docs/HOLE_WIZARD.md)，在「定位孔阵列板」中[单独移动或跳过孔位](Docs/FEATURE_ARRAY.md)。打开「曲面修补板」，用回退栏检查[删除面、补齐开口和缝合成实体](Docs/SURFACE_FEATURES.md)的过程。
- **参数化建模**。打开设计库里的「方程式安装板」，在[方程式](Docs/EQUATIONS.md)中修改板宽，或用[回退栏](Docs/ROLLBACK.md)在已有特征前插入新操作。
- 打开「导向凸台板」，试用[编辑草图平面与支撑面随动](Docs/SKETCH_SUPPORT.md)。在底板上加孔或改厚后，检查凸台和内孔位置。
- 在「半圆头耳板」中编辑[面圆角与完整圆角](Docs/FACE_BLENDS.md)，通过两个侧面控制端部半径。
- 在「多半径导向板」中[同时加工多条边](Docs/EDGE_SETS.md)，直接点绘图区的 R 标注编辑半径。
- 在「变半径握柄」中双击[变半径圆角](Docs/VARIABLE_FILLET.md)。拖动蓝点，或输入沿边的位置和半径。
- **特征参考**。解除「定位夹板」中定位孔的压缩，检查[面、顶点和圆角边的重新识别](Docs/SHAPE_LINKS.md)。用「斜顶板支座」检查[拉伸终止](Docs/END_CONDITIONS.md)，用「双向旋转弯座」试用[旋转轴与两侧终止](Docs/REVOLVE_STOPS.md)。也可按实体指定材料并计算[质心和截面惯性矩](Docs/PHYSICAL.md)。
- **外观**。点选零部件或一个面，在视图工具栏选择「编辑外观」。调节颜色、金属度、粗糙度和纹理方向，点绿色勾应用。密度在「编辑材质」中独立设置。
- **[Agent 建模](Docs/AGENT.md)**。点底部的 Agent，开启「允许本机控制」，复制 MCP 配置或 CLI 命令。在模型和设计树中逐步查看草图、拉伸、孔和阵列，点击右侧操作记录定位特征。
- **工程图**。从当前模型或打开的文件生成 A4 三视图，保存 PDF 或俯视 DXF。
- **[直接打开 SOLIDWORKS 原件](Docs/Native-SOLIDWORKS.md)**　双击或按 ⌘O 打开 .SLDASM 或 .SLDPRT。有效的内嵌设计和通过实体验证的基本拉伸直接进入建模标签，双击草图或特征即可修改。右键标签可查看原始记录。其他文件在原始特征树中打开。「原图」显示内嵌预览。「属性」可修改已有文档属性并另存同格式副本。原生标签可另存同格式副本。可选择同名 STEP 在新标签导入实体。保留零件目录和文件名。需要本机 Python 3.11 或以上，可用 FreeCAD 自带解释器。
- **[Mac 本机直写，实验版](Docs/Mac-Save.md)**　⌘S / Ctrl+S 按文档保存 .SLDPRT 或 .SLDASM 和引用零件。支持单壳实体、圆孔和多件装配，其他曲面可选分面。矩形多通孔板可直接写入两张草图、拉伸、独立驱动直径和一次贯穿切除。多个平行 XY 的直线轮廓可按源操作生成独立草图、合并拉伸、盲切与贯穿切除。在支持的组合内，可写入竖直棱边圆角、整周旋转、平面放样及切除阵列。装配支持重合、距离、平行、垂直和同心配合，具体选面范围见文档。选择 2025 时，默认检查源特征顺序、草图、驱动尺寸及配合引用，写入可对应的原生名称。不能逐项对应时停止。完整历史可在 AxisCAD 恢复。需要个人的 2025 SP5 样件。原版中打开、编辑与重建尚未验证。
- **贡献**。欢迎用中文或英文提交最小复现、实测结果、翻译和代码。新手可从[三个可独立验证的小任务](Docs/WORKFLOWS.md#good-first-contributions)开始。

![Per-face appearance and metal finishes on the coupling sample](Docs/finishes.png)

**[PolyForm Noncommercial 1.0.0](LICENSE)** · Source available for noncommercial use, modification and redistribution. Everyone is welcome to [contribute](CONTRIBUTING.md). Include the license or its URL and the [required notice](NOTICE) when sharing.

源码公开。任何人都能非商业自用、修改、分享和贡献，禁止商用。教育等机构的适用条件见许可原文。分发时请附许可或其网址，并保留版权声明。第三方组件沿用各自的许可。

## Build and run / 构建运行

Use an Apple silicon Mac, macOS 14 or newer, Xcode with a macOS 26 or newer SDK, Python 3 and the arm64 Open CASCADE Technology (OCCT) 7.8.1 dynamic libraries.

1. Install [FreeCAD 1.1.4 for macOS arm64](https://github.com/FreeCAD/FreeCAD/releases/tag/1.1.4) as `/Applications/FreeCAD.app`. This is the tested source of the OCCT runtime. No need to launch FreeCAD. A compatible library directory may also be supplied via `OCCT_LIB`.
2. Run the following commands from Terminal. The first build downloads and checks the SHA-256 of [OCCT V7_8_1](https://github.com/Open-Cascade-SAS/OCCT/tree/V7_8_1) to obtain matching headers.
3. The script builds an ad-hoc signed app locally. No Windows installation or license server is required for the Mac workbench.

```sh
git clone https://github.com/AeroCrafter/AxisCAD.git
cd AxisCAD
bash build.sh
open .build/AxisCAD.app
```

安装好上面的依赖后，也可以从下载的源码目录运行 `bash Run.command`。构建目录默认为 `.build`，可通过 `AXIS_BUILD` 指定新目录。当前提供源码构建，未提供 Apple 公证的安装包。

## First part / 试做第一个零件

1. 在新建窗口选择 **零件** 并点确定。选左侧的前视基准面，点 **草图 → 草图绘制 → 中心矩形**。单击原点和角点。选智能尺寸，点水平边或竖直边，输入宽和高。
2. 在矩形内部画两个圆，退出草图。选中树中的草图，点 **特征 → 拉伸凸台/基体**。拖动预览箭头或输入深度，点绿色勾。
3. 右键凸台选择 **编辑草图**。更改直径后退出，下游特征会重建。用「存储可编辑工程副本」保留参数和草图。
4. 点右侧的书本图标可打开示例。用中键旋转，⌘ 或 Control 加中键平移，滚轮缩放，双击中键适合窗口。按 S 调出快捷栏，空格选择方向，D 调出上下文操作。若之前已开启 D 快捷尺寸，会沿用你的选择。[Mac 键盘与鼠标对照](Docs/MAC_INPUT.md)

[特征、基准面和截面](Docs/MODELING_06.md) · [工作流与差距清单](Docs/WORKFLOWS.md) · [使用手册](Resources/Guide.txt) · [贡献指南](CONTRIBUTING.md) · [提交可复现问题](https://github.com/AeroCrafter/AxisCAD/issues/new/choose)

![A single sketch with two circular cutouts](Docs/sketch.png)

## Capabilities and limits / 支持范围

| Area | Current implementation |
| --- | --- |
| Sketches and features | Planar sketches, slots, regular polygons, tangent sketch fillets, construction contours, linked one- and two-sided offsets, conversion of planar boundaries, linked sketches, two-direction extrusions, feature and body patterns, revolve, loft, sweep, cuts, fillet, chamfer and shell. Not all sketch relations or termination modes are implemented. |
| Documents | One modeling window with independent native-file viewers, configurations, dimension edits, undo/redo, rebuild and rollback on failure. The project file is JSON with embedded exchange data. Keep a backup before saving older projects. |
| Assemblies | Multi-file insertion, embedded snapshots, fixed and floating components, copy and drag placement, planar and concentric mates, interference, distance, exploded display and CSV bill of materials. No general mechanism simulator or linked external assembly tree. |
| Visualization | Metal-backed physically based surface appearances, texture scale and rotation, studio lighting, shadows, section view, selection filters. Visual finishes do not affect mass properties. |
| Drawings and analysis | Three projected views, PDF, top DXF, simple sheet-metal flats, uniform-density mass properties. Flow examples are educational and require independent verification. |
| SOLIDWORKS on Mac | Read saved meshes, placements, visibility and embedded previews locally. Edit existing document properties in new native copies. Geometry and mates remain unchanged. |
| Exchange | STEP, IGES and BREP import/export. STL export. [Experimental local SLDPRT and SLDASM](Docs/Mac-Save.md) for single-shell solids and multi-component assemblies, using your own 2025 SP5 tutorial files. Embedded design history and mates reopen in AxisCAD only. SOLIDWORKS open and rebuild remain unverified. The [optional Windows writer](Bridge/README.md) requires separately licensed SOLIDWORKS. No SLDDRW output. |

AxisCAD is an independent implementation. It is not affiliated with or endorsed by Dassault Systèmes. SOLIDWORKS is referenced to describe interaction goals and interchange. Full feature equivalence has not been achieved. No vendor program, installer, proprietary icon pack or license component is included.

## Tests / 运行测试

```sh
bash build.sh test
python3 Tests/Agent.py .build/AxisCAD.app
# Optional independent VTK/CSV check with NumPy
python3 Tests/checkVolume.py .build/testUI
# Rebuild without the smoke driver
bash build.sh
```

Run in a logged-in macOS desktop session. The regression driver opens and closes a test window. It generates its own STEP fixture, checks kernel geometry and project state, dispatches selected mouse and keyboard events, and writes screenshots under `.build/testUI`. It does not automate every interaction. See [CONTRIBUTING.md](CONTRIBUTING.md) for the code map and test expectations.

## Dependencies

AxisCAD uses facilities provided by Open CASCADE Technology 7.8.1 through dynamic linking. OCCT is distributed under [LGPL 2.1](https://github.com/Open-Cascade-SAS/OCCT/blob/V7_8_1/LICENSE_LGPL_21.txt) with the [Open CASCADE exception](https://github.com/Open-Cascade-SAS/OCCT/blob/V7_8_1/OCCT_LGPL_EXCEPTION.txt). Both texts are copied into the local build. Third-party libraries, including the optional bridge dependencies, keep their own licenses. Check notices, corresponding source and library replacement requirements for the exact dependencies before sharing a binary build. The public source tree does not bundle the OCCT runtime. The local native-file viewer includes Python source and license notices inside Resources/StepRelayNative.pyz. See [NOTICE](NOTICE).
