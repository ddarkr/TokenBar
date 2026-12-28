<p align="center"><img src="docs/screenshots/icon.png" width="92" alt=""></p>
<h1 align="center">TokenBar</h1>
<p align="center">
  <strong>在 macOS 菜单栏查看 AI 编程用量的开源应用。</strong><br>
  <sub>macOS 14+ &nbsp;·&nbsp; Apple 芯片 &nbsp;·&nbsp; MIT</sub>
</p>
<p align="center"><a href="README.md">English</a> · <a href="README.ko.md">한국어</a> · <a href="README.zh-TW.md">繁體中文</a> · <b>简体中文</b></p>

<p align="center">
  <img src="docs/screenshots/dashboard.png" width="100%" alt="TokenBar 展示 9 个模型的预估费用、各模型每日 token 用量与 3D 活动图（30 天示例数据）">
</p>

TokenBar 读取 **Claude Code**、**Codex**、**Cursor**、**OpenCode**、**Gemini CLI** 等工具已保存在 Mac 上的会话日志。菜单栏可以显示今天的 token 用量、预估费用、实时每分钟 token 数或剩余订阅额度。用量越快增长，速率计的柱条就越高。

## 用量面板

点击菜单栏图标，查看所有工具的汇总数据，也可以单独选择一个工具。

- **用量趋势** — 在折线图、堆叠条形图、热力图和 3D 活动图之间切换。在**条形图**中，按模型或智能体比较最近 7、14 或 30 天的 token 数或预估费用。将鼠标移到某一天可查看当天用量最多的几项，点击柱子可查看完整明细。
- **订阅额度** — 查看额度重置时间。对于支持的订阅，还可以对比当前和过去的额度消耗速度。
- **费用明细** — 按预估费用查看模型和智能体排名，了解输入、输出和缓存分别用了多少 token。

<details>
<summary><strong>查看截图</strong> · 概览、额度、每小时用量、智能体与设置</summary>

<p align="center"><sub>所有截图均使用示例数据。</sub></p>
<table>
  <tr>
    <td align="center" width="50%"><b>概览</b><br>今日用量与最紧张的额度<br><br><img src="docs/screenshots/overview.png" width="340" alt="用量趋势和剩余额度"></td>
    <td align="center" width="50%"><b>额度</b><br>会话与每周额度的重置时间<br><br><img src="docs/screenshots/quota.png" width="340" alt="Claude Code 会话额度变化"></td>
  </tr>
  <tr>
    <td align="center"><b>每小时用量</b><br>各时段的 token 数与费用<br><br><img src="docs/screenshots/hourly.png" width="340" alt="每小时用量时间线"></td>
    <td align="center"><b>智能体</b><br>各智能体的消息数、token 数与费用<br><br><img src="docs/screenshots/agents.png" width="340" alt="智能体费用明细"></td>
  </tr>
  <tr><td colspan="2" align="center"><b>设置</b><br>选择菜单栏文字、图标和动画速度<br><br><img src="docs/screenshots/settings.png" width="760" alt="已选择速率计的菜单栏设置"></td></tr>
</table>
</details>

打开面板后，按 <kbd>⌘</kbd> + <kbd>1</kbd> 查看全部工具，按 <kbd>⌘</kbd> + <kbd>2</kbd>–<kbd>9</kbd> 选择工具，在概览中按 <kbd>⌘</kbd> + <kbd>G</kbd> 切换图表。

## 安装与更新

**首次安装：** 从[最新版本](https://github.com/ddarkr/TokenBar/releases/latest)下载 DMG，退出正在运行的旧版。打开 DMG，将 `TokenBar.app` 拖入“应用程序”文件夹。2.5.0 之前的版本需要手动升级一次。临时签名（ad-hoc）版本未经 Apple 公证，Gatekeeper 可能会阻止首次启动。只有在确认下载来源可信时，才可前往**系统设置 → 隐私与安全性 → 仍要打开**。

**更新：** 默认情况下，Sparkle 每天从 GitHub Releases 检查并下载新的稳定版，在你退出 TokenBar 时安装。你可以在**设置 → 关于**中关闭自动安装或自动检查，也可以立即检查更新。原有设置和本地用量记录会保留。

**从源码构建：** 安装 Xcode 27 和 Rust，在仓库根目录运行：

```sh
make bundle
```

退出 TokenBar，将 `dist/TokenBar.app` 复制到“应用程序”文件夹。构建时未配置[更新源和公钥](docs/knowledge/release.md#sparkle-setup)的版本需要手动更新。

## 数据与网络访问

TokenBar 在 Mac 上解析日志并保存用量记录。更新模型价格时，应用可能会联网下载价格表。查询实时额度时，应用会使用你已登录的账号访问受支持的服务商接口。预估费用可能与实际账单不同。

## 许可证与致谢

[MIT 许可证](LICENSE) · [贡献指南](CONTRIBUTING.md) · [开发文档](docs/knowledge/README.md)

TokenBar 源自 handlecusion 的 tokcat，Nanako 将其分支重写为原生 macOS 应用。Rust 引擎源自 Junho Yeo 的 tokscale 和 Nanako 维护的 tokscale-core 分支。菜单栏猫咪动画和额度预测分别参考了 Takuto Nakamura 的 RunCat 和 Peter Steinberger 的 CodexBar。
