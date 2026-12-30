# AxisCAD 的 Mac 键盘与鼠标

在绘图区使用快捷键。Windows 的 Ctrl 对应 Mac 的 ⌘ Command，Alt 对应 ⌥ Option，Shift 对应 ⇧。原有 Control 组合仍可用。文本输入框保留编辑快捷键。设置仅影响 AxisCAD。

## 键盘

| 操作 | Windows 键位 | Mac 键位 |
| --- | --- | --- |
| 前、后、左、右、俯、仰视 | Ctrl + 1 至 6 | ⌘1 至 ⌘6 |
| 等轴测、正视于 | Ctrl + 7、8 | ⌘7、⌘8 |
| 方向、视图选择器 | 空格、Ctrl + 空格 | 空格、⌥空格 |
| 旋转、每次旋转 90° | 方向键、Shift + 方向键 | 方向键、⇧ 加方向键 |
| 平移、滚转 | Ctrl + 方向键、Alt + 左右键 | ⌘ 加方向键、⌥ 加左右键 |
| 适合窗口、缩小、放大 | F、Z、Shift + Z | F、Z、⇧Z |
| 新建、打开、保存、另存为、关闭文档 | Ctrl + N、O、S、Shift + S、W | ⌘N、⌘O、⌘S、⇧⌘S、⌘W |
| 撤销、重做 | Ctrl + Z、Y | ⌘Z、⌘Y 或 ⇧⌘Z |
| 全选、重绘 | Ctrl + A、R | ⌘A、⌘R |
| 重建、强制重建 | Ctrl + B、Q | ⌘B、⇧⌘B，当前均重算整个模型 |
| 下一个、上一个文档 | Ctrl + Tab、Ctrl + Shift + Tab | ⇧⌘]、⇧⌘[，也可用 ⌃Tab、⇧⌃Tab |
| 上一个、下一个命令选项卡 | Ctrl + Page Up、Page Down | ⌘ 加 fn ↑、fn ↓ |
| 删除 | Delete | ⌫ 或 fn ⌫ |

⌘Q、⌘Tab 和 ⌘空格分别留给退出应用、切换应用和聚焦搜索。F5、F6、F9、F10、F11 在部分 Mac 键盘上需要按住 fn。S 调出快捷栏，L 画线，C 画圆。D 沿用「设计 → D 直接打开快捷尺寸」的选择，⇧D 始终可用。

## 鼠标

| 动作 | 响应 |
| --- | --- |
| 中键拖动 | 旋转模型。工程图中平移 |
| ⌘ 或 Control 加中键 | 平移 |
| ⇧ 加中键 | 向上放大，向下缩小 |
| ⌥ 加中键 | 在屏幕平面内滚转 |
| 单击中键选一点，再按住中键拖动 | 绕标记位置旋转一次。建模时可选顶点和直边 |
| 双击中键 | 保持视角，整屏显示 |
| 滚轮向前推、往回拉 | 缩小、放大。⇧ 加滚轮加速 |
| 左键单击、⌘ 加单击 | 选择、加选或取消选择 |
| 从空白处向右拖、向左拖 | 框住才选、相交也选 |
| 右键单击 | 当前对象或命令的菜单 |
| 右键向上、下、左、右划过图标 | 模型中切换俯、仰、左、右视。草图中调用智能尺寸、边角矩形、直线、圆 |

在「工具 → 选项 → 鼠标」可调整旋转速度、反转滚轮方向、绕屏幕中心缩放，也可关闭直接拖动零部件。

- **草图**　连续点选画一条链。双击或右键选「结束链」后点新起点继续。按住左键拖出单独线段。按住 ⌘ 或 Control 临时关闭自动几何关系。Esc 退出工具。框选本身保留参数，删除选中的局部边会将对应轮廓转成线段或曲线。
- **可编辑装配**　左拖自由零部件移动，右拖旋转，⌘ 加左拖复制，⌥ 加右拖使用视图手势。拖动一次可撤销一次。固定件和有配合的零部件不做自由拖动。调整约束位置请编辑配合。
- **直接打开 SLDPRT 和 SLDASM**　可在三维显示网格上选择、框选、隔离、转动和缩放。⌘8 采用拾取处的网格法向。框选以实例的投影包围框近似判断。移动视角不会写回文件。仅含静态预览的文件没有三维操作。

参考 [SOLIDWORKS 中键操作](https://help.solidworks.com/2025/english/SolidWorks/sldworks/r_Middle_Mouse_Button.htm)、[草图绘制模式](https://help.solidworks.com/2025/english/SolidWorks/sldworks/c_Sketch_Modes.htm)、[快捷键](https://help.solidworks.com/2025/english/SolidWorks/sldworks/c_time_saving_keyboard_shortcuts.htm)和 [Mac 键盘快捷键](https://support.apple.com/zh-cn/102650)。

## 窗口回归

先用 `bash build.sh test` 构建测试版。可用环境变量 `AXIS_MOUSE_FILE` 和 `AXIS_MOUSE_ASSEMBLY` 分别指定本地零件与装配体。省略时只检查内置工程、草图与工程图。

```sh
mkdir -p .build/mouse-test
AXIS_SMOKE="$PWD/.build/mouse-test" AXIS_MOUSE_TEST=1 .build/AxisCAD.app/Contents/MacOS/AxisCAD
```
