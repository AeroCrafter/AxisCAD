# 在 Mac 上查看装配体和编辑副本

按 ⌘O 或 Ctrl+O，可以同时选择多个 .SLDASM、.SLDPRT 和交换文件。每个文件在顶部独立的标签内打开，重复打开会定位到已有标签。Ctrl+Tab 切换，Ctrl+Shift+Tab 反向切换，⌘W 或 Ctrl+W 关闭当前标签。切换时保留建模历史、草稿和选中项。

## 选择查看或建模

- 打开原件时，点「三维」查看保存的显示网格和装配位置。点左侧零件可单独查看。「原图」显示内嵌预览。初始视图会参考原件的朝向，自动调整俯角和缩放。
- 装配体缺少独立的网格目录时，本地读取器沿实例树组合刚体变换，复用相同零件的显示几何。优先读取装配内与文件名、局部尺寸相符的显示数据。没有匹配时查内嵌零件和同目录引用。未解析的引用会显示数量。选择「查找引用」可指定其他本机目录。存在歧义的引用不自动选择。
- 要编辑实体，点「导入同名 STEP」。应用在原件目录查找同名 .STEP 或 .STP，装配体还会查找上一级目录。找不到唯一匹配时可手动选择。实体另开标签，不更改原件。文件名相符无法保证设计修订相同，请核对模型和尺寸。
- 在装配体按 ⌘I 插入原生文件时，应用使用同名 STEP 作为零部件。没有配套实体时会提示选择交换文件。

## 颜色、贴图与配合

- 支持的显示缓存会保留面、实体和零件的颜色，读取透明度、自发光、法线、边线与可用的纹理坐标。隐藏件可以切换显示。压缩引用不参与装配。旧缓存缺少对应记录时会回退到普通网格。
- 保留原始贴图文件名。应用先在模型目录查找，再查「查找引用」指定的目录和本机 `~/Library/Application Support/AxisCAD/Textures`。只按文件名匹配，不访问文档内的绝对路径。缺图时仍可查看几何。
- 支持 JPG、PNG 和未压缩的 32 位 XRGB DDS 法线贴图。对于没有保存 UV 的法线贴图，按文件中的尺寸在零件局部平面投影。灯光、表面反射、程序材质和部分显示状态覆盖可能与 SOLIDWORKS 不同。需要核对保存时画面时切换到「原图」。
- 安装了 StepRelay Native 的可选本地工具时，「配合」可查看识别出的约束和参与件，「特征」可查看草图和尺寸记录。它们只供查看。含独立显示目录的装配体若有关联件尺寸差异，可切换「使用装配缓存」比较。
- 右键有本地引用的零件，选「打开零件与特征」或「编辑实体副本…」。后者使用独立的 sld2step 转换器，校验几何后另存 .axis 工程。原生历史、配合和材质不会随 STEP 自动重建。显示网格不能用于判定公差。

## 保存

在原生标签中，⌘S 默认保存同格式副本。未编辑时逐字节复制并校验，修改已有属性后会重新读取和核对。请用新文件名，装配体建议保存在原目录，保留引用文件。修改过的副本应在原软件复核。

建模标签中的几何改动需要单独导出。默认零件为 .SLDPRT，装配体为 .SLDASM，并附带引用的 .SLDPRT。简单拉伸件与一至两件装配支持[实验性 Mac 直写](Mac-Save.md)。可选 Windows 写入端见[设置说明](../Bridge/README.md)。保存 .axis 副本可以保留 AxisCAD 的编辑历史。

## 集成验证

运行 `python3 -B Tests/test_sw_appearance.py` 验证显示缓存、材质继承、贴图查找和视图方向。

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
