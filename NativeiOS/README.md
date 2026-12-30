# Mono Dash · 原生 iOS 26 测试目标

这是 Mono Dash 的独立 SwiftUI/UIKit 目标，不替换 Flutter 的 iOS/Android 目录，不是上游正式发行版。界面使用系统导航、标签栏、表单、选单和表格，终端使用 SwiftTerm UIKit；没有 Flutter、网页或仿玻璃绘图层。上游项目和本目标共同遵守仓库根目录的 GNU GPL v3，保留原图标、Widget 与作者归属。SwiftTerm 与 RevenueCat 使用 MIT 许可证；间接依赖 swift-png、h、swift-argument-parser 的 Apache 许可证与上游声明也随包附上；App 的「设置 → 关于与许可证」可离线查看完整文本。

在 macOS 安装 Xcode 26 与 XcodeGen，在本目录运行 `xcodegen generate`，打开 `MonoNative.xcodeproj`，选择 `MonoNative`。无需安装 Apple SDK 也可用 Swift 6.2 + Python 3 运行 `bash Tools/portable.sh`，检查实际复用的编解码、数据转换及字段约束；这不验证 UI。完整测试要求 iOS 26 模拟器，`bash Tools/ci.sh` 使用仅监听回环地址的合成 1Panel 测试服务。没有连接用户真实服务器。CI 分别运行原生 iPhone 模拟器测试和 arm64 iPhone 设备编译；只有两者及可移植测试均通过，才生成供下载的无签名 IPA 构建产物。仅有源码映射、编译成功或合成服务通过，不代表所有真实面板都已验证。这里不创建 Release。

**签名/侧载**：设备需 iOS 26.0+。独立 bundle ID 不会读取另一 App 的钥匙串，须重新输入 API 密钥或导入已授权备份。Widget/Live Activity、应用组与 iCloud KVS 取决于实际开发团队、描述文件、重签工具和系统授权；本分支不能替其他开发者签名或复用其 App Store 购买。无签名 IPA 需自行合法签名。对于内网，自签证书请先安装并信任自己的 CA，不会忽略证书错误。

**密码与数据**：API 密钥写入设备钥匙串，不进入普通服务器资料 JSON。服务器响应中涉及写操作、终端、删除或重启的部分不要在生产服务器上练习；首次试用推荐专用临时面板和备份。项目包含英文/中文的上游资源；本原生移植测试分支的翻译和功能对照以实测为准。


**逐项对照（不是验收报告）**：[主页/导航](Tools/audit-home.md) · [文件与终端](Tools/audit-files.md) · [容器/主机](Tools/audit-operations.md) · [网站/数据库/应用](Tools/audit-services.md) · [系统管理](Tools/audit-system.md) · [偏好/同步/Apple 集成](Tools/audit-preferences.md)。各份对照记录原版操作、原生入口以及仍须真实面板或签名设备验证的项目。普通管理页不使用 WebView；从数据库工具打开外部 phpMyAdmin、Adminer 或 pgAdmin 时，显示的是系统 Safari 视图。

**构建插件**：SwiftTerm 在构建时从它自身的 Git 状态和 terminfo 表生成两个 Swift 文件。本机 Xcode 首次会询问是否信任 `SwiftTermBuildInfoPlugin`；仅当版本是本项目锁定的 `2ac12e98…` 时确认。临时 CI 逐个核对固定修订、插件、生成器和输入文件，只批准这一项；升级依赖必须重新审核，没有关闭 Xcode 的插件验证。
