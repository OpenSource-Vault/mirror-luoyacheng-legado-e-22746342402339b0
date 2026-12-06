# C77 RC.3 真机反馈：功能优先
用户原始私有 JSON 6,732,526 字节，464 个唯一有效标识（含非 URL 标识），359 文本/29音频/51图片/13文件/12视频。SHA256 a0fdcc9af8b414eb3ba84f1a50e829a17e6c3f6455ced117e5eaacd34c54f80f。容器 Linux Swift 按 RC.3 JSONValue 实现实测解码464、重编码6,667,848字节、再解码等值 true。不是 iOS 真机或实际 SQLite 完整验收。原始合集没有上传仓库、没有执行其脚本或联网。
修复：文件提供方 NSFileCoordinator、安全作用域、32MiB 限额、统一 SourceImportPayload（JSON/manifest，BOM/UTF16），避免重复 JSONSerialization 及将普通源未知 sourceUrls 当集合。文件预览先退出 busy；网络/二维码/外部文件以携带数据的 item sheet 呈现；相机先关闭再展示导入；预览选择不因再次出现而重置；保存后清除过滤、显示实际条数；错误详情。网络下载限额明确且不改变 HTTPS 同源策略。替换净化在我的设置中正常 push，保留阅读器内 modal 用法和原数据。
新增 464 条大文件合成的实际 SQLite 导入重开回归及统一解析测试，尚未运行 macOS CI。真机导入失败的确切触发因素仍需设备复测，不能称已完全解决。未改 RC.3 tag/Release/CI marker。下一步按用户截图调整 UI。
