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

## 阅读和来源管理

阅读设置单独展示实时预览，包含字号、字重、字距、行距、段距、首行缩进、四边距、章节标题、页眉页脚的内容和内边距、自定义颜色、背景透明度、主题及翻页方式。预览实时响应，阅读页合并连续调整并保持章节位置。

书源与 RSS 文章订阅源分开管理。书源用于小说搜索、目录和正文；RSS 订阅源用于获取网站文章，未使用 RSS 时无需添加。书源、订阅源、替换规则和朗读引擎列表都支持批量启用、停用、导出和删除。

## GitHub Actions

推送到 `main` 或手动运行 `Build unsigned IPA` 工作流，会解析锁定的 SPM 依赖、执行 Release Archive 和 IPA 结构校验。Actions 不运行模拟器测试。自动化回归测试可按上面的本地命令执行。Artifact 名称是 `Legado-unsigned`。

## 许可证

本项目采用 GNU GPL v3。第三方库许可证见 [Legado/ThirdParty.txt](Legado/ThirdParty.txt)。
