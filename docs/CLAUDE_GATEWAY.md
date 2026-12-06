# Claude Code 第三方网关

供应商配置可以把同一个站点派生给 Claude Code。App 不做协议转换：站点必须自己提供 Anthropic Messages 入口。

## 地址派生

1. 补齐 `https://`，去掉末尾斜杠和 `/chat/completions`、`/responses`、`/messages` 等接口尾巴。
2. 已知官方平台先使用小预设表（`lib/domain/claude_gateway.dart`）：DeepSeek、智谱、Moonshot、MiniMax 使用 `/anthropic`。
3. 其余地址先去掉末尾 `/v1`，再逐级去掉路径直到根域名；端口保留。
4. `ANTHROPIC_BASE_URL` 不以 `/v1` 结尾。Claude Code 自行追加 `/v1/messages`。

例：`https://x.com/api/v1` 的候选顺序是 `https://x.com/api`、`https://x.com`。派生和候选生成是纯函数，不发请求。用户手改 Anthropic 地址后，自动派生不再覆盖它。

## 显式探测

只有用户点击供应商配置中的“测试连接”才发请求：

- `POST {候选}/v1/messages`，使用用户确认的真实模型名，`max_tokens: 1`、`stream: false`、`anthropic-version: 2023-06-01`。
- 先试 `Authorization: Bearer`，再按需试 `x-api-key`。
- 404 换下一个候选；401/403 换另一种鉴权；200 记住候选和鉴权类型。
- 全部失败时逐个展示候选、鉴权类型、状态码和脱敏摘要，不静默回退。
- 200 后额外读取 `/v1/models?limit=1000`。只有 Anthropic 形状且存在 id 含 `claude` 或 `anthropic` 的条目时才启用 Claude Code 的网关模型发现；OpenAI 格式保持关闭，由 App 写 `modelPicker`。

探测结果只保存非密钥元数据（地址、鉴权类型、模型别名、发现开关、attribution 开关）。API key 继续从供应商现有私有密钥文件读取，不写偏好、日志或界面。

## Claude Code 设置与启动

保存到 Claude 的 `settings.json`：

- `ANTHROPIC_BASE_URL`：探测成功的候选。
- Bearer：只写 `ANTHROPIC_AUTH_TOKEN`；x-api-key：只写 `ANTHROPIC_API_KEY`，另一个移除。
- `ANTHROPIC_MODEL` 与 `ANTHROPIC_DEFAULT_OPUS_MODEL`、`ANTHROPIC_DEFAULT_SONNET_MODEL`、`ANTHROPIC_DEFAULT_HAIKU_MODEL`：默认都指向所选模型，可分别映射。
- `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`、`API_TIMEOUT_MS=600000`。
- 仅 Anthropic 模型发现成功时写 `CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY=1`；否则写 App 模型选择器的 `modelPicker`。
- 高级开关默认关闭；开启后写 `CLAUDE_CODE_ATTRIBUTION_HEADER=0`，供整包缓存站点使用。

proot 启动 agent 时，`PhoneAgentClaudeEnvironment` 让 Python 在 Ubuntu 内读取该设置并 `exec` agent。密钥不会进入 Android/proot 命令行。若手工编辑的文件同时有两个鉴权变量，启动时会同时移除两者，避免冲突。

## 边界

- 探测只证明协议路由、鉴权和所选模型可用，不证明 thinking、prompt 缓存、工具调用与官方完全一致。
- 上游只有 OpenAI 协议且全部候选失败时，界面显示“未发现 Anthropic 入口”；不启动转换服务。
- 不更换 application id，不增加联网服务，不轮换密钥。

## 官方依据

- [Claude Code gateway compatibility guide](https://code.claude.com/docs/en/llm-gateway-protocol)
- [Connect Claude Code to an LLM gateway](https://code.claude.com/docs/en/llm-gateway-connect)

两页确认了 `/v1/messages` 路径、两种鉴权变量、三档模型别名、网关模型发现变量与过滤规则、非必要流量开关和 attribution 开关。`API_TIMEOUT_MS` 未出现在这两页，沿用仓库已有的 600000 毫秒设置。
