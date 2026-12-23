# skynet

客户端支持 iOS 17+ / macOS 14+ 与 Android 8+。Apple 工程和共享 Scheme 仍叫 `SkyRocket`。Android 工程在 `android/`。软件不提供节点、订阅、签名或代理服务。

## 在 Xcode 中运行

1. 解压后打开 `SkyRocket.xcodeproj`，选择 `SkyRocket`。发布的源码包附带由该版源码编出的 arm64 静态库（iPhone、模拟器、Mac），无需安装 XcodeGen 或 Go。直接克隆、变更引擎、构建其他架构或校验不符时需 Go 1.27.5+ 和 Go 模块下载权限。要强制从源码重建可移走 `Engine/Prebuilt`。修改 `project.yml` 后用 `xcodegen generate` 更新工程。
2. 真机需具有 **Network Extensions / Packet Tunnel** 和 **App Groups** 授权的 Apple Developer 团队，免费 Personal Team 不足。Project → Build Settings → User-Defined：把 `SKY_APP_ID` 改为自己唯一的反向域名 ID（已有安装可沿用自己的 ID）。应用和扩展 Bundle ID 分别为该值和该值加 `.tunnel`；`SKY_APP_GROUP` 默认为 `group.` 加应用 ID，可替换为团队已注册的组。不要只修改某一个 target。
3. 在 Xcode 为应用和扩展选择同一 Team，启用自动签名，确认两者的 Signing & Capabilities 都包含 Packet Tunnel 和同一 App Group，且两个描述文件均包含这些权限。在本机完成必要的团队注册或签名操作，勿分享账号、证书、密码或订阅地址。macOS 使用沙盒应用扩展，需相应的开发签名；此配置不提供 Developer ID 分发的 System Extension。
4. 选择已开启开发者模式的 iPhone，按 `⌘R`。点 **+** 导入真实节点 URI、订阅或手动添加。选中节点后打开开关，允许系统添加 VPN。若此前安装过旧版，可先移除本应用旧的无效 VPN 配置。模拟器不支持系统隧道，连接时必须显示失败。
5. Settings 可修改经代理访问的 HTTPS DNS 端点（默认 Cloudflare）。启动前通过所选节点完成一次有证书校验的 DoH 根域 NS 查询，成功后才安装 IPv4/IPv6 默认路由；每 60 秒复检，失败时停止隧道。节点无法访问解析器也会启动失败。状态以系统 VPN 为准；更换节点需断开重连。延迟测试仅检查到节点的 TCP 握手，不代表代理可用。

## 转发范围与隐私

- `NEPacketTunnelFlow` 双向连接 tun2socks（MIT）与 gVisor（Apache-2.0）用户态协议栈，V2Fly（MIT）只有一个代理出站，无直连后备。版本锁定于 `Engine/go.mod` 和 `go.sum`；随应用附 `Engine-Licenses.txt`。
- 支持 SOCKS5、HTTP/HTTPS CONNECT（可带用户名和密码）、Shadowsocks AEAD（aes-128-gcm、aes-256-gcm、chacha20-ietf-poly1305）、VMess AEAD（alterId=0，auto、aes-128-gcm 或 chacha20-poly1305）、VLESS（加密 none、TLS、无 flow）和 Trojan TLS。后三者支持 TCP/WS，含 SNI、WS Host 和路径。明文 SOCKS5/HTTP 不保护代理认证信息，仅用于可信网络。不要使用来历不明的节点。
- 不支持 Reality、XTLS/Vision、gRPC、H2 传输、混淆插件、跳过证书校验。订阅解析为有限子集，不支持的格式可能无法导入；旧版导入可能已丢失参数，建议重新导入原始 URI。Config 只做离线规则预览和导出，VPN 始终全局代理，不执行 DIRECT、分流、场景、按需或本地端口监听。
- 支持 TCP 和系统 DNS（隧道内转 DoH）。其他 UDP 仅提供 SS、VMess、VLESS、Trojan 的协议原生转发，要求服务器支持；SOCKS5 和 HTTP 节点阻止其他 UDP，可能影响 QUIC、游戏或音视频。非 TCP/UDP 不提供代理。系统保留流量受 Apple 策略约束；建立前和隧道退出后系统恢复正常联网，此应用不是断网保护开关。
- Data 显示代理桥接处的载荷字节，按首次传送载荷的流计数，不等于 HTTP 请求数、运营商流量或远端已确认字节。失败尝试也可能有上行。仅保留最近 50 条的端口、协议、时间、序号和字节数；不记录站点、IP、请求正文、节点名或凭据。健康检查不计入。规则预览不生成流量记录。真实设备后台服务也会联网。
- 完整配置和 JSON 备份含敏感信息，勿上传。应用沙盒保留节点和订阅；App Group 仅存本次连接配置和脱敏错误，VPN 偏好只引用会话 ID。应用主动断开后清除共享配置。配置文件受系统沙盒及文件权限保护，并非加密备份。

## 本地验证，不修改宿主网络

用 Xcode `⌘U` 跑 Swift 测试；在 `Engine` 执行 `go test -race ./...`。以下命令使用两个终端，运行应用内 macOS 诊断入口，虚拟客户端通过原始 IP 分组进入同一转发引擎。只访问回环代理，`192.0.2.10:8080` 由测试代理映射到本地 HTTP 服务。

```sh
# 终端一
python3 -u Tools/loopback.py socks5

# 终端二
xcodebuild -quiet -scheme SkyRocket -destination 'platform=macOS,arch=arm64' \
  CODE_SIGNING_ALLOWED=NO -derivedDataPath .build build
printf 'socks5://127.0.0.1:18081\n' | \
  .build/Build/Products/Debug/SkyRocket.app/Contents/MacOS/SkyRocket \
  --check-proxy http://192.0.2.10:8080/forward
```

核对服务端和客户端的响应标识及上下行字节数，确认两段空闲期没有新增流量，关闭后请求被拒绝。将服务模式改为 `reject` 测试拒绝，也可把两端的 `socks5` 改为 `http` 验证 CONNECT。诊断命令仅接受数字 IPv4 目标，输出响应片段，仅用于受控服务；它不验证真机授权、系统路由或后台稳定性。真机验收需另用实际签名和节点，在系统设置确认 VPN 状态、对比连接前后的出口及 Data，断开后确认恢复。

## Android

用 Android Studio 打开 `android/`，或在已安装 JDK 17+ 与 Android SDK 35 的环境执行 `./gradlew :app:testDebugUnitTest` 和 `./gradlew :app:assembleDebug`。显示名为 `skynet`。首页管理连接与节点，另有 Config、Data、Settings。连接状态只来自系统 `VpnService` 与 `TRANSPORT_VPN`，不会在隧道未建立时显示已连接。Data 只展示转发引擎在真实载荷传送后记下的流；空闲、规则预览和健康检查都不生成记录。代理或 DoH 检查失败时停止隧道并显示失败，没有直连后备。

转发范围与上文相同：全局代理、tun2socks 与 gVisor 用户态协议栈、单一 V2Fly 出站。Config 仍只做离线预览。Android 差异：

- 系统隧道是 `VpnService`，不是 Apple Network Extension。首次连接需用户授予 VPN 权限。
- 与 iOS 模拟器不同，Android 模拟器可以建立 `VpnService`；若 `establish()` 失败或引擎不可用，界面显示失败或断开。
- 本应用进程通过 `addDisallowedApplication` 排除在 VPN 之外，以便引擎连接所选节点；其他应用流量仍进入隧道。这不是直连后备。
- 节点与备份保存在应用私有目录，没有 App Group。没有 Apple 的按需连接、系统扩展或 `--check-proxy` 诊断入口。
- 需要前台服务通知。Android 8 以下不支持。
