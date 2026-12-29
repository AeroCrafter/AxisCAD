# 在 Mac 上保存 SOLIDWORKS 零件和装配体

**实验功能。** 支持下表内的实体。已在 Mac 上检查文件结构、精确体积、显示网格和组件位置。尚未在 SOLIDWORKS 2025 中验证能否无修复打开、重新生成和修改尺寸。请保留源工程，暂勿把结果作为唯一的生产文件。

| 当前建模文档 | 保存结果 | 几何范围 |
| --- | --- | --- |
| 零件 | 一个 .SLDPRT | 一个轴对齐长方体，或绕 Z 轴的圆柱、同轴圆管。底面在 XY 平面，沿正 Z 拉伸。圆形截面中心为原点。 |
| 装配体 | 新文件夹，含同名 .SLDASM 以及 P00001.SLDPRT 等引用 | 一至两个上述形状的组件，可分别平移。只保存当前可见位置。 |

不保留 AxisCAD 的设计历史、配合、运动自由度或渲染材质。模板可能保留教程文件的历史记录、非活动配置、作者、单位或显示设置。已有 SOLIDWORKS 文件的查看和属性另存使用[另一条路径](Native-SOLIDWORKS.md)。

## 使用

1. 如果未安装样件，在建模标签中选择「另存为 → 选择本机 2025 SP5 教程样件」，打开自己的 SOLIDWORKS 2025 SP5 的 `samples/tutorial` 目录。应用会逐个校验下方列出的文件并复制到本机。仓库和发行包不含这些文件。
2. 新建零件，在 XY 平面画 80 × 40 mm 矩形，向上拉伸 8 mm。按 ⌘S 或 Ctrl+S，选新文件名。装配体请选新文件夹名。只保存显示中的组件，拷贝装配体时保留整个目录。
3. 按 ⌘O 检查生成的文件。按需选「存储可编辑工程副本」保存 AxisCAD 历史。孔阵列、倒角、放样、曲面等暂不支持的几何会停止写入。可另选 STEP 或[可选写入端](../Bridge/README.md)，程序不会自动切换格式。

Mac 直写使用应用自带的写入脚本与本机 Python 3.11 或更新版本。支持 FreeCAD 自带解释器。保存时不调用 Windows、网络服务或商业转换器，不经 STEP 转换。CLI 和 MCP 的 `export` 默认按文档类型走同一条路径。

## 模板与验证

| 需要的相对路径 | 用途 |
| --- | --- |
| `api/testpart100.sldprt` | 矩形拉伸 |
| `api/AdvancedMates/part1.sldprt` | 圆柱 |
| `assemblyvisualize/shaft washer.sldprt` | 圆管 |
| `routing/electrical/top_assy.sldasm` | 一件装配 |
| `api/assem20.sldasm` | 两件装配 |

样件位于本机 `~/Library/Application Support/studio.aerocrafter.AxisCAD/Native2025/SP5`。只接受已验证的文件摘要。同名但不同版本的文件不会套用现有布局。

- `Sources/NativeShapes.hpp` 在 Open CASCADE 中检查实体数、面型、轴向、体积和表面积，避免用包围盒替代带孔零件。
- `Resources/Native2025.py` 沿用已知拓扑，按米写入 Parasolid 分区、相关草图和拉伸数据、包围盒、显示网格及缩略图。装配文件还更新活动实例、组件变换和引用。各压缩块保留原有位置，更新本地记录与目录的长度和 CRC。新内容超出原有记录空间时会取消保存。
- 写入后重新读取实体尺寸、网格和组件变换，比较实际落盘字节。通过后才移入目标位置。文件已存在时会拒绝覆盖。

在源码目录运行 `python3 -B Tests/test_native2025.py`。未安装样件时只运行拒绝无效输入的测试。运行 `bash build.sh test` 后，可用 `AXIS_TEST_NATIVE_2025=1 python3 Tests/Agent.py .build/AxisCAD.app` 验证应用内的本机导出。

独立检查可以使用 [solidworks-converters](https://github.com/blussyya/solidworks-converters) 的 `brep --volume` 检查拓扑和精确体积。验收还需在原软件检查引用是否只指向随附文件、强制重建前后的形状、孔径和尺寸，以及另存后重新打开的结果。请勿把厂商文件、个人模型或反编译材料提交到仓库。
