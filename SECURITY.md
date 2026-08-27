# Security Policy

请不要通过公开 Issue 提交 API Key、Token、完整 `config.toml` 或包含敏感内容的会话日志。

如果发现安全问题，请通过 GitHub 的私密安全报告功能联系维护者。若凭据已经暴露，请先在对应服务商控制台撤销凭据。

发布前应运行 `./scripts/check-secrets.sh`。它只做保守的静态模式检查，不能代替人工审查。
