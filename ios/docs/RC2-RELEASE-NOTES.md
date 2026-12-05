# 阅读 iOS 1.0.0 RC.2

iOS/iPadOS 17+，build 26。相对 RC.1 增加书源脚本和规则桥、登录授权、目录正文兼容、EPUB/TXT 原文件及离线排版、漫画位置、音视频副文、锁屏、有限 HLS、RSS 分页、订阅调度、只读 Web/MCP、外部导航、设置迁移、AES-GCM 备份与单书进度 WebDAV 传输。

**未签名候选版**，不是稳定版或 Android 完整等效版。需合法自行签名；未验证设备安装运行和全部真实书源。校验 SHA256SUMS.txt；BUILD-INFO.json 记录构建提交、测试数、双架构和运行编号，LICENSES.zip 提供许可，相同标签提供对应源码。

延期事项见对应源码 ios/docs/DEFERRED-PARITY.md。用户允许 F 后继续完成原版差异，不代表已通过完整验收。

本候选版采用用户提供的阅读 read 图标，去除透明留边，铺满 iOS 图标画布，由系统处理圆角。
