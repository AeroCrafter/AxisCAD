# 基准面、矩形和拉伸选区

## 在上视基准面画草图

1. 在设计树双击「上视基准面」即可开始草图。单击后也可从绘图区左上角选择「草图绘制」「正视于」或「等距基准面」。也可以先选工具，再点绘图区中的基准面名称或边框。默认平滑转到正视，空草图原点位于绘图区中心。
2. 编辑时保留当前平面的蓝框和名称。右键绘图区选择隐藏或显示当前面。顶部眼睛菜单和「视图 → 隐藏/显示」还可控制全部、三个主要基准面和单独的平面。设计树右键也可以操作。显隐只改变当前文档的查看状态。
3. 按 Q 临时显示基准面，再按 Q 或 Esc 恢复。鼠标中键旋转，Ctrl 或 ⌘ 加中键平移，滚轮缩放。F 适合窗口，Ctrl 或 ⌘ 加 8 正视，重复可翻面。按 S 打开快捷栏。
4. 系统选项的「草图」页可关闭「创建或编辑草图时自动正视基准面」。在「视图」页将「视图过渡」调到「关」可以停用切换动画。系统减少动态效果开启时直接切换。取消草图会返回原来的视角，保存退出保留视角。

## 草图快捷操作与尺寸

- 空闲时双击设计树的主要基准面、未压缩的自建基准面，或绘图区中的主要基准面。默认进入草图。若只想调整视角，在「工具 → 自定义 → 鼠标手势」勾选仅正视。Ctrl+8 可正视已选草图、单草图凸台或平面。按 Ctrl 依次选择两个不平行的实体平面后，第一面朝向屏幕，第二面指定上方。
- 按 S 打开命令搜索栏。草图中按 ⇧S 打开可点选的轮盘。右键拖过图标直接执行，圈内松开取消。四向默认是上方智能尺寸、左侧直线、下方矩形、右侧圆。可分别设置 2、3、4、8、12 个方向。⌥ 加数字按从右向上、逆时针的顺序调用，后两项用减号与等号。两向可改成纵向。
- 智能尺寸先选对象，移动指针预览，再点空白处放置并输入数值。Esc 撤回最后一次选择，输入框内 Esc 放弃本次修改。双击已放置的标注可改值。矩形支持单边、两角点和对边间距，圆支持直径。直线和圆弧草图支持长度、半径、两点的水平、竖直或对齐距离、点到直线的距离和两直线夹角。
- 用 60 × 30 mm 矩形放置宽、高标注，改为 80 × 36 mm，拉伸 10 mm，撤销、重做、保存 .axis 后重开。预期体积为 28,800 mm³，两个标注仍在放置位置。按 [零件流程](PART_FLOW.md) 重跑 AXIS_FLOW_TEST，另用 AXIS_TOOLS_TEST 检查独立线段约束。
- 双击默认动作、⇧S 和 ⌥ 数字是 AxisCAD 提供的快捷操作。尚未逐项在 Windows 上操作比对。标注类型与位置保存限于已接入的 .axis 草图，不包括任意跨轮廓约束、所有样条尺寸或原生文件中的尺寸排版。

操作依据见 [SOLIDWORKS 快捷栏](https://help.solidworks.com/2025/english/SolidWorks/sldworks/c_shortcut_bars.htm)、[鼠标手势](https://help.solidworks.com/2025/English/SOLIDWORKS/sldworks/c_mouse_sestures.htm)、[二维草图尺寸](https://help.solidworks.com/2025/English/SolidWorks/sldworks/t_Dimensioning_a_2D_Sketch.htm) 和 [正视于](https://help.solidworks.com/2025/english/solidworks/sldworks/t_viewing_models_normal_to.htm)。

## 矩形

矩形下拉菜单和左侧「矩形类型」提供边角矩形、中心矩形、3 点边角矩形、3 点中心矩形、平行四边形。三点边角矩形先定一条边，再定高度。三点中心矩形依次指定中心、一条边的中点和角点。平行四边形连续指定三个相邻顶点。绘制矩形时按住 Shift 确定最后一点可画正方形。

「添加尺寸」控制图面尺寸显示。「添加构造性直线」可以从边角或从中点连接。「作为构造线」把整个轮廓用于辅助定位。构造线不参加实体拉伸。按回车结束当前工具，继续留在草图。按 Esc 可撤掉尚未画完的轮廓。

## 选择拉伸范围

画两个套在一起的封闭轮廓，点「拉伸凸台/基体」或「拉伸切除」。展开「所选轮廓」，点击外框、内部或全部。也可点绘图区的草图区域，按住 ⌘ 或 Ctrl 加选。点「重置」恢复按嵌套层次交替填充。相邻选区会合并，共用边不会生成内部隔墙。

两个独立草图可在「所选轮廓 → 添加草图」勾选同一基准面的其他草图。它们仍各自驱动尺寸。支持共用局部坐标系的平行同面草图，不组合独立附着在实体面上的草图。轮廓需闭合且彼此不相切、不相交。薄壁使用单独的厚度方向，不能同时选择多个区域。

若外框 80 × 40 mm，内框 40 × 20 mm，深度 10 mm，应分别得到 24,000、8,000、32,000 mm³。保存显式选区或额外草图引用需要 .axis 格式 21。变更选择后可编辑原拉伸重新选择。

## 验证

运行 `AXIS_MOUSE_TEST=1 AXIS_ORBIT_TEST=1 bash build.sh test` 可验证中键旋转。用 90 × 50 × 10 mm 拉伸件切出 42 × 20 mm 通孔，在拖动中核对底面、上视基准面和屏幕投影，测试结束后检查选面、显示恢复和历史记录。

用 `bash build.sh test` 构建验证版，将 `AXIS_SMOKE` 和 `AXIS_PLANEREGION_TEST` 设为同一个新建的绝对目录，运行验证版程序。测试通过窗口发送指针事件，核对动画中间帧、三向正视、隐藏、选区体积、保存重开、上游尺寸联动和矩形落点。另有 `AXIS_SKETCH_TEST`、`AXIS_SKETCHSAVE_TEST`、`AXIS_PARTUI_TEST` 和 `AXIS_AUDIT_TEST` 可单独运行。

操作对照见 [草图选项](https://help.solidworks.com/2025/English/Solidworks/sldworks/HIDD_OPTIONS_SKETCH.htm)、[显隐基准面](https://help.solidworks.com/2025/English/SolidWorks/Sldworks/t_Hiding_or_Showing_Planes.htm)、[矩形属性](https://help.solidworks.com/2025/english/SolidWorks/sldworks/HIDD_DVE_SKETCH_RECTANGLES.htm) 和 [选择轮廓](https://help.solidworks.com/2025/english/SolidWorks/sldworks/t_Selecting_Contours.htm)。AxisCAD 默认保留当前草图面并提供内外框快捷选项。
