# GenesisMap

> P06 可玩預覽 + P07 文明實驗｜尚未正式發行｜MIT

GenesisMap 是一款原創的奇幻文明與多 AI 自主生存沙盒。玩家建立世界，讓不同模型控制部落與重要人物，在共同規則下生存、繁衍、建國、結盟、背叛及戰鬥。

使用 Godot 3D Low Poly 正交渲染與獨立 Rust 模擬核心，目標平台 macOS、Windows、Linux。參考 MMOS 的地圖編輯玩法與俯視操作概念，不複製其專有介面、美術、素材或地圖。

## 第一次玩：先從一個部落開始

安裝並開啟包含教學的版本後，首次開啟會看到提示；也可按側欄「更多」→「教學」→「開始新手教學」。你會在獨立的 16 × 16 練習世界放置食物、前進時間，看居民採集。不需要連網或模型金鑰；離開後回到原世界，不會動到手動或自動存檔。見 [新手教學步驟](docs/PLAYER-GUIDE.md#beginner-tutorial)。

## 操作面板

上方固定執行／暫停、單步、速度、模式和設定。載入世界或示範會保留你在本次遊戲選的模式。左側「觀察、地圖、居民、建造、部落、更多」每次只展開一個分類；選中物件或地塊後，右側才會顯示對應資訊。完整入口見[遊戲介面指南](docs/PLAYER-GUIDE.md#clear-hud)。在「設定 → 畫面解析度」可選擇螢幕支援的 1080p、1440p 或 4K；主窗、控制中心與 AI 對話監控台的視窗大小皆獨立於介面比例；拖曳放大顯示更多內容。首次開啟預設基準字級為 22px（可選 12–32px）（不啟用額外大字），主視窗為目前螢幕可用寬、高的二分之一（受最小可操作尺寸及螢幕邊界限制）。系統字體、自訂字級及「放大介面文字」可即時調整，已儲存字級、解析度及手動視窗尺寸優先保留。見[介面顯示與字級](docs/PLAYER-GUIDE.md#fullscreen-typography)。

一般新世界使用自然地形 V3：連續山脈與雪線、雨影乾地、林谷、相連的河流與湖泊，3D 有實際坡度及有限森林、岩石剪影。舊存檔及既有教學／示範保持原地形；新寫入 v21 可讀 v1～v20，舊程式不支援 v21；新世界增加獨立樹果生態與野生動物機會，不再自動放置開局食物箱，舊世界保留原生態。自然資源採盡後依區域隨機再生。獨立兔、鹿、野豬與河魚具備血量、漫遊、受驚逃離及原生狩獵收益，開啟文明紀事的野生動物分頁即可觀察。見 [地形與存檔相容性](docs/PLAYER-GUIDE.md#biome-generation)。

上方另顯示原生世界日期、時刻與當地天氣；晝夜、晴雨／陰雪霧及雷雨效果隨模擬執行、暫停、單步、倍速及存讀檔同步。天氣與生態季節影響自然資源再生機率；晝夜仍不直接改變居民需求。見 [世界時間與天氣](docs/PLAYER-GUIDE.md#world-weather)。

主視窗地圖工具列可按「雙視窗」，將既有世界控制列、控制面板、觀察手札與文明紀事移至獨立控制中心（可縮放、可移到其他螢幕）。寬版副窗同時顯示控制與手札，窄版可用分頁，世界控制與 AI 狀態固定可見。主窗保留完整可互動地圖；按「停駐」／「重新停駐」或關閉副窗即恢復三欄，不重設世界、相機或 AI。設定／AI 嚮導及人工確認仍使用主窗原有安全流程；不支援原生副窗時保留三欄。

## 下載 P06 預覽

在 [Foundation Actions](https://github.com/jason22432150/genesismap/actions/workflows/foundation.yml) 選相應成功 Run，登入 GitHub 後到 Artifacts 下載對應平台（若有）。macOS 新版打包使用 Origin，既有 Actions 預覽仍可依其版本下載。預覽件保留 14 天。外層與內層封存檔都解壓、保留結構，核對同包的 SHA-256：

- Windows x64：開啟 Play-GenesisMap.cmd
- macOS Apple Silicon／Intel：下載相應版本，執行 Play-GenesisMap.command
- Linux x64：執行 ./play-genesismap.sh

這是含同版 Godot 與平台原生模組的試玩包；不需另裝 Godot、Rust、Python 或伺服器，但不是簽署發行或正式 Release。見 [P06 試玩和實機驗收](docs/PLAYER-GUIDE.md#p06-preview)。

## 先跑原型

在專案根目錄執行。需要 Git、Python 3.9+、Rustup 及平台 C/C++ 編譯工具（Windows 用 MSVC、macOS 用 Xcode Command Line Tools）。專案鎖定 Rust 1.94.0（`minimal`，並需要 rustfmt、clippy）。以下指令不需要模型、API Key、資料庫伺服器或 Steam。

```sh
# 安裝專案鎖定的 Rust 工具鏈。
rustup toolchain install 1.94.0 --profile minimal --component rustfmt --component clippy

# 用該工具鏈開啟 Godot 視窗。下載固定版 4.4.1-stable，核對 SHA-512，離開後移除暫存引擎。
rustup run 1.94.0 python3 tools/run_client.py --fetch-engine

# 已安裝同版 Godot 4.4.1 時，可以改用本機執行檔，不下載引擎：
rustup run 1.94.0 python3 tools/run_client.py --godot /path/to/godot

# 純 Rust 模擬：輸出一個 JSON 世界快照，不開視窗。
rustup run 1.94.0 cargo run --locked -p genesis-core -- --seed 42 --ticks 20 --population 4
```

Windows 的 Python 啟動器可將 `python3` 換成 `py -3`。首次建置會下載鎖定的 Rust 相依套件。**不需要另開 server。**

## 開始旁觀 AI 世界

上方「開始 AI 世界」使用六步嚮導：情境、地圖、種族與人口、AI 連線、模型分配、確認開始。可選原始固定示範或有新隨機種子的平原／河谷／林地丘陵；地圖尺寸及各村起始居民可自訂。詳見 [AI 世界開局嚮導](docs/AI-GUIDE.md#快速開始)。

- [雙谷糧約與文明編年史](docs/PLAYER-GUIDE.md)：讓不同 AI 或離線規則自主生活、合作或競爭。
- [雙層 AI 非同步調度與外交會議](docs/AI-GUIDE.md)：世界不等待模型；共用服務容量調度、真實會議發言與原生結盟／和約結果可供觀察。
- [外部模型與 llama.cpp 設定](docs/AI-GUIDE.md#p05-ai)：預設離線；可記住已確認的本機無金鑰連線，只有明確指派外部模型才送出請求。
- [本機 AI 查修 MCP（Windows／Linux）](docs/AI-GUIDE.md#debug-mcp)：預設關閉、不讀取 API Key；由玩家啟用並配對。

## 文件索引

| 文件                                 | 用途                                           |
| ------------------------------------ | ---------------------------------------------- |
| [PLAYER-GUIDE](docs/PLAYER-GUIDE.md) | 新手、操作、地圖、居民、建築、文明、存檔       |
| [AI-GUIDE](docs/AI-GUIDE.md)         | 連線、llama.cpp、Tailscale、MCP 教學及 ID 清單 |
| [REQUIREMENTS](docs/REQUIREMENTS.md) | 300 項原始需求                                 |
| [DESIGN](docs/DESIGN.md)             | 遊戲與技術架構                                 |
| [ROADMAP](docs/ROADMAP.md)           | 開發路線與延後擴充                             |
| [DECISIONS](docs/DECISIONS.md)       | 已確認與待審閱事項                             |
| [TESTING](docs/TESTING.md)           | 測試、安全和驗收                               |
| [PROGRESS](docs/PROGRESS.md)         | 歷史實作、CI 證據與待辦                        |

開發時請遵循 [AGENTS.md](AGENTS.md)。

## 首次可遊玩版本

手動及隨機地圖、四種智慧種族、人物生存與基礎繁衍、資源交易、部落建國、多 AI 部落、結盟／背叛／戰爭、手動與自動存檔。宗教、神祇、主動魔法、進階政治經濟及獨立伺服器後續實作。

Q300：使用者已要求按文件開始建立本專案；此指示不代表批准未決細節。驗收證據與後續待辦見 [PROGRESS](docs/PROGRESS.md)。

### 對話與學習啟動設定（P07-T49-R03）

```dotenv
GENESIS_AI_DIALOGUE_MODE=true
GENESIS_AI_LEARNING_MODE=false
GENESIS_AI_LEARNING_LIMIT=12
```

P07-T51-R02：原始碼版的 AI 管理清單支援直接編輯、移除及重新載入 .env 來源，確認後精確同步來源和記憶、保留其他設定，沒有自動推論。打包版不讀寫 checkout .env。

三個全域設定共用於所有來源；真人對話預設開，學習預設關，額度可選 12/24/48。重開遊戲套用 `.env`；手動對話開關本次有效。學習 true 僅在之後人員明確指派符合原資格的雙谷不限次數模型時預啟用，不會自動建立模型或連線。學習額度及停用可在遊戲中調整，既有使用量與預留仍有效。詳見 [AI 使用指南](docs/AI-GUIDE.md)。
