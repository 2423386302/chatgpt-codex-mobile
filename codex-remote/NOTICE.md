# 来源与修改声明

本项目参照 saya-ch/dsh-mobile 的“电脑网关 + 设备配对 + 手机客户端”设计，并改造其 iOS GatewayOrigin URL 校验实现。

- 上游：saya-ch/dsh-mobile
- 参考提交：c64d00d6b7bc6fa1fce0575ebd7a72ac2728c237
- 上游许可证：Apache License 2.0（随本项目附带 LICENSE）
- GatewayOrigin.swift 的来源和修改说明保留在文件头。
- 新增的 Codex JSON-RPC 适配主机、SwiftUI 客户端、启动脚本和构建流程为本派生项目代码。

本项目不是 OpenAI、ChatGPT、Codex 或 DSH 官方产品。名称用于说明兼容目标，不表示官方授权或关联。
本版本未移植 DSH 的 Android、iroh、APNs、插件系统或全部远程通道；也不包含普通 ChatGPT 云端聊天协议。

0.2.0 追加技能阅读器、Web 客户端、配对二维码、工作区与诊断。电脑端发行包中 host/addons 附带由锁文件安装的 qrcode-generator 2.0.4、web-push 4.0.0 及所需 JavaScript 依赖，许可证保留在对应包内。
