# Mac 本地查看与属性副本

从「文件 → 打开项目或模型」选择 SLDASM 或 SLDPRT。查看窗口与建模工程相互独立。点「原图」可对照内嵌预览。三维视图使用文件保存的显示网格和装配变换，统一着色，不重建曲面或配合。缺失的引用会计数。把零件保存在原目录结构中，或用「查找引用」选择本地目录。存在歧义的同名引用会保留为缺件。

在「属性」中修改已有属性，点「属性另存为」。选择同一扩展名的新文件，优先放在原装配体旁。引擎会检查源文件摘要、属性读回和变更的数据流。原软件兼容性须单独验证。几何和配合不写回，未改变现有建模工程的导出路径。

## 集成验证

应用内嵌的 Resources/StepRelayNative.pyz 由 StepRelay 的 Native/pack.py 构建。归档内是 Python 源码和许可文本。运行时使用本机 Python 3.11 或更新版本，优先检查 /usr/local/bin、/opt/homebrew/bin，再检查 FreeCAD 自带解释器。模型不上传到网络。

在含 StepRelay Native 的检出目录执行以下命令。第一次打包会获取固定版本的开源依赖。测试使用含有 Description 属性的可信副本。重新打开异地副本时，把所有必要引用存放在末尾指定的目录内。

```sh
python3 Native/pack.py .build/native-cache .build/StepRelayNative.pyz
python3 Native/test_roundtrip.py .build/StepRelayNative.pyz sample.SLDASM ./Parts
```

读写测试比较所有实例的网格、装配位置、可见性、配置和源文件摘要，并测试拒绝覆盖及过期输入。手动测试还要检查原图、单独查看、显示隐藏件、还原视角和属性另存为。未测试版本不要替换原件。
