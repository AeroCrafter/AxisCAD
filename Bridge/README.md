# AxisSW24Host

AxisCAD hands a part or assembly to your own licensed Windows copy of SOLIDWORKS. The host imports checked STEP geometry, saves native files, closes them, and reopens them to verify the bodies, fixed placements and component references. Mac-side tests exercise the protocol. Live Windows verification remains open.

## 准备

使用 64 位 Windows、.NET Framework 4.8 和已授权的桌面 SOLIDWORKS 2024 或 2025。设置默认零件和装配模板，保存并关闭所有打开的文档。请只处理自己生成的模型。

使用 .NET 8 SDK，在本目录运行以下命令。构建使用锁定依赖，程序采用内嵌互操作类型。

~~~sh
dotnet restore --locked-mode
dotnet build -c Release --no-restore
~~~

输出位于 `bin/Release/net48/`。保留 `AxisSW24Host.exe` 和同目录的配置文件。程序不提供 SOLIDWORKS 或其许可证。

## 共享目录直写

1. 在 Windows 打开 SOLIDWORKS，再运行 AxisSW24Host。选择一个新的空目录。这个目录应只允许你写入，且两台机器都能访问。确认后让该工作站保持空闲。
2. 在 Mac 按 ⌘S 或 Ctrl+S。点「连接写入端」，选同一个目录。确认文档类型和可见实体数量，点「保存」。同一个应用会话内的后续保存可直接选目标位置。用「另存为」更改连接。
3. 零件写为一个 .SLDPRT。装配体写成一个新文件夹，内含同名 .SLDASM 及全部编号的 .SLDPRT。请复制整个文件夹，保留引用件名称。现有文件不会被替换。
4. 等 Mac 提示写入并校验成功后再退出。在 Windows 控制台空闲时按 Q。若中断，在共享目录对应的 AX-… 子目录检查 failed.txt 或 complete.txt 和 Native2024 / Native2025。

## 没有共享目录

1. 在 Mac 点「准备转换包…」。把整个文件夹复制到 Windows。AxisConvert.txt 是清单，P00001.STEP 等是待处理的几何文件。
2. 将文件夹拖到 **0.7 或更高版本**的 AxisSW24Host.exe 上。核对路径并确认。程序只处理一次，不启动目录监听。
3. 成功后取回 Native2024 或 Native2025 文件夹。零件文件为 P00001.SLDPRT，装配主文件为 Axis_Set.SLDASM。转换包本身不能作为原生文件交付。

## 输出与限制

- 仅写出当前配置的可见实体。爆炸显示不影响坐标。多实体零件合并为一个产品，装配体按可见零部件分件。曲面、曲线需另存 STEP。
- 原生件内是导入实体，装配体组件位置固定。草图、配合关系和特征历史仍属于 Mac 工程。这里不生成 SLDDRW。
- 共享目录使用有时效的会话标记，任务清单和完成回执最后发布。两端核对 SHA-256、数量与版本。离线模式只接受用户明确指定的转换包。请勿使用公用可写目录、第三方发来的任务或互联网同步目录。
- 处理过程中临时关闭 3D Interconnect 和将多实体拆分为装配的选项。退出和失败分支会尝试恢复设置。若强制中断，请复查 [SOLIDWORKS 导入设置](https://help.solidworks.com/2024/English/api/swconst/FileOpenOptionsGeneral.htm)。
- Windows 验收可用「法兰安装板」和「定位轴装配」。分别测试一次直写和离线转换。将结果复制到新目录，断开共享目录，在空会话中打开副本。检查一件或两件、轴径 13.8 mm、底板 70 × 44 × 5 mm、总高 28 mm、引用位置和固定状态，并核对导入设置。欢迎在 [GitHub](https://github.com/AeroCrafter/AxisCAD/issues/new/choose) 报告版本、服务包与测量结果。
