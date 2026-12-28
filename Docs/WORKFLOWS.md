# 工作流和待办 / Workflow checklist

Baseline for interaction comparisons is the desktop 2024 release. This is an independent implementation. A row describes a specific workflow and its limits. A matching name does not establish equivalent behavior.

| 工作流 | 当前能做 | 尚未实现或需要验证 |
| --- | --- | --- |
| 零件 | 基准面或平面起草，独立多轮廓草图，关联拉伸与切除，压缩、回改、配置切换和保存 | 相交轮廓分区、拓扑变化后的稳定面引用、电子表格驱动的配置表 |
| 鼠标 | 中键旋转、平移与缩放，双击中键适合窗口，左右方向框选，右键菜单和四向视图 | 框选按实体的投影边判断，缺少边/面选择过滤和完整手势定制 |
| 草图 | 矩形、圆、椭圆、折线、样条和圆弧，简单尺寸与点约束 | 智能尺寸仅覆盖部分图元，未支持完整修剪、转换实体引用和任意开放轮廓 |
| 特征 | 盲孔与贯穿孔、沉台、圆角、倒角、抽壳、旋转、放样、扫掠、阵列和布尔 | 孔标准库、可变半径圆角、完整终止条件、特征级阵列 |
| 钣金 | 等厚平行折弯、展开和 DXF | 复杂折弯、自动避空、成形工具 |
| 装配 | 插入交换文件、部分刚体配合、两体干涉和爆炸显示 | 外部装配引用、完整自由度交互、运动仿真和大型装配管理 |
| 工程图 | 从模型投影三视图，尺寸校对，PDF、俯视 DXF | 独立工程图文档、任意布局、剖视与完整 GD&T |
| 交换 | .axis 工程，STEP/IGES/BREP，STL 输出 | Mac 端无 SLDPRT、SLDASM、SLDDRW 读写。可选 Windows 端尚未实机验收 |
| 分析 | 最短距离、材质、质量与质心、低分辨率流场示例 | 生产级 FEA、CFD 及工程安全验证 |

## 实现顺序与验收

按日常使用频率安排。每项对照都要记录基准版本、具体操作、鼠标键与修饰键、屏幕响应、文件结果和仍然存在的差异。仅有相似界面不能算作完成。

1. **每天建模**。优先检验新建、打开、草图、尺寸、选择、拉伸、切除、圆角、阵列与保存重开。补齐草图修剪、转换实体引用、孔型库、端面终止、边与面过滤和多选编辑。用带孔支架逐项核验尺寸和特征依赖。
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

## 参考交互

- [CommandManager](https://help.solidworks.com/2024/English/SolidWorks/Sldworks/c_commandmanager.htm)
- [Sketching with bosses and bases](https://help.solidworks.com/2024/english/SolidWorks/sldworks/t_sketching_bosses_bases.htm)
- [Editing sketches](https://help.solidworks.com/2024/English/SolidWorks/Sldworks/t_Editing_Sketches.htm)
- [Accepting features](https://help.solidworks.com/2024/english/solidworks/sldworks/c_accepting_features.htm)
- [Box selection](https://help.solidworks.com/2024/English/SolidWorks/sldworks/c_Box_Selection.htm)
- [Mouse gestures](https://help.solidworks.com/2024/english/SolidWorks/sldworks/c_mouse_sestures.htm)
