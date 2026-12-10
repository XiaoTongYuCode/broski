# Broski 的 Codex 操作预览（macOS 原型）

插件独立于 DSH。它监听 [Codex 工具事件](https://developers.openai.com/codex/hooks/)，在人物舞台上临时显示电脑或浏览器画面。它不会切换语音模型，也不会向 Codex 授予新的操作权限。

## 安装与启用

需要带「Codex 操作预览」的 macOS 版 Broski、系统 Python 3 和支持插件及 Hooks 的 Codex。在仓库根目录或插件解压目录运行：

```sh
codex plugin marketplace add "$PWD"
codex plugin add broski-preview@broski-local
```

1. 在 Codex 的 Hooks 设置或 CLI 的 `/hooks` 中审阅插件命令，确认信任后新开会话。
2. 打开 Broski 右侧控制面板，确认「允许本机 Agent 控制」已开启。该接口也允许同一用户的本机进程控制人物和展示窗口。
3. 想看到工具实际返回的画面，请在「Codex 操作预览」开启「允许显示工具返回的截图」，留空固定共享。让 Codex 打开网页并截图。工具返回图片后，舞台会短暂显示「工具截图」。
4. 需要连续画面时，用「固定共享」选择电脑或浏览器窗口。调用期间会显示该窗口，收到工具截图后优先展示截图。两类预览可同时显示，不接管鼠标焦点。每次启动需重新设置。

## 行为与限制

- 每类固定共享一个窗口。切换应用或标签页时，预览仍显示所选窗口的当前内容，可能与操作目标不同。请避免选择含敏感内容的窗口。
- 只识别发出相应事件的工具。共享 REPL 根据调用代码推测类别，别名或混合调用可能误判。没有可共享窗口的后台浏览器无法直播。
- 可选「允许显示工具返回的截图」，默认关闭。匹配的 MCP 返回图片时，可在结束时显示最后一张符合限制的截图。支持 PNG、JPEG、WebP，Base64 最多 100 万字符。缺少画面时不弹空窗。
- 实时采集使用系统单窗口共享，最多 6 帧每秒、1280 × 900，不采集声音。短调用最多等待首帧 5 秒。画面首次出现后至少保留 1 秒，同类并发调用全部结束后收起。中断或会话结束会清理，漏收结束事件时单次调用最多跟踪 5 分钟。超过 16 MiB 的事件可能被跳过。
- 插件只通过本机 Unix 套接字发送类别、阶段、散列标识和可选图片。预览不写入文件，不上传画面。Broski 未运行时插件跳过处理。

## 移除

在面板移除共享窗口并关闭截图即可停止显示。彻底卸载可运行：

```sh
codex plugin remove broski-preview@broski-local
codex plugin marketplace remove broski-local
```

卸载后新开 Codex 会话。若仍有活动预览，移除对应共享窗口可立即清除。


## 测试

在仓库根目录运行以下命令。最后一项需要已登录桌面的 Mac，会临时打开本地 WebKit 测试页和预览窗，只采集测试进程自己的网页窗口。测试检查页面切换前后的像素、截图替换和自动收起。

```sh
python3 -B -m unittest discover -s integrations/codex/tests
scripts/test.sh --filter CodexPreviewTests
BROSKI_TEST_CAPTURE=1 scripts/test.sh --filter CodexLiveTests
```
