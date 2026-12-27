# AutoNet for Windows

与 macOS 版 **AutoNet v1.0.0** 完整功能对齐、视觉统一的 Windows 原生客户端。

## 特性亮点
- **单文件极轻绿色版（~300 KB，零外部依赖）**：基于 Windows 10 / 11 系统内置的 `.NET Framework 4.8`（WPF + 系统托盘），无需安装任何运行库或浏览器内核。
- **全协议自动识别**：完整移植 Dr.COM ePortal / 深澜 Srun（`xEncode` + `HMAC-MD5` + `SHA1` + 自定义 Base64）/ 锐捷 ePortal / Dr.COM 经典表单 / 自定义 HTTP，默认内置深大宿舍区 + 教学区档案。
- **绕过系统代理直连**：内置独立 `HttpClientHandler { UseProxy = false }`，开启 Clash / v2rayN 等代理工具时依然畅通认证。
- **DPAPI 本机加密**：密码仅使用 Windows DPAPI（`DataProtectionScope.CurrentUser`）本地加密存储在 `%LOCALAPPDATA%\AutoNet\vault.dat`，绝不上传服务器。
- **跨端脱敏分享码互通**：`autonet://share/v1/...` 分享码与 macOS 版 100% 互通，不含账号密码。
- **托盘常驻与事件触发**：关闭窗口即隐藏至右下角系统托盘并暂停 UI 倒计时；支持网络变化、休眠唤醒、定时巡检、每日定时任务与开机自启（`HKCU\...\Run`）。

## 构建方式

### 方式 1：GitHub Actions 一键构建（推荐，无需本地 Windows 电脑）
将项目推送到 GitHub 后，触发 `.github/workflows/build-windows.yml`（支持 `workflow_dispatch` 手动一键运行），自动编译、执行 `--self-test` 并产出：
- `release/AutoNet-1.0.0-Windows-x64.exe`
- `release/AutoNet-1.0.0-Windows-x64.zip`

### 方式 2：在任意 Windows 10/11 电脑本地构建
```powershell
dotnet build windows\AutoNet.csproj -c Release -o windows\out
windows\out\AutoNet.exe --self-test
```
