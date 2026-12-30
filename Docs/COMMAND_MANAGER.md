# 自定义命令管理器

在建模窗口打开「工具 → 自定义…」。也可以右键单击命令管理器或选项卡，直接切换图标大小、选项卡或「使用带文字的大按钮」。

- 「工具栏」页可选择小、中、大三种图标，切换带文字的按钮或紧凑图标。单击左侧名称后按「上移」「下移」可改变顺序。至少保留一个可见选项卡。编辑草图时会临时显示「草图」。
- 「命令」页的左侧可按类别或名称搜索。右侧选择目标选项卡。双击左边的命令添加，双击右边的命令移除。也可以从左侧拖到右侧一条命令之前，或用上下按钮调整位置。
- 想随时改变量，可把「方程式」添加到「特征」的前几项。想恢复初始顺序，使用「重置此选项卡」或「重置全部」。点「确定」才会保存，取消保留原设置。显示设置保存在当前 Mac 用户的偏好中，工程文件不受影响。

窗口变窄时，放不下的整列按钮移入右侧双箭头菜单。Ctrl + Page Up 和 Ctrl + Page Down 按可见顺序切换选项卡。F10 隐藏或显示命令管理器。Mac 键盘没有独立 Page Up 和 Page Down 时，可用 Fn + ↑ 或 Fn + ↓ 输入对应键。

## 验收范围

从测试构建执行以下命令可检查布局序列化、损坏配置回退、拖放所用的插入逻辑、按列收纳、快捷键、窄窗口和设置面板截图。测试构建使用独立偏好域。脚本不会更改日常的工具栏排列或 D 键设置。

    output=$(mktemp -d "$PWD/.build/check-commands.XXXXXX")
    AXIS_SMOKE="$output" AXIS_TOOLBAR_TEST="$output" .build/AxisCAD.app/Contents/MacOS/AxisCAD

自动检查覆盖内置选项卡。当前没有任意新增、拆出或停靠工具栏窗口。操作参考 [SOLIDWORKS 2025 命令管理器](https://help.solidworks.com/2025/english/SolidWorks/sldworks/c_commandmanager.htm)和[自定义工具栏](https://help.solidworks.com/2025/English/Solidworks/sldworks/HIDD_CUSTOMIZE_TOOLBARS.htm)。
