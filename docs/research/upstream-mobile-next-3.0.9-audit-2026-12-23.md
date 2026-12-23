# 上游 OpenCode Mobile 3.0.9 / 2026-12-14–16 变更审计（2026-12-23）

调查对象：`Eslamasabry/opencode-mobile-next`（`master` = `c9ef9ec1`，2026-12-16）
对照仓库：本仓库 `/root/projects/opencode`（OpenCode Plus，Flutter，`4.1.0+66`，基线 `1617065` / 2.1.0+57，2026-10-31）
方式：4 个只读子调查 + 主代理复核关键代码与版本文件；没有修改源码、没有跑构建或测试。

---

## 0. 结论摘要

1. **简报的架构前提需要纠正**：上游 `master` 已经没有 `lib/` 和 `pubspec.yaml`，3.0.x 是 **Kotlin/Compose Multiplatform native** 重写。Flutter 代码于 2026-11-13 由 `54d3ada9` 删除，最后一个 Flutter 版本是 `v2.1.5+63`；首个稳定 native 版是 `v3.0.0+10070`。本仓库仍是 Flutter，因此简报中的提交全部落在 `native/...` Kotlin 代码里，**不能 cherry-pick**，只能按行为在 Dart/Android Kotlin 里重写。
2. **3.0.9 尚未正式发布**：公开最新 Release 仍是 `v3.0.8+10210`（2026-12-09）。3.0.9 只完成了 release notes、`llms.txt`、首启图和 24 张截图的准备（`91a4a012`、`c9ef9ec1`，12-16），但 `native/version.properties` 仍是 `3.0.9/10211`，`BUILD_NUMBERS.md` 没有 10220 行，没有 tag，Native release workflow 自 12-09 后没有运行。12-23 的 `pushed_at` 来自 Dependabot PR #201 的分支推送，`master` 没有新提交。
3. **简报列出的 7 项（文中写“6 项”）都是双亲 merge commit，没有关联 GitHub PR**，且都在 `v3.0.8+10210..HEAD` 的 536 个未发布 commit 中。
4. **对本地真正可落地的优先级**：
   - **FGS-02：可直接修，改动小、收益高。** 本地有 3 处超时回调仍在用 `stopSelf(startId)`，正是上游修复的崩溃根因；其中两处还在停止前做慢清理。
   - **MEM-01：本地存在同类且更重的内存峰值。** Dart 主路径有 `Api2Message.raw` 整棵 JSON 树常驻、单文本工具输出二次 `join`、`gen_ui_history` 双解析、Dio 全量解码无预算；Rust 路径有 8 MiB 硬上限和额外拷贝。
   - **RECON-01：本地存在同类缺陷，且缺少停滞超时。** 连接 30 秒即无条件重置退避、无 `lastByteAt` 真实稳定判定、无 45 秒 stall watchdog（停滞可能永久挂起）、无后台 60–120 秒退避；Rust `admission::observe` 还有固定 2 秒重连。
   - **SEL-01：Compose 崩溃路径不适用，但 Flutter 侧有同构风险点，需先补 widget 测试。** 本地用 Flutter `SelectionArea`，没有 Compose 的 `SelectionState/LongIntMap`；不过 `KitCodeBlock.fill`、bounded `KitDiffView`、`KitLogPanel` 都是 `SelectionArea` 包 `ListView.builder`。
   - **AUTH-04/05：本地不存在上游的“写 B home、helper 读 A home”分裂写入缺陷；AUTH-05 对应功能不存在。** 本地在构造 host 前会把 alias 解析为 owner；但存在 `ClaudeGatewayStore` 仍按当前 profile 分键、link id 缺校验等一致性缺口。
   - **ROUTE-08：本地不适用。** 本地没有 OpenRouter route / `:floor` / `:nitro` / route writer / 确认状态机，只有 OpenRouter 作为普通 provider 模板。
5. **额外发现：本地漏掉了 Flutter 线 2.1.1–2.1.5 的若干修复**（它们比 native 3.x 的改动更容易直接移植），优先看 #117 下载/解包回退 + Node 安全模式 + proot 5.1.107.102、Android 16 AI Team 边界探针、Antigravity 1.5.3、Termux 密码 argv、Integrations #124、VPN 计量。详见 §4。

---

## 1. 版本、发布与仓库状态核对

| 项 | 核实结果 | 证据 |
| --- | --- | --- |
| 最新公开 Release | `v3.0.8+10210`，2026-12-09T18:45:27Z，非 draft/pre-release | Releases API（`/releases?per_page=30`） |
| 3.0.9 Release | 不存在 | 30 条 releases 中无 `v3.0.9+10220`；tags 列表无该 tag |
| master HEAD | `c9ef9ec15ebe5d4c4f1e3cdf6c82680f388adeb4`，2026-12-16T16:42:00Z | `git rev-parse HEAD`；`git describe --tags HEAD` = `v3.0.8+10210-536-gc9ef9ec15` |
| 3.0.9 准备提交 | `91a4a012`（notes + `llms.txt` + 首启图）、`c9ef9ec1`（24 张 golden PNG） | `git show --stat` |
| 3.0.9 版本号 | `native/version.properties`：`versionName=3.0.9`、`versionCode=10211`；`BUILD_NUMBERS.md` 最新为 10211（build），无 10220 | `git show HEAD:native/version.properties`、`native/BUILD_NUMBERS.md` |
| 发布流程 | `native-release.yml` 仅 `workflow_dispatch`，只附加 draft，从不 publish；最后运行是 2026-12-09 的 3.0.8 | `.github/workflows/native-release.yml`、Actions runs |
| CHANGELOG | master 上停在 `2.1.5+63 — draft, not released`，11-17 导入后未维护；3.0.x 用 `docs/releases/` + `llms.txt` | `git log -- CHANGELOG.md` 仅 `9c12e390` |
| 12-23 活动 | 14 个开放 PR 全为 Dependabot；#201 于 13:17:58Z 创建，分支推送造成 `pushed_at=13:17:57Z`；master 未变 | PR API、branch API、Actions run `51341562709` |
| 上游当前形态 | `git ls-tree HEAD -- lib pubspec.yaml` 为空；Kotlin/Compose `native/`；语言 Kotlin | `git ls-tree`、repo API |
| Flutter 终结点 | 最后 Flutter release `v2.1.5+63`（11-08）；`54d3ada9` 于 11-13 删除 Flutter app（9551 文件）；稳定 native `v3.0.0+10070` 于 11-16 | commit API、tags、Releases API |

简报 7 项均为 merge commit，`/commits/{sha}/pulls` 返回 `[]`：

| 项 | merge commit | UTC 时间 | 主要路径 |
| --- | --- | --- | --- |
| ROUTE-08 | `349cfe5b` | 12-14 23:10 | `native/feature/chat/.../composer/` + 测试/翻译 |
| MEM-01 | `c44c6ea1` | 12-15 18:15 | `native/protocol/oc2/.../{Oc2Gateway,Content}.kt` + 测试 |
| RECON-01 | `d23f9734` | 12-15 18:38 | `native/core/net/.../EventStreamLoop.kt` + 测试 |
| AUTH-04 | `7a2405d8` | 12-16 04:10 | `AppPhoneOwnProviders.kt`、`OwnProvider*.kt` + 测试 |
| AUTH-05 | `3a1b5feb` | 12-16 05:22 | `AppPhoneOwnAgents.kt`、`OwnAgent*.kt` + 测试 |
| FGS-02 | `783864d6` | 12-16 06:11 | `BuiltinServerService.kt`、`SetupService.kt`、`BackgroundConnectionService.kt` + 测试 |
| SEL-01 | `b24704f6` | 12-16 07:24 | `KitCodeBlock.kt`、`KitDiffView.kt`、`KitViewer{Code,Text}Body.kt` + 测试 |

---

## 2. 优先三项代码级审查

### 2.1 FGS-02 —— 本地确认存在，最低成本、建议先修

上游根因：`Service.onTimeout` 后系统只给几秒停止，否则杀掉整个进程；`stopSelf(startId)`/`stopSelfResult(startId)` 在期间又收到新 start（新 startId 更大）时会被系统忽略。修复是在超时回调里无条件 `stopSelf()`，并把慢清理放到停止之后/后台线程。

本地对照（全部位于 `android/app/src/main/kotlin/com/azx8788/opencode/mini/`）：

- `BuiltinServerService.kt:105-112`：`onTimeout` 先调同步 `stopRuntime(startId, "systemTimeout")`，再 `releaseStatus()`，最后 `stopSelf(startId)`。两重问题：旧 startId 停止可能被忽略；`stopRuntime` 前半段同步做了 `cancelPendingRestore`、`BuiltinLinux.get`、`revokeForegroundWork`、`requestServerStop`，可能拖过系统宽限。
- `SetupService.kt:74-81`：先同步 `BuiltinLinux.get(...).revokeSetupWork()`，再 `stopForeground`，再 `stopSelf(startId)`。同样两重问题。
- `BackgroundConnectionService.kt:124-140`：`liveOwner` 分支末尾是 `stopSelf(startId)`；此前有 `BackgroundPauseStore.timeout()`、`WidgetV2Bridge.invalidateConnection()`、通知和 Dart 通知等收尾。widget/短时分支（`:125-128`、`:143-148`）已无条件 `stopSelf()`，`BackgroundWidgetActionController` 的 finish/reject 也已无条件，无需改。
- 非超时路径（`BuiltinServerService.stopRuntime` 内的 `stopSelf(startId)`、`BackgroundWidgetActionController.promote` 失败、`TermuxResultService` 等）应保留 startId 语义，避免旧清理线程误停新实例。

建议改动：
1. 三处超时回调改为无条件 `stopSelf()`。
2. 对齐上游顺序：`releaseStatus()` / `stopForeground(STOP_FOREGROUND_REMOVE)` → `stopSelf()` → 把 `stopRuntime`/`revokeSetupWork`/`SetupRunner.cancel` 放进工作线程。`BackgroundConnectionService` 的持久化暂停顺序需结合 `:130` 注释专门评估，最小修复可先只改 `stopSelf()`。
3. 本地无 `androidTest`，已有 Robolectric 4.17 与 `android/app/src/test`。加源码顺序断言（每个 manifest 里的 FGS 服务都有 `onTimeout`，超时函数含无条件 `stopSelf()` 且不含 `stopSelf(startId)`/`stopSelfResult`）以及 Robolectric `stopSelfId == 0` 测试；不要只断言 `isStoppedBySelf`，Robolectric 不模拟真机忽略旧 startId。

### 2.2 MEM-01 —— 本地确认存在同类峰值，Dart 主路径更重

上游修复（`Oc2Gateway.kt`、`Content.kt`、`Oc2PageMemoryTest.kt`）：
- `boundedBody` 原来即使 `Content-Length` 在限额内也先按 8 KiB 块收集，再 `join` 成第二份完整数组。修复后按声明长度直接分配一个数组并填满；短体用 `copyOf`，实际超长才退回 chunks + `singleOrNull()/joined`，超限立即取消。
- `Content.textOutput` 对单个文本项直接返回原 String 引用，不再 `joinToString` 复制。
- 上游实测 16 MiB 页：分配 6.97x → 预算 3.75x，保留 1.93x → 预算 1.45x；语义等价测试要求消息、tool state/status/output digest、segments 顺序不变。

本地 Dart 主路径（聊天分页 `messagePage`）：
- `lib/api2/transport.dart:54-63, 183-196` 使用 Dio `ResponseType.json` 全量读取后 `jsonDecode`，无 Content-Length 预算/流式限流；`lib/api2/client.dart:237-251` 的 cursor 查询只带 `cursor` 不带 `limit`（另有与上游 B-242 对应的分页提前结束风险）。
- `lib/api2/models/models_content.dart:228-360`：每条 `Api2Message` 保存 `raw: j`，整个嵌套 JSON 树（含大工具输出字符串）随模型存活；`models.dart:32-45` 的 `_asMap` 还逐层复制 Map。
- `lib/api2/models/models_content.dart:70-71` 的 `textOutput` 与 `lib/api2/gateway_mappers.dart:645-649` 的 `_joinedToolText` 对单文本也 `join('\n')`；`gateway_mappers.dart:589-615` 同时保留 `output` 和 `contentSegments`（原始 `item.text`），单文本大输出常驻两份。错误分支还在 `:605-606` 连续调用两次 `_joinedToolText`。
- `lib/api2/gen_ui_history.dart:129-141` 先循环构造 `data`，又 `Api2Page.fromJson(json, ...)` 把整页解析第二遍。
- Rust 引擎 `engine/phone/src/opencode2.rs`：`MAX_RESPONSE = 8 MiB`（`:20`），超 8 MiB 直接失败；`:405-410` 每页 `serde_json::to_vec(items)` 仅为计数再复制整页；`:427` `item.clone()` 把整页 Value 深拷贝进累计列表。

建议顺序：
1. 单文本共享：`_joinedToolText` 与 `textOutput` 在只有一个文本时返回原引用（保留现有非空过滤/多文本换行语义）；补语义和引用测试。
2. 普通会话页不再保留 `raw`（备份读取 `backup_chat_reader.dart` 才需要）；`gen_ui_history` 只解析一次；后台 widget/scheduling 默认 `messages()` 改小 `limit` 或轻量尾部读。
3. 在 `transport.dart` 增加有界 JSON 读取（复用 `lib/domain/gen_ui_history_http.dart` 的 `ResponseType.stream` + Content-Length 思路，但声明长度路径直接单数组填充，避免 `BytesBuilder + takeBytes` 再合并），`messages()` 改走它并补回 cursor+limit。
4. Rust 侧去掉 `to_vec` 计数和 `clone`，评估 8 MiB 上限；补大页/超限/游标测试。Dart 的对象头开销高于 JVM，上游 3.75/1.45 阈值不要直接照搬，需重新标定。

### 2.3 RECON-01 —— 本地确认存在同类缺陷，且多了“永久挂起”问题

上游修复（`EventStreamLoop.kt`、`EventStreamLoopTest.kt`）：
- 记录 `lastByteAt`（每次 `read > 0` 都更新，包括 SSE `: heartbeat` 注释行）；`wasStable` 要求结束原因不是 `End.Stalled` 且“连接到最后一次收字节”≥30 秒，才重置 attempt。
- 45 秒无字节判 `Stalled` 并断开重连；前台退避 1/2/4/8/16 秒，隐藏状态尝试超过 2 次（或省电模式）进入 60–120 秒随机退避，隐藏空闲不拨号；回前台/网络变化立即拨号并重置。
- 测试覆盖隐藏 4 次 stall 的等待序列 `[1s, 2s, 60–120s]`、前台 `[1,2,4,8]s`、真实接收 30 秒后 clean close 回到 1 秒。

本地对照：
- `lib/api2/sse2.dart:189-224`：`_pump` 结束时 `_attempt += 1`，退避 `500 * 2^attempt` 上限 16 秒，没有结束原因/可见性区分。
- `lib/api2/sse2.dart:249-251`：连接建立后 `backoffResetTimer = Timer(30s, () => _attempt = 0)`，完全不看是否收到字节——与上游修复前 `connectedAt` 逻辑同类。
- `lib/api2/sse2.dart:291-294`：`chunk` 回调只 `parser.add(chunk)`，无时间戳；`Sse2Parser` 还在 `:83-84` 丢弃 `:` 心跳行，所以稳定判定必须放在字节层而不是事件层。
- `lib/api2/transport.dart:299-319` 的 `openStream` 设 `receiveTimeout: null`，`_pump` 没有 watchdog；服务端/中间盒发完 `server.connected` 后静默时可能永久处于 `connected`，既不重连也不退避。
- 后台：`lib/state/connection/lifecycle.dart:85-120` 在 `keepLiveInBackground` 开启时直接 return，保留后台流；后台仍按 1..16 秒重拨。且 `lib/background/live_background.dart:735-743` 的原生 timeout 处理只改标志，`state/connection.dart:900-925` 不会退役 transport，可能出现 FGS 已停但 SSE 仍重拨。
- Rust `engine/phone/src/opencode2.rs:597-634, 983-1080` 的全局 SSE 观察器有 30 秒 FRESHNESS 超时（比上游 45 秒更短，已能结束停滞），但 `engine/phone/src/admission.rs:150-199` 重连是固定 `sleep(2s)`，无指数退避/可见性。

建议改动：
- 删掉 30 秒定时清零；在 `_pump` 记录 `connectedAt`/`lastByteAt`/结束类型（clean/failed/stalled/cancelled），仅非 stalled/cancelled 且最后字节距连接 ≥30 秒时重置。
- 加 45 秒无字节 watchdog；stall 时取消订阅与请求、丢弃半帧、只调度一次重试；注意 `done`/`onError`/`onDone` 竞态和 dispose 清理。
- 给 `Api2EventStream` 注入可见性/时间/随机源：隐藏超过 2 次尝试或省电时进入 60–120 秒抖动；回前台 `wakeNow()` 取消等待、重置并立即拨号；保持 `nextAttempt` 先写再发状态的约定。
- 后台生命周期衔接：FGS timeout 后退役/暂停 transport；Rust `admission::observe` 至少改指数退避（与上游对齐时再加可见性降频）。
- 本地目前没有 SSE 重连/退避测试；建议新建 `test/api2_sse_retry_test.dart`（fake `HttpClientAdapter` 或本地 loopback 慢流 + 可控时钟）。

---

## 3. 其余三项与简报评价核对

### SEL-01：不可直接移植，需补 Flutter 回归测试
- 上游根因：Compose `SelectionContainer` + `LazyColumn` 逐行文本，选中行被回收后选区 anchor 指向已销毁布局，再拖手柄在 `SelectionLayout`/`LongIntMap` 抛 `NoSuchElementException`。修复用 `ClearSelectionWhenLinesLeave`：记录选区期间的可见行集合，一旦有已记录行离开可见集合就 `selection.clear()`；测试临时关闭 selection pinning 稳定复现。
- 本地无 Compose `SelectionState`/自绘手柄；框架 `SelectionArea`/`SelectableText` 管理选区。历史本地自绘的 `KitDiffView` gutter 行选择基于模型行号，带 `mounted`/`attached` 保护，不是同一路径。
- 仍需验证的同构风险点（都是 `SelectionArea` 包 `ListView.builder`）：
  - `lib/ui/kit/kit_code_block.dart:1080-1109` 的 `.fill`（`KitViewer` 代码/文本、全屏 Markdown，最多 2000 行）
  - `lib/ui/kit/diff/kit_diff_chrome.dart:864-872` 的 bounded diff 列表
  - `lib/ui/kit/kit_log_panel.dart:886-892, 922-923`（selectable 时）
- 建议先写 `test/kit_selection_scroll_test.dart`：小尺寸 60 行，长按选中→拖手柄→滚动使首行被回收→再拖/复制，断言无异常；可见多行复制不回归（本地的 `_CopiesSource` 会剥 `\u200B`）。只有复现或主动对齐时才实现 Flutter 版“选中行离开可见区即清选区”。

### AUTH-04 / AUTH-05：本地不是同一缺陷
- 本地确有 `oc.phoneAgentOwner` 关联机制（`lib/state/profiles/phone_agent_owner.dart:5-21`），但 `_paProfile` 在构造 host 前就把 alias 解析为 owner（`lib/state/connection/phone_agents.dart:229-241, 310-333`），读写都落到 owner A 的 `settings.json`。因此上游“B 页面写入 B 的孤立 home/键、但 helper 读 A 的 home，导致永不生效且 UI 误导”的缺陷在本地主链路不存在。
- 本地仍存在的同族缺口：
  1. `phoneAgentOwnerId` 未做 `^[A-Za-z0-9_-]{1,80}$` 校验回退；损坏的 pref 可能让 `BuiltinPhoneAgents` 抛 `ArgumentError`。
  2. `ClaudeGatewayStore` 按当前连接 profile（B）而非 owner（A）分键：`lib/ui/screens/agents/agent_provider_sheet.dart:169-176`、`lib/builtin/claude_gateway_store.dart:106-107`。linked B 看不到 A 保存的 gateway 测试参数，保存时可能用默认值覆盖 settings 中已有别名/discovery/attribution 字段；`ProviderKeyRingStore` 同类按 profile 分键。
  3. 没有 linked 的共享提示/只读 sheet；没有 `phone_agent_owner` 相关测试。
- AUTH-05 的“添加自定义 own agent”本地不存在（`AgentCatalog.builtIn` 固定列表，无 `OwnAgent/oc.ownAgents` 实现），因此不适用；未来若新增，应复用 owner 解析或按上游模式拦截并只读。
- 简报“权限隔离”表述偏大：上游是 linked profile 的两个 own-provider/own-agent 数据作用域护栏，不是通用 profile 权限体系。

### ROUTE-08：本地不适用
- 本地没有 OpenRouter 路由功能：无 `:floor`/`:nitro`、无 `PhoneRoute`/`OpenRouterRoute`/`registerOpenRouterRoute`/确认状态机，仅把 OpenRouter 当普通 provider 模板（`lib/builtin/builtin_provider_templates.dart:104-109`）。
- 上游确认只针对“可添加的缺失路由”；已列出的路由仍直接选择、Default 路由不添加、远端/helper/无会话保持旧拒绝。真正防跨会话误用的核心是 `PhoneRouteConsent` 绑定 `profileId+sessionId+base/upstream/route/variant/selectionRevision` + 后端 consent/owner/空闲/fresh catalog 校验 + 写入后验证才选模型，不只是弹窗。
- 本地最接近的“模型选择时写共享配置”是额外思考等级保存（`lib/ui/widgets/pickers_reasoning.dart:4-75` 写 `opencode.json` 后 `/location/reload`，无确认），但无重启、无路由写入；另有 `looksLikeInAppServer` 仅按 URL 形状判断本机的历史风险（`lib/builtin/builtin_server.dart:33-49`）。

---

## 4. 额外发现：本地漏掉的 Flutter 期（2.1.1–2.1.5）修复

本地在 `0.3.17+25`（`6c80f33`）只选择性移植了 Claude/Codex/Node pins、#137 登录提示/浏览器回调、SAF 等，以下 Flutter 线修复仍缺失，且比 native 3.x 更易直接移植：

| 优先级 | 项 | 本地证据 |
| --- | --- | --- |
| 高 | **#117 下载/解包回退 + Node 安全模式 + proot 5.1.107.102**：curl 被杀时 App 下载、tar 崩溃时 App 解包，信号失败用 `PROOT_NO_SECCOMP=1`/`GLIBC_TUNABLES=glibc.pthread.rseq=0` 重试；proot 升到 5.1.107.102；必须一并带 symlink 拒绝规则 `5bab9d1504` | 本地 `lib/builtin/setup/setup_scripts.dart` 只有 curl 重试，无 `oc_untar`/`::oc fetch`/`::oc unpack`/安全模式；`components.dart` 直接 `tar -xzf`；`tool/builtin_linux/fetch_proot.sh` 仍是 5.1.107.94 |
| 高 | **2.1.1 AI Team Android 16 修复（#111）**：边界探针接受父进程被 hidepid 隐藏的 ENOENT、把 seccomp `SIGSYS` 视为 denied；配套 protected restart/新项目由 App 创建、服务器密码不进 argv | 本地 `engine/phone/src/bin/oc-engine-boundary-probe.rs` 仍与 1617065 基线一致，缺 SIGSYS/hidepid 新逻辑与 Kotlin 配套 |
| 高 | **Antigravity CLI 1.5.3 / Gemini CLI 迁移（#116）** | 本地 `lib/domain/agent_catalog.dart` 仍只有 Gemini CLI 0.63.0，无 Antigravity/`agy` |
| 中 | **Termux 密码不进 argv**（本地仍保留 Termux） | `lib/termux/scripts/manager_script.dart:175-180, 840-848` 仍把密码放 env/`curl -u` 命令行；内置 Linux 主路径已安全 |
| 中 | **Integrations #124**：重连/切项目后 MCP-only 页不重载，404/405/501 应显示“不支持”而非错误 | `lib/ui/screens/library/integrations_screen.dart:137-147` 仍是旧 `_integrations == null` 提前 return |
| 低-中 | **VPN 计量**：Wi-Fi+VPN 不应提示可能计费 | `NetworkMonitor.kt:121`、`VoiceDownloadNotifications.kt:56` 仍把 VPN 归 `unknown`；无 `VpnMetering.kt` |

可选功能（按产品需要）：打开手机文件（`LocalFileGate`/FileProvider `.localfiles`）、QR 去 ML Kit、GitHub 仓库创建/发布、应用内更新（若做必须带 #134 同签名/仅安装自己下载的校验）。

---

## 5. 建议执行顺序

1. **先修 FGS-02**（3 个调用点 + 顺序 + 测试），这是最小且直接的崩溃修复。
2. **RECON-01 分两步**：先做 `sse2.dart` 的真实稳定判定 + 45 秒 stall watchdog + 测试；再做后台 60–120 秒退避/唤醒及 FGS 生命周期衔接；Rust `admission::observe` 退避独立跟进。
3. **MEM-01 分阶段**：单文本共享 → 去掉普通页 `raw` + `gen_ui_history` 单次解析 → 有界流式 JSON 读取 + cursor 带 limit → Rust 去掉二次序列化/克隆并评估 8 MiB 上限。
4. **SEL-01 先写 Flutter widget 测试**，以实际是否复现决定是否加“选区行离开即清选区”适配；不要移植 Compose 代码。
5. **AUTH 同族小修**：`phoneAgentOwnerId` 校验回退、`ClaudeGatewayStore` 改用 owner 键并补测试；ROUTE-08 不做，除非未来产品加入 OpenRouter 路由。
6. **安排 Flutter 期遗漏移植**：先 #117 + proot，再 Android 16 AI Team/探针、Antigravity、Termux 密码、Integrations #124、VPN 计量。

---

## 6. 证据与子报告

- 版本/发布/Flutter→native 时间线：`/tmp/opencode/research/01-upstream-status.md`
- MEM-01 / RECON-01 上游补丁与本地对照：`/tmp/opencode/research/02-mem-recon.md`
- FGS-02 / SEL-01 上游补丁与本地对照：`/tmp/opencode/research/03-fgs-sel.md`
- AUTH-04/05 / ROUTE-08 上游补丁与本地对照：`/tmp/opencode/research/04-auth-route.md`
- 上游补丁原文：`/tmp/opencode/upstream-patches/{MEM-01,RECON-01,FGS-02,SEL-01,AUTH-04,AUTH-05,ROUTE-08}.patch`
- 上游浅克隆：`/tmp/opencode/upstream-mobile`（HEAD `c9ef9ec1`）
