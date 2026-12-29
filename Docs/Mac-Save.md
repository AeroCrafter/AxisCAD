# 在 Mac 上保存 SOLIDWORKS 零件和装配体

**实验功能。** 可以在 Mac 上完成写入、读取和恢复 AxisCAD 的设计记录。SOLIDWORKS 2025 的打开、强制重建、特征编辑和另存仍待实机验证。请保留设计原件，勿将本次输出作为唯一生产文件。

## 保存与继续设计

1. 首次使用时，在建模标签中选择「文件 → SOLIDWORKS 写入设置 → 选择本机 2025 SP5 教程样件」，指定个人安装目录中的 `samples/tutorial`。旧版只导入过五个样件的用户需再选一次，补齐导入实体样件。应用按文件摘要核对样件，仓库和发行包均不包含厂商文件。
2. 按 ⌘S 或 ⌘⇧S，系统保存窗会自动选中 SOLIDWORKS 零件或装配体。也可以在「文件格式」中改选 AxisCAD 工程或 STEP。零件使用新文件名，装配体使用新文件夹名。程序按当前文档生成一个 .SLDPRT，或生成同名 .SLDASM 和 P00001.SLDPRT 等引用零件。拷贝装配体时请移动整个目录。
3. 所有组件可见时，默认勾选「内嵌 AxisCAD 设计历史、配合和配置」。按 ⌘O 打开刚才的零件或装配体主文件，选「转换 → 恢复 AxisCAD 设计历史…」，或右键点文档标签选择恢复。在新标签中改尺寸、配合并重建。试试将 80 × 42 × 8 mm 底板的中心通孔从 12 mm 改为 16 mm。
4. 在新装配体按 ⌘I，选择刚保存并内嵌历史的 .SLDPRT。程序在独立内核中重建可见实体并作为零部件插入，无须同名 STEP。插入的实体是独立副本。
5. 对外分享前可取消内嵌。历史包含原始特征、抑制项、配置以及工程引用的资产，可能含有不想分享的数据。隐藏或隔离部分组件时只导出可见几何，不内嵌整份工程。样件的作者、单位、非活动配置和部分显示设置可能保留。另一个应用重新保存可能移除内嵌记录。

本机写入使用应用自带的写入器和 Python 3.11 或更新版本，支持 FreeCAD 自带解释器。不需要联网、Windows 或转换服务，写入过程不经过 STEP。打开他人制作的 SOLIDWORKS 文件并修改已有参数的操作见[原件说明](Native-SOLIDWORKS.md)。

## 文件里保存了什么

| 对象 | 保存方式和适用范围 |
| --- | --- |
| 基本拉伸 | 轴对齐长方体、原点 Z 轴圆柱和同轴圆管可沿用样件的简单拉伸数据。单个零件须从 XY 平面向上拉伸才能使用此路径。 |
| 其他单壳实体 | 生成导入实体 Imported1。支持平面轮廓、开槽、倒角和两端有完整圆边且与平面相接的圆柱面，例如通孔。复杂特征不会在 SOLIDWORKS 中逐项生成草图、孔和倒角。 |
| 其他曲面 | 默认拒绝需要近似的几何。主动勾选允许分面后才可用平面近似，例如圆角。相对体积误差超过 0.5% 时停止。体积校验不能保证局部尺寸或公差，分面结果不适用于加工。 |
| 装配 | 按可见实体写一层组件和当前放置位置，每个组件输出一个文件。已独立检查 3、7、12、32 件的引用，仍受短引用表、显示数据量和单件拓扑限制。没有写入新建装配的原生配合求解记录，分层结构和运动自由度需单独核对。 |
| 设计历史 | 完整导出可内嵌最多约 24 MiB 的 AxisCAD 工程，保存在主文件内，无须附加 .axis。只有 AxisCAD 识别这份工程。恢复时会检查活动几何、配合、组件引用和子文件内容，检测到更改或缺件时停止。 |

零件要求一个闭合实体和一个外壳，含游离曲线、内腔壳或多个实体时会停止。组件短引用表最多容纳 4,092 项，导入实体须少于 32,767 个面和 250,000 个网格三角形。这些是保护性上限，大模型可能更早触及文件或内存限制。程序会提示校验错误，拒绝覆盖同名文件。STEP 和[其他写入方式](../Bridge/README.md)可单独选择。

## 可选的配合重建宏

完整装配包含配合时可主动勾选「附带 SOLIDWORKS 配合重建宏」。另存的 `RestoreMates.swb` 尚未在原版运行验证。宏不会自动启动或保存文件。它尝试用局部坐标、面积及半径识别唯一选面，再调用 [AddMate5](https://help.solidworks.com/2025/English/api/sldworksapi/SolidWorks.Interop.sldworks~SolidWorks.Interop.sldworks.IAssemblyDoc~AddMate5.html) 创建重合、同心、平行、垂直、距离或角度配合，最多 120 项。质心距离、模糊选面或无法解析的组件会导致失败。

仅在检查过宏内容后，打开导出装配的**测试副本**，完全解析全部组件，按 [SOLIDWORKS 宏说明](https://help.solidworks.com/2025/english/SolidWorks/sldworks/c_recording_playing_macros.htm) 手动运行。失败时可能已添加部分配合，请丢弃副本的修改。成功提示后仍需检查方向、距离、冲突、固定状态和自由度，再决定是否另存。

## 样件和独立验证

| 相对路径 | 用途 |
| --- | --- |
| `api/testpart100.sldprt` | 矩形拉伸 |
| `api/AdvancedMates/part1.sldprt` | 圆柱 |
| `assemblyvisualize/shaft washer.sldprt` | 圆管 |
| `motionstudies/valve_guide.sldprt` | 导入实体 |
| `routing/electrical/top_assy.sldasm` | 一件装配 |
| `api/assem20.sldasm` | 多件装配 |

只接受通过校验的样件，安装到 `~/Library/Application Support/studio.aerocrafter.AxisCAD/Native2025/SP5`。请勿把样件、个人模型、安装文件或反编译材料提交到仓库。

- `Sources/NativeShapes.hpp` 用 Open CASCADE 检查实体和解析曲面。通用路径复制形状再离散化，保留可识别的精确圆柱参数。
- `Resources/SWBody2025.py` 合并共面区域，构造面、环、边和顶点，检查有向边、闭合性和体积，再写入 Parasolid 实体。`SWComponents2025.py` 更新活动组件表、引用、位置和显示记录。`SWArchive2025.py` 重建变化后的目录偏移、长度和 CRC。
- 在源码根目录运行 `python3 -B Tests/test_native2025.py`。没有样件时仅运行输入检查。运行 `bash build.sh test` 后可用 `AXIS_TEST_NATIVE_2025=1 python3 Tests/Agent.py .build/AxisCAD.app` 验证导出接口。在测试构建中设置 `AXIS_SMOKE` 为新的绝对输出目录，同时设置 `AXIS_TABS_TEST=1` 和 `AXIS_NATIVE_ROUNDTRIP=1`，可测试应用内保存、恢复和尺寸修改。单独设置 `AXIS_SMOKE` 为新目录及 `AXIS_SAVE_DIALOG_TEST=1` 可检查原生保存窗、格式切换、取消、保存、重开和插入装配体。测试在第二次弹出系统保存窗时等待点击「保存」。
- 可使用 [solidworks-converters](https://github.com/blussyya/solidworks-converters) 的 `brep --volume` 独立核对拓扑、体积，并与 Open CASCADE 源实体比较。原软件验收时需要确认无修复打开、引用全部指向随附文件、修改尺寸及强制重建后形状正确、另存重开后配合仍可求解。
