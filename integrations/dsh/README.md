# 用 DSH 控制 Broski 人物和窗口

## 当前接入状态

2026-12-10 在 macOS 26、DeepSeek Harness CLI `0.2.2-rc.5` 上验证。Broski 是 DSH 的人物和展示界面。可从 Mac 直接发送转写文字，也可在加载插件的 DSH Web 或 SDK 客户端输入指令。DSH 负责理解、选择工具、执行和审批。Broski 负责本机转写、动画、展示及状态反馈。

| 入口或功能 | 当前范围 |
| --- | --- |
| DSH Web | 已验证启动器加载插件并启动本机 Web 服务。在新打开的页面输入任务 |
| DSH SDK | 已用真实模型验证读取界面状态、连续动作、工具图标、原位更新、定时关闭和宽屏预览 |
| 已打开的 DSH Desktop | 继续使用原来的运行时。当前插件按启动进程加载，尚未接管已有桌面会话 |
| Headless | 启动器可传入该 profile。凭据随运行环境而异，本次未验证完整模型回合 |
| Broski 耳朵按钮 | Apple SpeechTranscriber 在本机转写普通话，可手动发送或开启连续对话。回复以字幕显示，无语音合成 |
| iPhone / iPad | 保留原生界面和支持设备上的转写。本次通过 iOS 模拟器编译，DSH 控制通道目前仅在 Mac 上提供 |

## 从零启动

1. 安装 Xcode 26、XcodeGen、Bun 和 DeepSeek Harness。先在准备使用的 DSH profile 中配置可用模型。默认 CLI 在 `/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh`。其他安装位置可以通过环境变量 `DSH_BIN` 指向兼容的 CLI 可执行文件。
2. 在仓库根目录运行 `bun broski:mac`。已有匹配版本的应用可直接打开。开发脚本会重新构建并重启 Broski，先复制需要保留的语音草稿。
3. 展开右侧调节面板，在「DSH 人物与窗口」中查看「允许本机 Agent 控制人物和窗口」。看到「已就绪 · 仅本机」表示 Broski 正在等待连接。默认开启，手动关闭后下次启动仍保持关闭。开发时可临时强制开启，传入启动参数 `-BroskiDSH`。
4. 从希望 DSH 操作的工作目录启动。下面的第一行在 Broski 仓库根目录执行，第二行可以换到自己的工作目录。

```sh
BROSKI_RUN="$PWD/integrations/dsh/run"
cd /path/to/your/workspace
"$BROSKI_RUN" web
```

在新打开的 DSH Web 页面里输入「请用 Broski 展示一张标题为测试的 Markdown 卡片，保留 10 秒，再眨左眼」。卡片出现后用鼠标切换焦点，询问「现在选中了哪个窗口」。卡片到期后再问一次，可以检查模型是否获得最新状态。

自建客户端可将 `"$BROSKI_RUN" sdk` 配置为子进程，通过 DSH 自带的标准输入输出 JSON-RPC 发送 `initialize` 和 `session/prompt`。客户端按 `sessionId` 处理事件，检查 `turn/end` 的完成原因。需要审批或追问时，由客户端按 DSH 协议呈现并回传选择。单次任务也可尝试 `"$BROSKI_RUN" headless "在 Broski 展示上海天气，保留 30 秒"`。

## 从 Mac 发起对话

更新插件后重启 DSH Web。点击耳朵开始转写。识别到文字后，底部显示声波图标和本轮文字，再点耳朵停止。右键耳朵可打开草稿、发送或开启连续对话。「发送到 DSH」在录音中发送本次内容，停止后发送编辑框中的草稿。开启「连续对话」后，停顿约 1.5 秒自动发送，收到确认后继续听。也可从「转写草稿」直接输入文字。

每个 Web 进程为 Broski 新建一个专用会话，后续追问沿用该会话。审批和完整记录在 Web 查看。音频在本机处理，提交的文字会交给 DSH 和所配置的模型，可能保存到会话历史。只在信任本机同一账户下的进程时开启控制。

插件也会显示从 Web 发起的回复。在右侧「回复字幕」中选择位置。默认在右侧，左右各可显示最近三行，下方居中显示两行。位置自动保存，展示窗口可以遮挡字幕。正文逐行上浮，每行最多停留 60 秒。请留意共享屏幕时其他会话的内容。

## 接入原理

```text
DSH Web / SDK 客户端
        │ 用户指令
        ▼
DSH 运行时 ── 已配置的模型、会话、工具与审批
        │ 进程内加载 broski.mjs
        │ 本机 Unix socket，每次连接一条 JSON 请求和响应
        ▼
Broski Mac ── PersonaEngine / ToolWindows / ToolPreviews
        │
        └── 当前界面状态随响应返回 DSH
```

- [启动器](run) 临时生成 Cordis 配置，通过 DSH 的 `--patch` 加载插件。原有 profile 文件保持不变。更新插件后，重新运行启动器并使用新的实例。
- [原生插件](broski.mjs) 在 DSH 进程中调用 `ctx.tools.register` 注册下表的 14 个工具，使用同一运行时提供的工具和消息接口。模型直接决定动作，整个链路只使用 DSH 配置的任务模型。
- [本机连接](../../Packages/BroskiPersona/Sources/BroskiPersona/DisplaySocket.swift) 在 Mac 沙盒缓存目录创建 `BroskiDSH/ui.sock`。Swift 在主线程执行[人物操作](../../Packages/BroskiPersona/Sources/BroskiPersona/PersonaTools.swift)和[窗口操作](../../Packages/BroskiPersona/Sources/BroskiPersona/DisplayTools.swift)。应用保持 App Sandbox，模型凭据留在 DSH 所在环境。
- 模型主动选择 `broski_show` 等工具时，窗口按指定期限保留。普通工具触发的图标和[宽屏预览](previews.mjs)由插件监听 `session/event` 自动生成，两者可同时使用。预览从工具已返回的内容或本次写入参数生成。

## 可以这样说

- “先眨左眼，再开心地点头，最后睡觉。”
- “醒来，看向右上角三秒，然后露出好奇的表情。”
- “把发光调弱一点，切换到深色。”
- “把上海和北京天气并排展示，上海保持打开，北京一分钟后关闭。”
- “把第二个窗口放大到占满。其他窗口先留着。”
- “把刚才的对比表更新到原窗口，再保留十分钟。”
- “现在还有哪些窗口？我正在看哪个？”

## 工具和状态

| 工具 | 行为 |
| --- | --- |
| broski_state | 读取睡眠、动作、注视、聆听、任务、外观和全部窗口状态 |
| broski_react | 执行动作、组合表情或最多八个逗号分隔的连续动作 |
| broski_look | 指定视线方向与持续秒数，横轴向右、纵轴向上，范围均为 −1 到 1 |
| broski_idle | 临时调整本次运行的空闲睡眠秒数 |
| broski_tune | 调整眼睑、笑眼、发光、明暗、透视、头部大小、主题和工具图标外观 |
| broski_reset | 恢复人物调节与工具图标默认值，释放指定视线 |
| broski_demo | 播放原有的 1、3 或 9 个工具图标演示 |
| broski_next / broski_previous | 切换到相邻展示 |
| broski_show | 新建并选中，支持现有结构化展示类型及 HTTPS 网页 |
| broski_update | 按 ID 原位替换 DSH 创建的展示，传入完整内容和类型，保留编号、焦点和原有到期时间 |
| broski_focus | 按 ID 选中，可调缩放、单窗口位置偏好及期限 |
| broski_lifetime | 单独设置期限，保持焦点 |
| broski_close | 关闭指定 ID，已失效的 ID 返回错误和最新状态 |

## 人物与睡眠

Broski 会在模型等待和推理时思考，开始输出正文或调用工具时收起。检测到说话时优先倾听，工具返回错误时短暂惊讶。插件只传递思考状态，不传推理文字。

清醒时每隔 1–5 分钟随机歪头或环顾一次。忙碌时推迟，睡醒后重新计时。随机动作不会延迟自动睡眠，开启减弱动态效果时跳过。仍可主动调用以下动作。

原有动作包括 blink、doubleBlink、winkLeft、winkRight、smile、tilt、nod、shake、lookAround、surprised、squint、think、listen、sleep。wake 单独唤醒。sleep 重复调用保持睡眠。listen 只播放倾听动作。麦克风、摄像头、文件选择和自定义 SVG 导入由用户在本机操作。

组合表情复用原有动作，包括 happy、curious、confused、agree、disagree、playful、focused、amazed。短暂反应用 broski_react，需要保持笑眼或调整光效时用 broski_tune。

自动睡眠默认 120 秒。右侧「自动睡眠」保存本机偏好，0 关闭。DSH 调整只在当前运行生效。人物睡眠时保留窗口，展示期限继续计时。指针互动、人物动作、开启聆听或操作展示可以唤醒。自动眨眼、人脸跟踪和读取快照保持空闲计时。聆听、执行工具和已连接的 DSH 任务期间暂停自动睡眠。DSH 每 15 秒报告仍在进行的任务，连接丢失后约 45 秒清理对应状态。普通工具调用会显示图标，完成后自动收回。

## 宽屏工具预览

Mac 调节面板的「宽屏工具预览」默认开启。人物区域可用宽度至少 900 点且宽大于高时，成功的 DSH 工具调用可自动展示临时窗口。收窄区域或关闭开关会立即清空预览和队列。普通展示、文件选择、窗口焦点和原有计时各自独立。

- read 展示本次读取的行，edit、write、apply_patch 和 str_replace_editor 展示工具返回的改动或本次写入片段。按文件分开，长内容截取开头。数据来自本次工具调用。
- web_search 依次预览去重后的公开 HTTP(S) 来源。左右各一个位置，空出位置后继续显示下一条。访问网页会向对应站点发起网络请求。预览使用临时 WebKit 数据存储，关闭网页脚本，限制主页面跳转到同一主机。部分依赖脚本或跨域跳转的网页可能只显示标题。
- 文件显示 1 秒。网页开始呈现后显示 1 秒，加载失败显示来源信息，等待加载最多 5 秒。临时预览保持原窗口的选中状态。模型快照的 toolPreviews 包含可用尺寸、是否允许、当前类型及排队数量。

## 展示期限

默认时长在调节面板保存，范围为 0 到 86400 整秒。新建时省略 seconds 使用默认值，显式 0 保持打开，正数从操作时刻重新计时。手动打开的窗口默认一直保留。选中临时窗口后，点底栏图钉可取消到期。缩放 1 恢复常规大小，2.5 占满。多窗口使用现有环绕布局。

## 状态何时刷新

每次模型推理前通过 agent/pre-step 读取界面快照，工具完成时也返回新状态。手势、鼠标、键盘和到期关闭共用同一份 Swift 数据。模型在下一次推理看到变化，空闲时保持静默。超过 24 个窗口时，自动快照保留前 20 个和可见、选中项，完整列表通过 broski_state 获取。窗口标题按 120 字符截取，作为数据使用。编号会变化，写操作使用稳定 UUID。

## 权限和范围

开启期间，同一 macOS 用户的本机进程可通过私有目录里的 Unix socket 控制人物和展示。关闭开关立即断开。没有新增网络监听端口，DSH Web 自身的端口由 DSH 管理。启用插件的运行时会将窗口标题（可能含文件名）、类型、布局、期限、人物外观、动作和麦克风是否开启等元数据加入模型上下文和会话记录。快照仅含元数据。打开在线网页、地图或天气可能访问网络。请在可信工作区使用，展示敏感材料前关闭连接。窗口列表与工具控制目前仅支持 Mac。


同一实例中的多个 DSH 会话可以看到同一个 Broski 舞台。窗口标题和界面状态可能随模型请求离开设备。普通文件预览仅展示片段，原始工具输入和结果仍遵循 DSH 自身的模型及会话记录策略。宽屏网页预览会主动访问搜索来源，调节面板可单独关闭。结束使用时关闭本次控制开关，并在启动终端用 Ctrl+C 停止 DSH Web。

## 常见问题

| 现象 | 检查方法 |
| --- | --- |
| 模型找不到 `broski_state` | 确认正在使用通过 `integrations/dsh/run` 新启动的实例。普通桌面窗口和旧 Web 标签页可能仍连接原运行时 |
| 返回 `connected: false` 或提示不可用 | 检查 Mac 应用开关和「已就绪」状态。连接路径按默认包名 `com.joeblau.broski` 定位，同一时间由一个 Broski 实例提供服务 |
| `MISSING_CREDENTIAL` | 在当前 DSH 运行环境核对模型路由和凭据。独立 SDK、Web 和桌面进程可能使用不同配置。已就绪只表示本机连接可用 |
| 有图标但没有临时窗口 | 查看 `broski_state` 中的 `toolPreviews.allowed`、宽度和高度。尝试收起侧栏，并确认工具成功返回了支持的内容 |
| DSH 升级后插件加载失败 | 核对 CLI 版本，以及宿主提供的 `@deepseek-ai/dsh-tools`、`@deepseek-ai/dsh-llm` 和事件字段。这些接口依赖 DSH 版本 |

## 开发验证

从仓库根目录运行以下检查。前两条覆盖插件语法和预览数据提取，第三条覆盖人物、展示、计时、宽屏限制和转写。完整 Swift 测试可移除过滤参数。真实模型验证使用上面的启动步骤。

```sh
node --check integrations/dsh/broski.mjs
node --test integrations/dsh/previews.test.mjs
swift test --package-path Packages/BroskiPersona --filter 'PersonaToolTests|DisplayToolTests|ToolPreviewTests|DictationTests'
```
