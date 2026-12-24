# 兼容性与平台差异

> 2026-12-24 已恢复开发。当前范围、优先级和验证证据见 [CODEX-RESUME](CODEX-RESUME.md)。下文保留历史差分，界面沿用原生导航，书源语义以 CCSSNE/legado aa8819f 为准。本轮不发行。

完整等效为目标，不保证 Android API 原样运行。Java 类/反射逐接口安全桥接（B）；后台常驻改为 BGTask、后台 URLSession、前台补跑，时机不保证（C/E）；ContentProvider/Intent 用分享、URL scheme、App Intents、授权 HTTP（E）；文件沙盒/用户选择（C）；Web/MCP 默认关闭、认证与前台监听（E）；AVFoundation/系统 PiP 与后台音频（D）；登录及脚本源级权限（B）。每项记录原行为、替代、残余限制、测试、用户确认；不能因平台不同擅自取消功能或冒称通过。
