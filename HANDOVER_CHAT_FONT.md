# 应用字体库交接

对应版本：`0.3.35+44`。上一版参考 [RikkaHub 的聊天字体设置][rikka]；本版将单个聊天字体升级为多字体库和全应用主题字体。没有引入上游代码或字体资源。

## 使用方式

- 在 **设置 → 此应用 → 应用字体** 中使用，也可以搜索「自定义字体」或旧名称「聊天字体」。不需要连接服务器。
- 一次可选多个 `.ttf`、`.otf`、`.ttc` 文件；字体库最多 16 款，每个文件不超过 32 MiB。字体合集使用第一个字体。批量导入会启用第一款成功导入的字体，其余可随时切换；无效文件不会影响其他文件。
- 同一时间只启用一款。聊天、输入框、设置、代码、终端以及应用自己绘制的浮窗都跟随选择；终端仍使用固定字符格。图标、Android 系统选择器、启动时尚未读取设置的页面和第三方网页不被改写。缺字由后备字体补齐。
- 保留默认、衬线、等宽三个预设。打开某个已导入字体行的菜单即可移除它。如果移除的是当前字体，应用恢复默认，其他字体不变。
- 字体副本仅保存在本机，不上传。设置备份包含字体选择和文件名，不包含字体文件。迁移到新设备需重新导入；若文件缺失，应用显示默认字体。

## 实现与兼容

| 路径 | 职责 |
| --- | --- |
| `lib/state/app_fonts.dart` | 设备级字体库。`oc.appFonts` 将当前选择与列表一起保存；旧 `oc.chatFont` 在新键不存在时按原有选择读入，不移动私有目录 `files/chat_fonts/` 中的文件。 |
| `lib/ui/screens/settings/app_font_screen.dart` | 多选导入、应用预览、单选与删除确认。设置列表与搜索共用 `lib/ui/search/search_index/hub_rows.dart` 的入口。 |
| `lib/ui/app_theme.dart`、`lib/ui/app_font_theme.dart` | Material 和设计组件使用同一个主题字体。默认值保留原有正文与等宽字体，选中字体时也覆盖代码等文字角色。 |
| `android/app/src/main/kotlin/com/azx8788/opencode/mini/ChatFontValidation.kt` | Android 在后台验证字体。主应用、存储管理页和 Widget 浮窗的 Flutter 引擎复用同一个校验桥。 |
| `lib/ui/kit/kit_terminal_view.dart`、`third_party/xterm/lib/src/ui/painter.dart` | 终端跟随主题字体，过宽字形适配所占字符格，不移动光标或改变字符列索引。 |
| `test/app_font_test.dart` | 迁移、批量导入与失败隔离、字体切换与删除、全局主题与终端、双语搜索。 |

启动时只加载所选字体，切换时按需加载其他文件。批量导入逐个验证文件，保存失败时清理此次新增副本并保留上一次成功保存的状态。Android 的系统选择器插件可能先写可清理缓存；32 MiB 上限作用于字体库中的持久副本。

## 验证与发布

使用 Flutter `3.47.9`：

```sh
flutter pub get
flutter analyze
flutter test test/app_font_test.dart
python3 tool/prepare_usage_qa_fonts.py
flutter test
```

真机验收建议：从旧版带一款导入字体升级；一次选中两款字体和一个损坏文件；切换后查看聊天、设置、代码及终端；重启检查选择和列表；移除当前字体，确认其他字体及原始文件未被删除。Android 选择器与实际字形需用真机核对。

`main` 推送触发 [Android test, build and release][ci]：Flutter 验证 → Android 原生测试 → arm64 签名构建 → 正式发布。

[rikka]: https://github.com/rikkahub/rikkahub/blob/c08d720036857445038249220a9168009e3160a0/app/src/main/java/me/rerere/rikkahub/ui/pages/setting/SettingPreferencesUIPage.kt
[ci]: https://github.com/Azx8788/opencode-plus/actions/workflows/build.yml
