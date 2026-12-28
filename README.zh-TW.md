<p align="center"><img src="docs/screenshots/icon.png" width="92" alt=""></p>
<h1 align="center">TokenBar</h1>
<p align="center">
  <strong>在 macOS 選單列查看 AI 程式開發用量的開放原始碼 App。</strong><br>
  <sub>macOS 14+ &nbsp;·&nbsp; Apple 晶片 &nbsp;·&nbsp; MIT</sub>
</p>
<p align="center"><a href="README.md">English</a> · <a href="README.ko.md">한국어</a> · <b>繁體中文</b> · <a href="README.zh-CN.md">简体中文</a></p>

<p align="center">
  <img src="docs/screenshots/dashboard.png" width="100%" alt="TokenBar 顯示 9 個模型的預估費用、各模型每日 token 用量與 3D 活動圖（30 天範例資料）">
</p>

TokenBar 讀取 **Claude Code**、**Codex**、**Cursor**、**OpenCode**、**Gemini CLI** 等工具已儲存在 Mac 上的工作階段紀錄。選單列可以顯示今天的 token 用量、預估費用、即時每分鐘 token 數或剩餘訂閱額度。每分鐘用掉的 token 越多，速率計的長條就越高。

## 用量面板

點一下選單列圖示，查看所有工具的合計用量，也可以只看其中一個工具。

- **用量趨勢** — 在折線圖、堆疊長條圖、熱圖和 3D 活動圖之間切換。在**長條圖**中，依模型或代理程式比較最近 7、14 或 30 天的 token 數或預估費用。將指標移到某一天可查看當天用量最高的幾個項目，點一下長條可查看完整明細。
- **訂閱額度** — 查看額度重設時間。如果訂閱方案支援，還能比較目前與過去的額度消耗速度。
- **費用明細** — 依預估費用查看模型和代理程式排名，了解輸入、輸出和快取各用了多少 token。

<details>
<summary><strong>查看截圖</strong> · 總覽、額度、每小時用量、代理程式與設定</summary>

<p align="center"><sub>所有截圖均使用範例資料。</sub></p>
<table>
  <tr>
    <td align="center" width="50%"><b>總覽</b><br>今日用量與最吃緊的額度<br><br><img src="docs/screenshots/overview.png" width="340" alt="用量趨勢與剩餘額度"></td>
    <td align="center" width="50%"><b>額度</b><br>工作階段與每週額度的重設時間<br><br><img src="docs/screenshots/quota.png" width="340" alt="Claude Code 工作階段額度變化"></td>
  </tr>
  <tr>
    <td align="center"><b>每小時用量</b><br>各時段的 token 數與費用<br><br><img src="docs/screenshots/hourly.png" width="340" alt="每小時用量時間軸"></td>
    <td align="center"><b>代理程式</b><br>各代理程式的訊息數、token 數與費用<br><br><img src="docs/screenshots/agents.png" width="340" alt="代理程式費用明細"></td>
  </tr>
  <tr><td colspan="2" align="center"><b>設定</b><br>選擇選單列文字、圖示和動畫速度<br><br><img src="docs/screenshots/settings.png" width="760" alt="已選取速率計的選單列設定"></td></tr>
</table>
</details>

開啟面板後，按 <kbd>⌘</kbd> + <kbd>1</kbd> 查看所有工具，按 <kbd>⌘</kbd> + <kbd>2</kbd>–<kbd>9</kbd> 選擇工具，在總覽中按 <kbd>⌘</kbd> + <kbd>G</kbd> 切換圖表。

## 安裝與更新

**首次安裝：** 從[最新版本](https://github.com/ddarkr/TokenBar/releases/latest)下載 DMG，結束執行中的舊版。開啟 DMG，將 `TokenBar.app` 拖入「應用程式」檔案夾。2.5.0 之前的版本需要手動升級一次。臨時簽署（ad-hoc）的版本未經 Apple 公證，Gatekeeper 可能會阻擋首次開啟。只有在確認下載來源可信時，才前往「系統設定 → 隱私權與安全性 → 強制打開」。

**更新：** Sparkle 預設每天從 GitHub Releases 檢查並下載新的穩定版，在你結束 TokenBar 時安裝。你可以在「設定 → 關於」關閉自動安裝或自動檢查，也可以立即檢查更新。原有設定與本機用量紀錄會保留。

**從原始碼建置：** 安裝 Xcode 27 和 Rust，在專案根目錄執行：

```sh
make bundle
```

結束 TokenBar，將 `dist/TokenBar.app` 複製到「應用程式」檔案夾。建置時未設定[更新來源與公鑰](docs/knowledge/release.md#sparkle-setup)的版本需要手動更新。

## 資料與網路存取

TokenBar 在 Mac 上解析紀錄並儲存用量歷史。更新模型價格時，App 可能會連線下載價目表。查詢即時額度時，App 會使用你已登入的帳號連線至支援的服務供應商。預估費用可能與實際帳單不同。

## 授權與致謝

[MIT 授權條款](LICENSE) · [貢獻指南](CONTRIBUTING.md) · [開發文件](docs/knowledge/README.md)

TokenBar 源自 handlecusion 的 tokcat，Nanako 將其分支重寫為原生 macOS App。Rust 引擎源自 Junho Yeo 的 tokscale 和 Nanako 維護的 tokscale-core 分支。選單列貓咪動畫與額度預測分別參考了 Takuto Nakamura 的 RunCat 和 Peter Steinberger 的 CodexBar。
