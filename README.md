# AutoNet

> 极简、无感、免费的校园网自动认证与断网守护工具（支持 **macOS** 与 **Windows** 双端）。

## 核心特性

- **极致轻量原生**：macOS 原生 SwiftUI 通用包（Apple Silicon & Intel）仅 **2.9 MB**；Windows 原生 WPF 单文件（`.NET Framework 4.8` 免运行库）仅 **~300 KB**。
- **自动识别主流高校协议**：内置 Dr.COM ePortal、深澜 Srun、锐捷 ePortal、Dr.COM 经典表单与自定义 HTTP 引擎，粘贴学校登录网址即可自动探测。
- **深大开箱即用**：默认内置深圳大学宿舍区（Dr.COM）与教学区（深澜）双档案，支持多网络切换与定时/断网/休眠唤醒自动重连。
- **跨端脱敏分享码**：支持导出不含个人学号与密码的 `autonet://share/v1/...` 分享码，macOS 与 Windows 室友互相粘贴即用。
- **隐私零上传**：学号与密码仅使用系统级加密库本地保存（macOS Keychain / Windows DPAPI），认证请求绕过代理直连校园网关，不经过任何第三方服务器。

## 下载使用

前往本仓库右侧 **[Releases](../../releases/latest)** 下载对应版本：

- **macOS（macOS 13.0+ · M 系列 & Intel 通用）**：下载 `AutoNet-1.0.0-macOS-Universal.dmg`
- **Windows（Windows 10 / 11 · 64 位免安装）**：下载 `AutoNet-1.0.0-Windows-x64.exe`

### 首次打开说明（个人免费未签名版本）

- **macOS**：把 `AutoNet.app` 拖入「应用程序」后，右键选择「打开」；如遇系统拦截，在终端执行一次：
  ```bash
  xattr -cr /Applications/AutoNet.app
  ```
- **Windows**：双击 `AutoNet-1.0.0-Windows-x64.exe` 运行；如弹出 SmartScreen 蓝色提示框，点击 **「更多信息」→「仍要运行」** 即可。

## 目录结构

```text
├── Sources/                # macOS 原生 SwiftUI 源码
├── windows/                # Windows 原生 WPF (.NET Framework 4.8) 源码
├── website/                # 产品官网单页（自动部署至 GitHub Pages）
├── release/                # macOS 发行包
├── build.sh                # macOS 本地编译脚本
├── package_release.sh      # macOS DMG / ZIP 打包脚本
└── .github/workflows/      # Windows 云端自动编译发版 & 官网自动部署工作流
```

## 免责声明

本项目为个人独立开发的第三方校园网辅助工具，仅用于简化正常的校园网登录认证流程，与任何高校官方无关。请遵守所在学校的校园网使用规范。
