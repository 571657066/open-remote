# OpenRemote

开源远程桌面客户端和自建服务端。 / Open-source remote desktop client and self-hosted server.

疑似漏洞请[私下报告](SECURITY.md)，请勿在公开 Issue 中披露细节。 / [Report suspected vulnerabilities privately](SECURITY.md).

## 本地运行 / Run locally

安装 Go（版本见 [go.mod](go.mod)）和 Flutter（Dart 版本见 [pubspec.yaml](apps/openremote/pubspec.yaml)）。在仓库根目录启动本地服务。
Install Go and Flutter with the versions specified above. Start the server from the repository root.

```sh
go run ./cmd/open-remote signal -account-dir .build/accounts
```

在第二个终端从仓库根目录运行桌面客户端。 / Run the desktop client from the root in another terminal.

```sh
./scripts/fetch-fonts.sh
cd apps/openremote
flutter pub get --enforce-lockfile
flutter run -d macos
```

Web 构建请在下载字体后从根目录执行 `./scripts/build-web.sh`。 / For the web client, fetch fonts and run `./scripts/build-web.sh` from the root.

## 自建服务升级 / Upgrading a self-hosted server

升级前请核对 [部署示例](deploy/.env.example) 中的密钥、邮件和管理员变量名。旧前缀已停用，请将对应变量改用 `OPENREMOTE_` 前缀，保留原值。

Before upgrading, check the secret, mail and administrator settings against the [deployment example](deploy/.env.example). The old prefix is no longer read. Rename those variables to use `OPENREMOTE_` and keep their values.

[CPAL-1.0](LICENSE) · [署名 / Attribution](NOTICE) · [第三方许可 / Third-party licenses](THIRD_PARTY.md) · [参与贡献 / Contributing](CONTRIBUTING.md)
