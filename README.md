# 阅读 · Legado iOS

这是 Legado 的 iOS 原生实现，面向 iOS 17 及以上版本。应用使用 SwiftUI、GRDB、JavaScriptCore、SwiftSoup、Fuzi 和 ZIPFoundation，兼容安卓 Legado 的主要 `BookSource`、RSS、替换规则和 `httpTTS.json` 配置格式。

## 本地构建

需要 Xcode 26 或更新版本。

```bash
xcodebuild -resolvePackageDependencies \
  -project Legado.xcodeproj -scheme Legado
xcodebuild test \
  -project Legado.xcodeproj -scheme Legado \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.0'
```

生成未签名 IPA：

```bash
bash Scripts/build-ipa.sh
```

产物位于 `build/Legado-unsigned.ipa`。未签名 IPA 不能直接安装到普通设备，需要使用自己的证书和描述文件重新签名。

## 自定义在线朗读

在「我的 → 朗读引擎」中可以创建 GET 或 POST 接口，编辑 Headers、Query、Body、响应类型和 JSONPath。配置支持以下变量：

- `{{speakText}}`
- `{{speakSpeed}}`
- `{{speed}}`
- `{{voiceId}}`
- `{{apiKey}}`
- `{{model}}`

Fish Audio 模板会自动创建。API Key 只保存到钥匙串，不会写入备份、配置导出或调试日志。朗读前会提示正文将发送给所选服务商。

支持直接返回音频、JSON 音频 URL 和 JSON Base64。安卓 `httpTTS.json` 可以通过文件、剪贴板、网址或 `legado://import/httpTTS?src=...` 导入。

## GitHub Actions

推送到 `main` 或手动运行 `Build unsigned IPA` 工作流，会执行规则回归测试、Release Archive 和 IPA 结构校验。Actions Artifact 名称是 `Legado-unsigned`。

## 许可证

本项目采用 GNU GPL v3。第三方库许可证见 [Legado/ThirdParty.txt](Legado/ThirdParty.txt)。
