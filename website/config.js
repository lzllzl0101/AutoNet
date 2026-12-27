/**
 * AutoNet 官网配置文件（macOS + Windows 双端）
 * 上线前只需修改下面对应字段，无需改动 index.html
 */
window.AUTONET_CONFIG = {
  // 当前版本号与安装包信息
  version: "1.0.0",
  macFileName: "AutoNet-1.0.0-macOS-Universal.dmg",
  macRequirement: "macOS 13.0+ · Apple Silicon & Intel 通用",
  macSize: "2.9 MB",

  windowsFileName: "AutoNet-1.0.0-Windows-x64.exe",
  windowsRequirement: "Windows 10 / 11 (64-bit) · 免安装单文件 EXE",
  windowsSize: "~300 KB",

  // 方式 A（最省心）：填写你的 GitHub 仓库（格式："用户名/仓库名"）
  // 填好后会自动拼出 GitHub Releases 双端下载直链与仓库主页链接
  githubRepo: "",

  // 方式 B（强烈推荐，国内直连高速）：把安装包传到 123云盘 / 蓝奏云 / Gitee 后填入链接
  // 若留空，按钮将自动回退使用上方 githubRepo 拼出的 GitHub Releases 链接
  macPrimaryUrl: "",
  windowsPrimaryUrl: "",

  // 校园网交流与适配反馈群（选填）
  qqGroupNumber: "",
  qqGroupJoinUrl: "",
  contactNote: "如需适配你的学校或反馈问题，欢迎联系作者",

  // 赞赏收款码图片路径（把收款码放到 website/assets/ 目录下并填入路径即可）
  // 例如：sponsorWechatImg: "assets/wechat-sponsor.png"
  sponsorWechatImg: "",
  sponsorAlipayImg: ""
};
