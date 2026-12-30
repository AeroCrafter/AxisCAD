# 工作流和待办 / Workflow checklist

The current modeling reference is the desktop 2025 release. Earlier shortcut and navigation checks used 2024. This is an independent implementation. A row describes a specific workflow and its limits. A matching name does not establish equivalent behavior.

| 工作流 | 当前能做 | 尚未实现或需要验证 |
| --- | --- | --- |
| 零件 | 基准面或平面起草，独立多轮廓草图，关联拉伸与切除，压缩、回改、配置切换、[几何参考重连](SHAPE_LINKS.md)和保存 | 相交轮廓分区、复杂分割及曲面重构后的参考识别、电子表格驱动的配置表 |
| 鼠标 | 中键旋转、平移与缩放，双击中键适合窗口，左右方向框选，边、面和顶点过滤，右键菜单和四向视图 | 框选按实体的投影边判断，缺少完整手势定制 |
| 草图 | [开放线段和圆弧、五种剪裁、延伸与几何关系](SKETCH_TOOLS.md)，槽口、多边形、关联等距、构造线、草图圆角和边界转换 | 曲率和三维穿透关系、相交轮廓选区、转换后的外部关联、椭圆及样条片段的直接尺寸驱动 |
| 特征 | [异型孔向导](HOLE_WIZARD.md)、偏移起点、双向深度、单向及双向贯穿、[特征、面或实体的线性与圆周阵列](FEATURE_ARRAY.md)、[变半径圆角](VARIABLE_FILLET.md)、倒角、[抽壳](WALL_SHELL.md)、[旋转](REVOLVE_STOPS.md)、[拉伸终止参考](END_CONDITIONS.md)、放样、扫掠和布尔 | 完整孔标准库、相切边链的中间半径控制、任意曲面终止、任意特征组阵列 |
| 曲面 | [删除面、平面区域、填充、等距、缝合、加厚和加厚切除](SURFACE_FEATURES.md) | 任意相切与曲率条件、间隙管理和多壳体积 |
| 钣金 | 等厚平行折弯、展开和 DXF | 复杂折弯、自动避空、成形工具 |
| 装配 | 多文件插入、工程快照、固定与浮动、拖动、复制、刚体配合、全体干涉检查和爆炸显示 | 外部装配引用、完整自由度交互、运动仿真和大型装配管理 |
| 工程图 | 新建时选模型或使用当前模型，投影三视图、PDF、俯视 DXF | 独立工程图文档、任意布局、剖视与完整 GD&T |
| 交换 | 显式工程副本，STEP/IGES/BREP、STL 输出，[Mac 直写实验版](Mac-Save.md) 和可选的 Windows 写入端 | Mac 可查看 SLDPRT 和 SLDASM 的显示网格、另存属性副本。新建原生几何及 SLDDRW 仍有限制，详见[原件说明](Native-SOLIDWORKS.md) |
| 分析 | 最短距离、材质、质量与质心、低分辨率流场示例 | 生产级 FEA、CFD 及工程安全验证 |

## 草图与相机

选基准面、在实体面上编辑草图和查看零件共用一个正交相机。中键旋转、⌘ 或 Control 加中键平移、⇧ 加中键缩放。选择模式下拖背景框选，拖中心点移动普通轮廓，拖矩形边或圆周改变尺寸。⌘8 正视草图并可再次翻面。接近侧视时禁止拾取，避免从屏幕反算出极远的坐标。

对照 2025 SP5 安装介质中的命令和接口，在 Mac 用 SceneKit 和草图平面实现以下操作。命令号仅用于核对操作含义。

| SP5 命令 | Mac 行为 | 建议复核 |
| --- | --- | --- |
| 169 NormalTo、341 ViewOrientation | 正视、反向、标准视图、等轴测 | 斜面上正视时 U 向右、V 向上，背面文字保持可读 |
| 329 RotateView、330 Pan、331 ZoomInOut | 修改相机方向、焦点和正交比例 | 视角改变时实体、草图和坐标轴同步 |
| 332 ZoomToFit、333 ZoomToArea | 按模型和轮廓范围适应窗口，或放大指定方框 | 平移再按 F，选偏离中心的放大框 |
| 338 ViewPlanes、45 Sketch | 投影标准平面和标注，点选后将光标反算至草图坐标 | 旋转后选顶面，画两点矩形，中途转动视角 |

本地接口对照包括 IModelView 的 RotateAboutCenter、TranslateBy、ZoomByFactor、Orientation3 和 ISketch 的 ModelToSketchTransform。应用没有调用 Windows 程序。相机使用正交投影，尚未实现透视草图或任意轴旋转锁定。拖动尺寸目前覆盖常用参数轮廓，已有点约束的轮廓仍由求解器控制。

先用 `bash build.sh test` 生成测试应用，再单独运行窗口回归。

```sh
mkdir -p .build/sketch-test
AXIS_SKETCH_TEST="$PWD/.build/sketch-test" AXIS_SMOKE="$PWD/.build/sketch-test" .build/AxisCAD.app/Contents/MacOS/AxisCAD
```

检查输出目录中的选面、斜视草图和实体面截图。测试从上视基准面绘制 60 × 36 mm 的中心矩形和直径 12 mm 的圆，拉伸 8 mm 后在顶面切直径 8 mm 的通孔。最终体积应为 (2160 − 52π) × 8 mm³。测试还核对屏幕投影、选面命中、平移距离、缩放中心、撤销、几何关系和侧视保护。

## 0.7 验收

- 新建窗口独立于主窗口，⌘N / Ctrl+N 重新打开。用方向键和回车选择装配体，Esc 取消应保留当前文档。双击已有文件直接打开。
- 插入两个相交的实体，先检查整机干涉，再按 G 移动第二件使它们分离。确认后再次检查，结果从一对变为零。固定、撤销和重开要保留位置。
- 按 Ctrl+S 保存带通孔的底板和三层装配，检查体积、组件位置和相对引用。重开后选「转换 → 恢复 AxisCAD 设计历史…」，改孔径并重建。确认缺件时不会恢复旧历史。三层距离配合仅能保留在 AxisCAD 历史中，保存此例需取消拒绝缺少原生配合的选项。无宏原生记录支持范围见 [Mac 本机直写](Mac-Save.md)。
- 在双槽联轴盘上应用整件阳极氧化和单面黄铜，切换视角并重开，确认面拾取、质量和外形不变。纹理不写入中性文件或 Windows 输出。几何拓扑变化后需复核面编号。
- [新建文档](https://help.solidworks.com/2025/English/Solidworks/sldworks/c_creating_new_sw_document.htm)和[创建工程图](https://help.solidworks.com/2025/english/SolidWorks/sldworks/c_create_drawing.htm)为操作参考。高级页目前提供三种内置模板。外观调节参考 [Shapr3D Visualization](https://support.shapr3d.com/hc/en-us/articles/7874459464092-Visualization)。

## 实现顺序与验收

按日常使用频率安排。每项对照都要记录基准版本、具体操作、鼠标键与修饰键、屏幕响应、文件结果和仍然存在的差异。仅有相似界面不能算作完成。

1. **每天建模**。优先检验新建、打开、草图、尺寸、选择、拉伸、切除、圆角、阵列与保存重开。扩展剪裁边界条件、关联转换、孔型库、端面终止、边与面过滤和多选编辑。用带孔支架逐项核验尺寸和特征依赖。
2. **常用装配和出图**。补原生文档互操作、外部零件引用、子装配、拖动配合、爆炸步骤、剖面、工程图标注、BOM 和图框。交换后分别检查几何、材料、装配位置、引用关系和可编辑性。
3. **专项工具**。扩展高级曲面、钣金、焊件、模具、布线、设计表、动画与仿真。各模块需要独立的参考样例及数值验证。宏、插件接口和数据管理还需逐项定义兼容性测试。

## Good first contributions

- Add a regression test for switching from a circle to an ellipse while a dimension editor is open. Check Escape, Undo, and a save/reopen round trip.
- Add English localization for the three reference planes and their help text. Verify narrow-window labels.
- Add a projected-edge selection test for a rotated fixture with a bore. Verify both window directions and a box entirely inside the bore.

## 一次可复现的练习

1. 新建零件，选前视基准面，绘制中心矩形。将宽、高设为 60、40 mm，退出草图。此时应仅有一个草图。
2. 选草图，执行拉伸凸台/基体，设置两侧对称，总深度 16 mm。预览后确认。沿 Y 的范围应为 −8 至 8 mm。
3. 在树中右键凸台，编辑草图，把宽改成 96 mm。退出并保存，重新打开。体积应为 61,440 mm³。
4. 在前视基准面以原点为圆心画直径 10 mm 的圆，拉伸切除，完全贯穿。体积应为 61,440 − 400π mm³。撤销后恢复到上一步。

## 0.5 验收模型

「设计库 → 圆角安装框」使用 88 × 50 mm、R10 的构造轮廓。内外等距各 3 mm，得到 94 × 56 mm、R13 的外环和 82 × 44 mm、R7 的内环。拉伸 8 mm，切四个 Ø3.2 mm 通孔，体积应为 12,166.570 mm³。

- 改中间虚线的宽度后，两侧同时更新。直接点外环可修改等距距离，也可解除这一侧的关系。确认一次记为一次撤销。
- 圆角支持矩形、正多边形和闭合折线，保留原始顶点及约束。选择顶点或全选，支持统一半径或逐角半径。相邻切点重叠时应阻止提交。
- 等距支持圆、矩形、直槽口、正多边形。构造状态按整条轮廓设置。尚不支持开放链封端、等距轮廓的多级关联、样条或任意两条曲线之间的圆角。
- .axis 第三版增加可选的轮廓标识、等距来源和圆角数据。仍可读前两版，原有独立等距轮廓不推测来源。

参考 [等距实体属性](https://help.solidworks.com/2025/english/solidworks/sldworks/HIDD_OFFSET1.htm) 和 [草图圆角属性](https://help.solidworks.com/2025/english/SolidWorks/Sldworks/HIDD_DVE_SKETCH_FILLET.htm)。

## 0.4 验收模型

在「设计库」选择「双槽联轴盘」。整个零件为单实体，外径 110 mm，高 19 mm。基板从草图向上 7 mm，向下 3 mm。每条槽的圆心距 14 mm，宽 8 mm。六边形外接圆直径 26 mm。圆周阵列含原孔共 8 孔，沉台直径 10 mm、深度 3 mm。

- 原孔 5.4 mm 时体积约 95,235.089 mm³。改为 6 mm 后约 94,934.250 mm³，保存重开仍应一致。
- 尝试压缩原孔，依赖它的阵列必须阻止重建并保留上一次完整模型。
- 选有两个圆孔的平板上表面，执行「草图 → 转换全部环」。重新拉伸后两个孔应保持通透。改上游孔径或孔距，检查两个孔和引用轮廓同步变化。参阅[转换实体引用与重建](CONVERT_ENTITIES.md)。
- 仅在 Mac 测试了 2024、2025 的文件交接协议和版本检查。Windows 写入端的实际输出、文件回读及应用间一致性仍需 Windows 验证。

## 参考交互

- [2025 草图槽口](https://help.solidworks.com/2025/english/solidworks/sldworks/c_slots.htm)
- [2025 转换实体引用](https://help.solidworks.com/2025/english/SolidWorks/sldworks/t_Using_Convert_Entities.htm)
- [2025 拉伸终止条件](https://help.solidworks.com/2025/English/SolidWorks/sldworks/c_end_condition_extrude.htm)
- [2025 线性阵列](https://help.solidworks.com/2025/english/Solidworks/sldworks/t_Linear_Patterns_Overview.htm)

- [CommandManager](https://help.solidworks.com/2024/English/SolidWorks/Sldworks/c_commandmanager.htm)
- [Sketching with bosses and bases](https://help.solidworks.com/2024/english/SolidWorks/sldworks/t_sketching_bosses_bases.htm)
- [Editing sketches](https://help.solidworks.com/2024/English/SolidWorks/Sldworks/t_Editing_Sketches.htm)
- [Accepting features](https://help.solidworks.com/2024/english/solidworks/sldworks/c_accepting_features.htm)
- [Box selection](https://help.solidworks.com/2024/English/SolidWorks/sldworks/c_Box_Selection.htm)
- [Mouse gestures](https://help.solidworks.com/2024/english/SolidWorks/sldworks/c_mouse_sestures.htm)
