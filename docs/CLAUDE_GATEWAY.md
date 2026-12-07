# Claude Code 第三方供应商

在供应商设置中保留站点原来的协议和 API 地址。从手机智能体的 Claude Code 页面选择该供应商，所选模型是新对话的默认项，不会覆盖会话里另外选择的模型。

## 协议和地址

- **OpenAI Chat Completions / Responses**：Claude Code 仍用 Anthropic Messages。Paseo 现有的 daemon worker 在 `127.0.0.1:4102` 启动转换器，分别转发到供应商原地址的 `/chat/completions` 或 `/responses`。例如 `https://x.com/api/v1` 的 `/api/v1` 保留。不启动额外进程，也不改变 OpenCode 使用的协议。
- **原生 Anthropic Messages**：直接使用供应商的 Anthropic 地址。地址去掉末尾 `/v1`，由 Claude Code 自行追加 `/v1/messages`。有原生 Messages 入口的 OpenAI 供应商也能在配置里手动填写该地址，覆盖本地转换；清空可恢复自动转换。
- 修改配置不发请求。主动测试时检查当前选中的协议和模型，不把网页返回的 HTTP 200 当成 API 可用。直连时先试 Bearer，收到 401/403 再试 `x-api-key`。

## 模型和流式回复

- 会话模型列表取自当前配置的模型名单，不与 Paseo 内置的 Claude 模型混合。原先的 `modelPicker` 名单也能读取。新对话优先使用自己的选择；未选时用供应商默认值，已有对话选到未启用的模型会提示更换。
- 转换器保留确切的模型 ID，支持普通文本、工具调用与结果、图片输入及流式文本和工具参数。返回的流式事件按到达顺序转换，不等完整回复。界面按帧合并连续小段，工具和结束事件不延迟。
- 实际延迟仍取决于供应商是否实时输出以及网络情况。Claude 专有的缓存控制、签名 thinking、服务端安全分类等不通过 OpenAI 转换；需要这些能力时请用原生 Anthropic 入口。

## 所有权与升级

- 上游 API key 和自定义请求头只保存在当前档案的私有 Claude 设置文件，不进入 Paseo 启动参数或整个 daemon 的环境。转换器只接受档案内独立的随机令牌，不向上游发送它，也不跟随重定向。
- 旧版本只有地址派生。更新后在 Claude Code 中重新选择一次已保存的 OpenAI 供应商即可启用转换，无需重新输入密钥。切换供应商时，已启动的 CLI 仍可能持有启动时的连接，建议用新对话验证配置。

原生协议参见 [Claude Code gateway compatibility guide](https://code.claude.com/docs/en/llm-gateway-protocol)。
