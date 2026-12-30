# 草图与保存

## 使用

1. 选择「草图绘制」，点基准面的边、名称或左上角展开的设计树。预选基准面再启动草图也可用。
2. 在绘图区按 S。直接选工具，或搜索「中心矩形」。方向键切换，回车执行，Esc 关闭快捷栏。各工作区分别记住固定的命令。
3. 指定矩形的两个角，可继续绘制。绿色勾或回车结束当前工具，保留已完成的轮廓。要离开草图，点「退出草图」，或在没有活动工具时双击空白处。保存时若还差一个点，先完成这个图元或按 Esc。
4. 点磁盘图标或按 ⌘S。首次选择位置，之后沿用当前标签的路径。⇧⌘S 另存为。「文件 → 全部保存」只列出有改动的标签，可取消勾选。中途取消或失败时不继续写后面的文件。

## 文件范围

空零件和独立草图可以保存为 .axis。在草图里保存已完成的线条和轮廓时，保留当前视角、工作状态和撤销记录。保存后取消草图属于一次新的改动。

本机生成且包含完整设计历史的零件与装配可在当前标签再次写入。已有装配按整套文件核对，文件变化或混入其他文件时停止替换。直接打开的外部装配涉及零件引用时另存整套文件。选择「恢复 AxisCAD 设计历史」会创建独立建模标签。仅导出几何、隐藏部分零件或取消内嵌历史时，请另存完整工程。原生格式范围见 [Mac 直写说明](Mac-Save.md)。

## 回归检查

使用装有 SP5 样件的 Apple 芯片 Mac。以测试配置编译后，设置 AXIS_SMOKE 为一个新建空目录，AXIS_SKETCHSAVE_TEST 为同一路径，运行测试程序。检查进程退出码、SKETCH SAVE PASS 和目录里的五张窗口图。系统保存窗另在正式工作区用新建测试文档检查。首次保存到空目录，修改尺寸后再按 ⌘S，并从同一路径重新打开。

对照 [SOLIDWORKS 2025 快捷栏](https://help.solidworks.com/2025/english/SolidWorks/sldworks/c_shortcut_bars.htm)、[确认角](https://help.solidworks.com/2025/english/SolidWorks/sldworks/c_accepting_features.htm)、[退出草图](https://help.solidworks.com/2025/English/Solidworks/sldworks/t_Exiting_Sketches.htm) 和 [保存](https://help.solidworks.com/2025/English/SOLIDWORKS/sldworks/c_file_save.htm)。这些检查只覆盖列出的交互，原生文件还需在 Windows SOLIDWORKS 内复核。
