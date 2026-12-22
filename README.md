# skynet

基于 SwiftUI 的 iOS 17+ / macOS 14+ 客户端，可用于管理节点和订阅、测试延迟、编辑配置及验证分流规则。工程和共享 Scheme 沿用 `SkyRocket` 名称。

## 在 Xcode 中运行

1. 在 Mac 上安装支持目标系统的 Xcode，直接打开仓库根目录的 `SkyRocket.xcodeproj`，无需先安装 XcodeGen。
2. 选择 `SkyRocket` Scheme 和 iOS 模拟器或 **My Mac**，按 `⌘R` 运行。按 `⌘U` 运行 `SkyRocketTests` 单元测试。
3. 在首页点击 **+**，选择 **Import URI / Batch Paste** 导入节点，或用 **Add Subscription URL** 添加订阅。内置节点仅为示例，不提供代理服务。
4. 在配置页的 **Test Rule Match** 中输入域名或 IP，即可查看匹配的规则和策略，无需开启隧道。

仅在修改 `project.yml` 后需要用 XcodeGen 重新生成工程：在仓库根目录运行 `xcodegen generate`。

## 真机调试与限制

- 连接 iPhone 并开启开发者模式。在 Xcode 的 **Signing & Capabilities** 中为应用、核心框架及隧道扩展选择自己的开发团队，配置自动签名和唯一的 Bundle ID。扩展 ID 应以应用 ID 为前缀，并与 `TunnelController.swift` 中的 `tunnelBundleIdentifier` 一致。
- 模拟器使用本地模拟模式；系统隧道启动失败时也会回退到该模式。调试系统隧道需要支持 Network Extensions（Packet Tunnel）的开发团队和相应的签名授权。`SkyRocket.production.entitlements.example` 仅为配置示例。
- **当前版本不转发系统流量。** `PacketTunnelProvider` 读取并统计数据包，但没有将它们转发给代理服务器。即使签名成功，启用系统隧道也可能中断网络连接。请勿依赖连接状态判断流量是否受到保护。
- 本地状态默认保存在应用支持目录下的 `SkyRocket/state.json`。该文件和导出的 JSON 备份可能含有节点密码及订阅地址，请勿公开或提交到仓库。
