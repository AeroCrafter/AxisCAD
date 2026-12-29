# Contributing to AxisCAD

Start with [the workflow checklist](Docs/WORKFLOWS.md). A useful issue starts with a blank document or one of the built-in samples, lists each click or key, and gives a measurable expectation. Issues and pull requests can be written in English or Chinese.

1. Anyone may contribute. Read [LICENSE](LICENSE) and [NOTICE](NOTICE). By submitting a contribution for inclusion, you offer it under the PolyForm Noncommercial License 1.0.0. You retain your copyright. Only submit material you have the right to share on those terms.
2. Fork the repository, create a branch, and reproduce the issue. Keep models, application bundles, SDKs, proprietary assets, screenshots of third-party products, absolute personal paths and credentials out of commits.
3. Make one reviewable change. Keep millimetres as the geometry unit, validate input before rebuilding, and retain the last good model when a feature fails. New persisted fields need a compatible decoder or a migration test.
4. Run `bash build.sh test` on Apple silicon in a logged-in graphical session. Run `bash build.sh` for the application without the smoke driver. Describe untested behavior explicitly. For interaction changes, include before and after images of AxisCAD and reproduce at both 940 × 650 and 1360 × 862.
5. Open a pull request describing how another contributor can verify the change. If you cannot build locally, documentation, translations and small reproductions are welcome.

## Work on the current version

Start from the latest `main`. Keep one source checkout per change. Coordinate concurrent edits to shared files before integration. Do not modify or commit versioned app bundles. Run `AXIS_BUILTIN_ICONS=1 bash build.sh test` for public screenshots. Project source includes its own artwork. Keep private themes, extracted resources and decompiled material out of issues, patches and screenshots.

## 从哪里开始

- **文档与交换**。参考 `NewFile.swift`、`Documents.swift` 和 `Send.swift`。Windows 验收见 [Bridge](Bridge/README.md)。请区分模拟回执与真实文件。
- **装配与渲染**。参考 `Components.swift`、`Constraints.hpp`、`Finishes.swift` 和 `Viewport.swift`。更改外观后须验证选面、撤销和重开。

- **熟悉 SwiftUI**。看 `Sources/CommandBar.swift` 和 `Sources/Workspace.swift`。从命令按钮追到 `Studio.trigger`。
- **了解参数化建模**。在 `Sources/Workflow.swift` 搜索 `resolveSketch`，再看 `Studio.rebuild` 怎样把有序特征送进内核。改动前后分别测量一次体积。
- **学习几何算法**。看 `Sources/Kernel.mm` 的 `Plane`、`profile`、`makeShape` 与 `tessellate`，对照 `Tests/KernelTests.mm` 的解析解。
- **改交互**。输入事件从 `Shortcuts.swift`、`Viewport.swift` 和 `Sketch.swift` 进入。测试输入焦点、取消、撤销、重做，以及保存后重新打开。

欢迎所有人贡献。请用自制的最小模型描述问题。不要上传工作项目、未授权图标、厂商程序或安装包。提交贡献表示你有权按 PolyForm Noncommercial 1.0.0 授权，并同意以此许可提交。贡献者保留各自的著作权。
