# AxisCAD for macOS

A native mechanical CAD workbench for Apple silicon. Learn parametric modeling, inspect the geometry code, and contribute to familiar desktop CAD workflows. The current interface is in Simplified Chinese.

AxisCAD 是一款可在 Mac 本地运行的机械 CAD。你可以画草图、做特征、回改尺寸、装配零件和导出工程图。当前版本为 0.5.0，仍在开发中。

在右侧「设计库」打开 **圆角安装框**。展开「凸台-拉伸1」并双击「草图1」。选中中间的虚线，将宽度从 88 改为 100 mm。退出后，边框外宽应从 94 变为 106 mm，内宽应从 82 变为 94 mm。构造线只用于定位，双侧等距轮廓参与拉伸。

![Sketch fillet with four selected corners and virtual intersections in AxisCAD](Docs/sketch-fillet.png)

打开 **双槽联轴盘**。双击树中的「柱形沉头孔1」，将直径由 5.4 改为 6 mm，确认后其余七孔会一起更新。「评估 → 质量属性」应显示约 94,934.250 mm³。保存为 .axis 可继续修改，另存 STEP 可在其他 CAD 中检查几何。可打开旧版工程。含草图圆角、关联等距或构造几何体的工程需要 0.5 或更新版本。

**[Community license / 社区许可](LICENSE)** · Noncommercial use and collaboration only. No Anthropic or Claude use or processing. 本项目源码可见，允许非商业学习、使用、修改、协作与按相同条件分享。禁止商用，禁止 Anthropic 或 Claude 使用、训练或处理项目代码。第三方依赖按各自许可使用。

![AxisCAD with a slotted coupling and eight patterned counterbores](Docs/coupling.png)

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

1. 选左侧的前视基准面，点 **草图 → 草图绘制 → 中心矩形**。单击原点和角点。选智能尺寸，点水平边或竖直边，输入宽和高。
2. 在矩形内部画两个圆，退出草图。选中树中的草图，点 **特征 → 拉伸凸台/基体**。拖动预览箭头或输入深度，点绿色勾。
3. 右键凸台选择 **编辑草图**。更改直径后退出，下游特征会重建。用 ⌘S 保存 .axis 工程。
4. 点右侧的书本图标可打开示例。用中键旋转，Ctrl + 中键平移，滚轮缩放，双击中键适合窗口。按 S 调出快捷栏，空格选择方向，D 调出上下文操作。若之前已开启 D 快捷尺寸，会沿用你的选择。

[工作流与差距清单](Docs/WORKFLOWS.md) · [使用手册](Resources/Guide.txt) · [贡献指南](CONTRIBUTING.md) · [提交可复现问题](https://github.com/AeroCrafter/AxisCAD/issues/new/choose)

![A single sketch with two circular cutouts](Docs/sketch.png)

## Capabilities and limits / 支持范围

| Area | Current implementation |
| --- | --- |
| Sketches and features | Planar sketches, slots, regular polygons, tangent sketch fillets, construction contours, linked one- and two-sided offsets, conversion of planar boundaries, linked sketches, two-direction extrusions, feature and body patterns, revolve, loft, sweep, cuts, fillet, chamfer and shell. Not all sketch relations or termination modes are implemented. |
| Documents | Single window, independent configurations, dimension edits, undo/redo, rebuild and rollback on failure. The project file is JSON with embedded exchange data. Keep a backup before saving older projects. |
| Assemblies | Multiple bodies, selected face mates, interference and distance, exploded display. No general mechanism simulator or linked external assembly tree. |
| Drawings and analysis | Three projected views, PDF, top DXF, simple sheet-metal flats, uniform-density mass properties. Flow examples are educational and require independent verification. |
| Exchange | STEP, IGES and BREP import/export. STL export. Native SLDPRT, SLDASM and SLDDRW editing is unavailable on macOS. The optional [Windows bridge](Bridge/README.md) requires a separately licensed SOLIDWORKS 2024 or 2025 installation and has not been validated on a live Windows host. |

AxisCAD is an independent implementation. It is not affiliated with or endorsed by Dassault Systèmes. SOLIDWORKS is referenced to describe interaction goals and interchange. Full feature equivalence has not been achieved. No vendor program, installer, proprietary icon pack or license component is included.

## Tests / 运行测试

```sh
bash build.sh test
# Optional independent VTK/CSV check with NumPy
python3 Tests/checkVolume.py .build/testUI
# Rebuild without the smoke driver
bash build.sh
```

Run in a logged-in macOS desktop session. The regression driver opens and closes a test window. It generates its own STEP fixture, checks kernel geometry and project state, dispatches selected mouse and keyboard events, and writes screenshots under `.build/testUI`. It does not automate every interaction. See [CONTRIBUTING.md](CONTRIBUTING.md) for the code map and test expectations.

## Dependencies

AxisCAD uses facilities provided by Open CASCADE Technology 7.8.1 through dynamic linking. OCCT is distributed under [LGPL 2.1](https://github.com/Open-Cascade-SAS/OCCT/blob/V7_8_1/LICENSE_LGPL_21.txt) with the [Open CASCADE exception](https://github.com/Open-Cascade-SAS/OCCT/blob/V7_8_1/OCCT_LGPL_EXCEPTION.txt). Both texts are copied into the local build. Third-party libraries, including the optional bridge dependencies, keep their own licenses. Check notices, corresponding source and library replacement requirements for the exact dependencies before sharing a binary build. The public source tree does not bundle these libraries.
