# 聊天字体交接

对应版本：`0.3.34+43`。需求参考 [RikkaHub 的聊天字体设置][rikka]，OpenCode Plus 使用现有 Flutter 组件独立实现，没有引入上游代码或字体资源。

## 功能入口

- **设置 → 对话 → 聊天字体**，也可以在设置里搜索「自定义字体」「衬线」或「TTF」。不需要先连接服务器。
- 可选默认、衬线、等宽和自定义。选项即时保存，页面底部有预览；字体是本机设置，不随服务器或会话切换。
- 导入 `.ttf`、`.otf`、`.ttc`，最大 32 MiB。字体合集使用其中的第一个字体。导入成功后自动选中自定义；切换到预设不会删除字体。移除只删除应用副本，若正在用自定义则回到默认。
- 改变的是聊天消息正文，包括正文 Markdown。编辑框、设置界面、行内代码、代码块和工具输出不换字体。所选字体缺字时由系统提供后备字形。
- 字体文件不上传，亦不包含在设置备份里；在另一台设备恢复时需要重新导入。应用副本损坏或缺失时，聊天继续使用默认字体，设置页提示替换或移除。
- Android 沿用应用的系统文件选择器。选择器插件可能先把文件复制到可清理缓存；32 MiB 上限作用于字体功能的持久导入。应只选字体文件，不要选大体积的其他文件。

## 代码与数据

| 路径 | 职责 |
| --- | --- |
| `lib/ui/screens/settings/chat_font_screen.dart` | 选择字体、文件选择器、导入／替换／移除、错误提示和预览。入口与搜索共用 `lib/ui/search/search_index/hub_rows.dart` 的配置。 |
| `lib/state/chat_font.dart` | 管理设备级字体。`oc.chatFont` 在同一个首选项中保存模式、导入 ID 和显示名；文件存放在应用私有目录 `files/chat_fonts/<id>.font`。不保存所选文件的路径。 |
| `android/app/src/main/kotlin/com/azx8788/opencode/mini/ChatFontValidation.kt` | `oc/chat_font` 只验证私有目录中规定 ID 的文件。Flutter 注册接口不报告解码失败，因此先用 Android `Typeface.Builder` 在后台队列检查。 |
| `lib/main.dart`、`lib/ui/kit/chat/kit_markdown.dart` | 应用传递当前字体，只有显式启用 `useChatFont` 的 Markdown 正文读取它。气泡及表格的宽度计算也读取同一字体，代码行保留等宽字体。 |
| `test/chat_font_test.dart` | 持久化和文件生命周期、Flutter 加载 TTC、失败回滚、预览、正文／代码隔离、中文界面和双语搜索。 |

替换顺序：创建应用私有副本 → 检查大小与字体结构 → Android 解码验证 → 注册新字体 → 保存选择 → 删除旧副本。每次替换用不同的运行时字体名，避免 Flutter 继续命中旧字体。校验或保存失败时保留之前的选择和文件。

## 验证与发布

使用与 CI 一致的 Flutter `3.47.9`：

```sh
flutter pub get
flutter analyze
flutter test test/chat_font_test.dart
python3 tool/prepare_usage_qa_fonts.py
flutter test
```

真机验收建议：在 Android 文件选择器中导入一个有效字体和一个改名为 `.ttf` 的无效文件；确认后者没有覆盖已导入字体；检查包含中英文、行内代码和代码块的对话；重启应用并再次确认；最后尝试替换及移除。Linux 上的 Flutter 测试不能替代 Android 选择器的真机验收。

`main` 推送触发 [Android test, build and release][ci]：Flutter 测试和静态检查 → Android 原生测试 → arm64 签名构建 → 正式发布。只有前置任务全部成功才会出现 `v0.3.34+43` 的正式版。

[rikka]: https://github.com/rikkahub/rikkahub/blob/c08d720036857445038249220a9168009e3160a0/app/src/main/java/me/rerere/rikkahub/ui/pages/setting/SettingPreferencesUIPage.kt
[ci]: https://github.com/Azx8788/opencode-plus/actions/workflows/build.yml
