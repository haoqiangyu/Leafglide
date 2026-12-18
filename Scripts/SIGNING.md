# Leafglide 的 Mac 独立分发

本项目通过 DMG 在 Mac App Store 之外分发。账号、证书和公证凭据分别承担团队授权、签署软件和向 Apple 提交验证的职责。预览版的本机临时签名无法用于商业分发。

## 证书准备

1. 在 [Apple Developer 账号](https://developer.apple.com/account/)确认 Apple Developer Program 会员有效，并选择发行方团队。Apple 的[申请说明](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)将手动创建 Developer ID 证书的角色列为 Account Holder。
2. 在 Xcode 设置的 Apple Accounts 中选择团队，进入 Manage Certificates，查看 **Developer ID Application**。如果团队已有签名机或签名身份，请优先在原机执行，或由团队通过安全渠道导入含配套私钥的身份。仅有下载的 .cer 文件、Apple Development 或 Apple Distribution 证书都不能满足这里的签名检查。不要撤销仍在使用的证书。
3. 如需创建且具有权限，可在证书管理窗口使用加号创建 Developer ID Application。也可在钥匙串访问中[生成证书签名请求](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request/)，在开发者网站的 Certificates 中选择 Developer ID Application，提交请求并在生成请求的 Mac 上安装证书。详见 [Xcode 签名身份管理](https://developer.apple.com/documentation/xcode/sharing-your-teams-signing-certificates)。
4. 在项目根目录运行 `python3 -B Scripts/signing.py check`。默认检查不联网，不打开应用，不会提交公证。若有多个有效身份，可在本机用 `security find-identity -v -p codesigning` 核对，再设置 `SIGN_IDENTITY` 为选定证书的完整名称。重名身份需先由团队核查。

## 配置公证

已有可用的 notarytool 钥匙串配置时设置环境变量 `NOTARY_PROFILE` 为该配置名称即可。首次使用 Apple 账号时按 [Apple 的说明](https://support.apple.com/en-us/102654)在已启用双重认证的账号下生成 App 专用密码。请在本机交互式终端执行下列命令。

```sh
python3 -B Scripts/signing.py configure
```

按提示输入账号邮箱，随后在 Apple 工具的安全提示中输入 App 专用密码。脚本从所选证书推导 Team ID，默认配置名为 `Leafglide-团队ID`。配置会联系 Apple 验证凭据并写入或更新钥匙串的对应条目，不上传应用。无需在源码、终端命令、聊天或日志里提供密码、私钥、验证码。若团队用 App Store Connect API 密钥，可按 [Apple 公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)配置本机钥匙串并指定对应配置名。

## 生成正式候选包

以下命令会执行测试、构建和签名，向 Apple 公证服务上传签名后的 DMG，等待明确的 Accepted 结果，并装订与验证票据。钥匙串可能要求确认私钥访问，应当在签名机上运行。该命令不发布到商店或更新服务器。

```sh
python3 -B Scripts/signing.py release
```

发布脚本会为主程序、解析器和快速查看扩展分别构建 arm64 和 x86_64，并检查三个可执行文件都包含两种架构。成功后可在 `dist/` 找到 `Leafglide-版本号-universal.dmg` 及同名的 `.sha256` 文件。失败时原有发行包保留。如有提交编号，可在本机用 `xcrun notarytool log <提交编号> --keychain-profile <配置名>` 查看失败原因。

发布前挂载 DMG，验证其中的应用和扩展，核对版本号与源代码标签。建议分别在 Apple Silicon 和 Intel Mac 上检查首次启动、打开文件与 Finder 空格预览。在发行说明中列出实际验证范围。
