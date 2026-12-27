# 給 AI 查修 GenesisMap：本機 MCP

這是**控制你眼前這一場遊戲**的開發工具，不是居民使用的模型連線。預設關閉；不修改存檔格式、不開區網服務、不啟動外部模型。建議先開測試世界，並只配對信任的本機 MCP 用戶端。只需安裝 Python 3.9+；不需要安裝 pip 套件。

## 第一次使用（Windows / Linux）

1. 完整解壓同版遊戲，照 START-HERE 開啟。**設定 → 啟用本機 AI 查修（本次遊戲）→ 複製本次配對碼**。這是暫時性密鑰，包含埠號。不要貼到 AI 對話、Issue 或版本庫。
2. 用戶端設定中填入解壓後的 `mcp/genesismap_mcp.py` **絕對路徑**，以及本次 `GENESIS_MCP_PAIR`。用戶端與遊戲必須執行在同一台電腦及同一個網路命名空間。雲端代理不能直接連你的本機遊戲。
3. 在用戶端重新載入該 MCP，請 AI「列出 GenesisMap 的工具，讀取目前 tick」。成功時 `state` 回傳眼前的數字。若只見工具清單但無法讀取世界，表示 stdio 已啟動但遊戲尚未配對。
4. 關閉遊戲或取消勾選立即撤銷舊碼。下次使用請複製新碼並更新用戶端設定；避免將含環境變數的設定檔加入 Git。端口只監聽 127.0.0.1。跨機、透過 SSH、公網部署與 HTTP transport 皆不支援。

**Cursor／Claude Desktop**：在本機 MCP servers 設定中加入以下項目。Windows 用已安裝的 `python.exe` 絕對路徑；如果只安裝 Python Launcher，改 `command` 為 `py`，並把 `-3` 放在 args 第一項：

```json
{
  "mcpServers": {
    "genesismap": {
      "command": "C:\\Python313\\python.exe",
      "args": ["C:\\Games\\GenesisMap\\mcp\\genesismap_mcp.py"],
      "env": { "GENESIS_MCP_PAIR": "<只貼在這裡的本次配對碼>" }
    }
  }
}
```

**Codex**：在使用者自己的 `~/.codex/config.toml` 加入（路徑及配對值均須替換）：

```toml
[mcp_servers.genesismap]
command = "python3"
args = ["/home/me/Games/GenesisMap/mcp/genesismap_mcp.py"]
env = { GENESIS_MCP_PAIR = "<本次配對碼>" }
```

## 從 AI 開始一次實際查修

「先讀 state；切到地圖編輯模式，打開地圖分類，選塗繪工具；把座標 (4,3) 設成森林，讀回地形並拍遊戲畫面。不要呼叫模型或覆寫存檔。」

1. `set {id:"Mode",value:1}`、`invoke {id:"TabMap"}`。
2. `set {id:"Tool",value:2}`、`set {id:"Terrain",value:1}`。選單索引由 0 開始；可先用 `get` 查目前選項。
3. `map {action:"edit",x:4,y:3}`，看 `terrain` 與遊戲訊息。用 `screenshot {}` 看該視窗。無實際顯示器（headless）不能截圖。
4. 要復原：`invoke {id:"Undo"}`。地圖選格不會幫你暗中畫地；繪圖模式下請先切回「檢視」再 select。
5. AI 提交 Save、Load、建立世界、觸發模型、多格地圖覆寫／復原，或可能間接消耗外部模型預算的指令（含已連外模型的執行中加速），會先收到 `pending / ticket`。你在遊戲確認、拒絕或等待逾時。AI 用 `approval_status` 查結果；**不能自行批准**。情境若改變，請先暫停再重送。確認畫面不會出現在 MCP 截圖中。`dispatched` 只表示送到原有遊戲邏輯，世界是否接受／排隊請讀回狀態與事件。

## 工具與涵蓋範圍

| 工具 | 用途 |
| --- | --- |
| inventory / get | 依穩定 ID 列出控制項、種類、可見與可用狀態；get 提供選項及範圍 |
| set / invoke | 經過檢核，沿用設定欄／按鈕原有操作；先開對應面板及模式，不能跳過遊戲規則 |
| state / map | 暫停、速度、模式、時間、地圖與角色統計；指定 tile 檢視、對焦、生成、畫地形、矩形選取 |
| diagnostics | entities 用 kind=resident + resident_id；events 為近期原生事件；ai 為連線、計數、最近錯誤與已驗證的決策；audit 為最近 64 次 MCP 操作，不記入參數或憑證 |
| screenshot | 遊戲 viewport PNG（最長 960×720），不拍桌面或其他應用程式 |
| save_slots / backup | 檢查手動、自動及查修備份槽是否存在。暫停後用 backup(create/restore/restore_previous) 在專用槽輪替備份；不是異地備份。原遊戲的 Save/Load/Previous/AutoLoad/AutoPrevious 保持原有行為 |
| approval_status | 用短效 ticket 讀取本次人工授權結果 |

遊戲設定群包含時間、七區導覽、視角、地形／資源／筆刷、居民、部落建築／製造／交易、外交、教學、雙谷與文明六個角色、角色決策預算、模型設定與遊戲顯示。具體 ID 見 [逐項清單](DEBUG-MCP-INVENTORY.md)。AI 連線頁可編輯端點草稿、模型與 profile ID，選角色、分配已存設定、調整間隔及上限。提交／替換 profile 及送出模型決策必須人工同意。已存在的連線只公開 Rust 明確列出的資訊，**不回傳已儲存 URL、金鑰、提示詞、模型原始回應或私有推理**。MCP 不能設定或移除 OS keychain；Tailscale HTTP 信任勾選只能由你自己操作。

不提供任意腳本、SQL、磁碟路徑、OS 滑鼠鍵盤、系統日誌、彈窗確定鍵或其他程序的截圖。不取代 GPU profiler／IDE 程式碼除錯器。配對不是作業系統安全邊界：若有人能讀你的用戶端環境、剪貼簿或帳號，請關閉配對並換碼。
