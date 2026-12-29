# 辩论场 · Debate Arena 3.0

macOS 与 Windows 共用的 API 版。Python 在本机负责请求模型和保存配置，浏览器负责展示比赛。无需安装 Gemini、DeepSeek Harness、Codex 等桌面应用，也无需辅助功能、剪贴板权限或浏览器扩展。

## 启动

解压整个文件夹。源码版使用 [Python 3.9 或更高版本](https://www.python.org/downloads/)，建议使用 3.12 或更新版本，以及近期版本的 Safari、Edge、Chrome 或 Firefox。正常运行只需 Python 标准库，无需安装 pip 包或 Node.js。

| 平台 | 双击启动 | 也可以在项目目录运行 |
| --- | --- | --- |
| macOS | Start-Mac.command | `python3 arena.py` |
| Windows | Start-Windows.cmd | `py -3 arena.py` 或 `python arena.py` |

程序会打开本机网页。保留终端窗口，若浏览器未自动打开，请在本机浏览器访问终端显示的完整地址。地址包含临时访问凭据，请勿分享。请勿直接双击 web 下的 HTML 文件。一次只运行一个实例。点击「退出」或在终端按 Ctrl+C 停止服务，单独关闭标签页不会关闭服务。

## 第一场

1. 打开「配置模型」，先填写正方。支持兼容 OpenAI Chat Completions 的非流式文本接口，使用 system 和 user 消息。可以使用服务商快捷按钮，也可以填写基址或完整的 /chat/completions 地址。
2. 选择反方和评委是否沿用正方。取消勾选后，先点角色对应的地址输入框，再选择快捷按钮。根据各自服务商填写模型 ID、API Key 和可选的同一接口备用模型 ID。不同角色即使共用模型，也会分别请求。GPT 也需 API 凭据。
3. 「检查格式」不联网。「保存并应用」后可设置辩题、1 至 50 轮、两方各自的风格、严谨度与篇幅。自由变奏会逐轮改变语气。首次建议先试 1 轮。
4. 点击「开始辩论」。可随时暂停，暂停后允许调整模型再继续。提前评审只计完整轮次。评分依次为逻辑 30、反驳 30、论据 25 和表达 15。总分相同按上述顺序比较，全部相同则平局。格式不合格时自动重评一次。程序将结果发送给两位辩手并展示回应。
5. 需要保留比赛内容时先点「导出记录」。刷新、退出或新开一场会丢失未导出的比赛，不能跨进程续赛。

## 配置和隐私

- 首次从 2.5 升级请重新配置。旧版的预设及钥匙串条目不迁移、不删除。新版自动保存模型、轮数和风格，点「另存」创建命名预设，选中名称可直接套用。再次另存同名预设可更新它。
- 配置保存在 macOS 的 `~/Library/Application Support/DebateArena3` 或 Windows 的 `%LOCALAPPDATA%\DebateArena3`。默认不保存 API Key。若需要重启或切换预设后直接开赛，请在另存前勾选记住密钥，使用 macOS 钥匙串或 Windows 凭据管理器。系统可能提示授权。取消勾选后保存会清除上次配置的密钥，命名预设的独立副本需分别删除或覆盖。
- API Key 仅填入专用栏，不要填入地址、预设名、模型 ID 或比赛内容。只使用可信的服务商。应用只监听 127.0.0.1，不会把配置或比赛上传到项目仓库。模型服务会收到辩题、相关交锋及角色要求，可能保存内容或按量收费。外部地址要求 HTTPS，允许回环 HTTP，不跟随重定向。
- 一场正常比赛请求次数为轮数的两倍加三，重评、恢复、重试与备用模型可能额外计费。长比赛可能超过模型上下文上限。暂停阻止后续接力，不能撤回已发送的请求。继续会重新请求尚未录入的发言。
- 503 时约 2、4、8 秒后重试，附加随机延迟，优先遵守更长的 Retry-After。连续四次 503 后，若指定了不同的备用模型，再等待约 16 秒尝试一次。等待要求超过两分钟或发生其他错误时暂停。下次发言仍优先使用主模型。

## 测试与打包

在仓库根目录执行以下命令。JS 测试使用 Node.js 22 或更高版本。浏览器测试另需 Playwright 和 Chromium，模拟模型回复，不使用真实 API Key。

```sh
python3 -m unittest discover -s tests -v
node --test tests/engine.test.js
python3 -m pip install playwright
python3 -m playwright install chromium
python3 tests/browser_smoke.py
```

Windows 可将 python3 换成 py -3。仓库包含 macOS 与 Windows 的 GitHub Actions 流程，测试后用 PyInstaller 分平台生成命令行启动程序。需在对应平台构建，生成物未经平台签名或公证。源码包本身不含独立可执行文件。
