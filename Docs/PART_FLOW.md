# 从新建零件到实体复核

| 样件 | 实际路径 | STEP 检查值 |
| --- | --- | --- |
| Plate | 新建零件，选上视基准面，画矩形，智能尺寸将宽度从 80 改为 90，拉伸箭头拖到 12，点顶面画圆，再拉伸切除，撤销、重做、保存重开 | 90 × 40 × 12 mm，通孔 Ø12，41842.831974 mm³ |
| Arc | 前视基准面，按 L 画连续直线，按 A 转相切圆弧，落点后接直线闭合，拉伸、保存重开 | 四分之一圆弧 R10，厚 10 mm，2785.398163 mm³ |
| Circle | 右视基准面，按 C，在左栏选周边圆，指定三点，改半径到 12，再加中点构造线，拉伸、保存重开 | Ø24 × 10 mm，4523.893421 mm³ |

连续画线时，将指针从端点移开再移回也可切换相切圆弧。独立圆弧仍可从草图工具栏选择。无限长度线作为构造线，不参加拉伸。Ctrl+8 正视，F9 切换左栏，F10 切换工具栏，Ctrl+B 在草图中重建。功能键被 macOS 用作媒体键时可同时按住 Fn。

原版交互参考 [直线和圆弧自动切换](https://help.solidworks.com/2025/english/SolidWorks/sldworks/t_Autotransitioning.htm) 和 [圆属性管理器](https://help.solidworks.com/2025/English/Solidworks/sldworks/HIDD_DVE_SKETCH_CIRCLE.htm)。

## 重跑测试

在源码目录执行以下命令，构建目录使用临时位置。FreeCAD 用于独立检查 STEP。

```sh
export AXIS_BUILD="$(mktemp -d)"
export AXIS_FLOW_TEST="$AXIS_BUILD/testUI"
bash build.sh test
/Applications/FreeCAD.app/Contents/Resources/bin/python Tests/checkPartFlow.py "$AXIS_FLOW_TEST"
```

测试在隔离的 AppKit 窗口派发点击，悬停交给草图视图，按键交给应用快捷键处理器。保存、重开和 STEP 导出直接使用临时路径，不覆盖用户文件。另测 940 点窗口、非拉丁字符按键、无限长构造线、斜视时原点与草图投影的对齐。未覆盖系统文件选择器、硬件键盘映射和全部插件。
