# Mac 本地查看与属性副本

按 ⌘O 或 Ctrl+O，可以同时选择多个 .SLDASM、.SLDPRT 和交换文件。每个文件在顶部独立的标签内打开，重复打开会定位到已有标签。Ctrl+Tab 切换，Ctrl+Shift+Tab 反向切换，⌘W 或 Ctrl+W 关闭当前标签。切换时保留建模历史、草稿和选中项。

## 选择查看或建模

- 打开原件时，点「三维」查看保存的显示网格和装配位置。点左侧零件可单独查看。「原图」显示内嵌预览。沿用原文件隐藏和压缩状态，界面使用统一着色。显示几何不能恢复特征树、精确曲面或装配配合。
- 装配体缺少独立的网格目录时，本地读取器沿实例树组合刚体变换，复用相同零件的显示几何。先查内嵌零件和同目录引用，再查装配体内与文件名及尺寸对应的显示数据。未解析的引用会显示数量。选择「查找引用」可指定其他本机目录。存在歧义的引用不自动选择。
- 要编辑实体，点「导入同名 STEP 实体」。应用在原件目录查找同名 .STEP 或 .STP，装配体还会查找上一级目录。找不到唯一匹配时可手动选择。实体另开标签，不更改原件。文件名相符无法保证设计修订相同，请核对模型和尺寸。
- 在装配体按 ⌘I 插入原生文件时，应用使用同名 STEP 作为零部件。没有配套实体时会提示选择交换文件。

## 保存

在原生标签中，⌘S 默认保存同格式副本。未编辑时逐字节复制并校验，修改已有属性后会重新读取和核对。请用新文件名，装配体建议保存在原目录，保留引用文件。修改过的副本应在原软件复核。

建模标签中的几何改动需要单独导出。默认零件为 .SLDPRT，装配体为 .SLDASM，并附带引用的 .SLDPRT。简单拉伸件与一至两件装配支持[实验性 Mac 直写](Mac-Save.md)。可选 Windows 写入端见[设置说明](../Bridge/README.md)。保存 .axis 副本可以保留 AxisCAD 的编辑历史。

## 集成验证

应用内嵌的 Resources/StepRelayNative.pyz 由 StepRelay 的 Native/pack.py 构建。归档内是 Python 源码和许可文本。运行时使用本机 Python 3.11 或更新版本，优先检查 /usr/local/bin、/opt/homebrew/bin，再检查 FreeCAD 自带解释器。模型不上传到网络。

在含 StepRelay Native 的检出目录执行以下命令。第一次打包会获取固定版本的开源依赖。测试使用含有 Description 属性的可信副本。重新打开异地副本时，把所有必要引用存放在末尾指定的目录内。

```sh
python3 Native/pack.py .build/native-cache .build/StepRelayNative.pyz
python3 Native/test_roundtrip.py .build/StepRelayNative.pyz sample.SLDASM ./Parts
```

读写测试比较所有实例的网格、装配位置、可见性、配置和源文件摘要，并测试拒绝覆盖及过期输入。手动测试还要检查原图、单独查看、显示隐藏件、还原视角和属性另存为。未测试版本不要替换原件。


在登录的 Mac 桌面中用测试构建验证多标签切换。若要验证实际原件，可额外设置 AXIS_NATIVE_PART、AXIS_NATIVE_ASSEMBLY 两个环境变量，分别指向带有同名 STEP 的零件和装配体。AXIS_NATIVE_LARGE 可指定第三个只验证显示的装配体。测试保留原件，副本校验后会删除。

```sh
bash build.sh test
test_output="$(mktemp -d)"
AXIS_TABS_TEST=1 AXIS_SMOKE="$test_output" .build/AxisCAD.app/Contents/MacOS/AxisCAD
```
