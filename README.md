# Codex Model Switcher

一个原生 macOS 菜单栏工具，用来在 Codex 的三种工作模式之间切换，并查看当天的本地 Token 用量：

- OpenAI / GPT
- OpenAI 主模型 + DeepSeek Subagent
- DeepSeek 主模型

## 安全设计

DeepSeek API Key 通过应用内的“🔑 DeepSeek 设置”录入，只保存在 macOS 钥匙串。应用会把 Key 注入当前用户的 `launchd` 会话，让 Codex 通过 `DEEPSEEK_API_KEY` 环境变量读取。Key 不会写入 `config.toml`、日志、源码或 Git 仓库。

> 切勿在 Issue、聊天、截图或配置文件中粘贴真实 Key。怀疑泄露时请立即在 DeepSeek 控制台撤销并重新生成。

## 下载和使用

1. 从 GitHub Releases 下载 macOS ZIP，解压后把应用拖到“应用程序”。
2. 首次运行如果 macOS 提示未认证开发者，请在 Finder 中右键应用并选择“打开”。当前公开构建使用 ad-hoc 签名，尚未做 Apple Developer ID 公证。
3. 点击“🔑 DeepSeek 设置”，录入 API Key。
4. 等正在运行的 Codex 任务结束，再选择模型；应用会验证配置并重启 Codex。

纯 DeepSeek 模式会在 `~/.codex/config.toml` 中写入不含密钥的 provider 配置。每次修改前都会创建 `~/.codex/config.toml.before-provider-switch` 备份。

“GPT + DS Subagent”模式要求先安装 `v4_flash_worker` agent 与 Hook。本工具只检测安装状态，不会静默下载或执行远程脚本。

## 本地用量图表

图表只扫描 `~/.codex/sessions` 中当天的本地 JSONL 会话，分别显示真实用量与带 `synthetic_usage_test` 标记的测试数据。数据不会上传。

## 从源码构建

需要 macOS、Xcode Command Line Tools 和 Python 3：

```bash
git clone https://github.com/TUARAN/codex-model-switcher.git
cd codex-model-switcher
chmod +x build.sh scripts/*
./build.sh
```

产物：`build/Codex Model Switcher.app` 与 `dist/Codex-Model-Switcher-1.0.0-macOS.zip`。构建同时包含 Apple Silicon 和 Intel 架构。

## 配置兼容性

当前 DeepSeek provider 使用 `https://api.deepseek.com`、`responses` wire API 与 `DEEPSEEK_API_KEY`。Codex 的自定义 provider 行为可能随版本变化；切换失败时，备份文件可用于恢复。

## 隐私

- 不联网采集遥测。
- 不读取 Key 明文用于展示。
- 不上传本地会话或用量。
- 仓库不接受包含凭据的示例配置。

MIT License
