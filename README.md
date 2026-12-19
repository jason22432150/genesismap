# GenesisMap

> P06 首次可玩預覽｜尚未正式發行｜MIT

GenesisMap 是一款原創的奇幻文明與多 AI 自主生存沙盒。玩家建立世界，讓不同模型控制部落與重要人物，在共同規則下生存、繁衍、建國、結盟、背叛及戰鬥。

使用 Godot 3D Low Poly 正交渲染與獨立 Rust 模擬核心，目標平台 macOS、Windows、Linux。參考 MMOS 的地圖編輯玩法與俯視操作概念，不複製其專有介面、美術、素材或地圖。

## 下載 P06 預覽

在 [Foundation Actions](https://github.com/jason22432150/genesismap/actions/workflows/foundation.yml) 選 P06 的成功 Run，登入 GitHub 後到 Artifacts 下載對應平台。預覽件保留 14 天。外層與內層封存檔都解壓、保留結構，核對同包的 SHA-256：

- Windows x64：開啟 Play-GenesisMap.cmd
- macOS Apple Silicon／Intel：下載相應版本，執行 Play-GenesisMap.command
- Linux x64：執行 ./play-genesismap.sh

這是含同版 Godot 與平台原生模組的試玩包；不需另裝 Godot、Rust、Python 或伺服器，但不是簽署發行或正式 Release。見 [P06 試玩和實機驗收](docs/P06-PREVIEW.md)。

## 先跑原型

在這個分支的專案根目錄執行。需要 Git、Python 3.9+、Rustup 及平台 C/C++ 編譯工具（Windows 用 MSVC、macOS 用 Xcode Command Line Tools）。Rustup 會依專案鎖定檔安裝 Rust 1.94.0。以下指令不需要模型、API Key、資料庫伺服器或 Steam。

```sh
# 開啟 Godot 視窗。下載固定版 4.4.1-stable，核對 SHA-512，離開後移除暫存引擎。
python3 tools/run_client.py --fetch-engine

# 已安裝同版 Godot 4.4.1 時，可以改用本機執行檔，不下載引擎：
python3 tools/run_client.py --godot /path/to/godot

# 純 Rust 模擬：輸出一個 JSON 世界快照，不開視窗。
cargo run --locked -p genesis-core -- --seed 42 --ticks 20 --population 4
```

Windows 的 Python 啟動器可將 `python3` 換成 `py -3`。首次建置會下載鎖定的 Rust 相依套件。**不需要另開 server。**

### 在完全離線或自訂模型間切換

預設完全離線，部落及居民使用本機傳統規則。啟動雙部落示範後可切「上帝」，打開「AI 管理」指定一個部落或重要人物；選 `local` 不發網路請求。外部連線只在你建立連線並指派 Agent 後使用，詳見 [P05 模型設定與限制](docs/P05-AI.md)。

### 看兩個部落自行發展

切到「地圖編輯」或「上帝」，開啟「雙部落示範」。兩個各 20 人的部落各有起始地點和附近的有限食物／木材／石材，但不是無限補給。按執行並追蹤部落，觀察庫存、聚落、倉庫、工坊、製造及建國。也可自己選地點新增多個部落，或在上帝模式提交採集、建造、製造、交換與政策指令。提交入列和規則真正成功不同，請以部落面板和原生結果為準。

### 先試人物生存

切到「地圖編輯」或「上帝」，按「開啟生存示範」。新世界會放置四種族各一位與附近的有限食物，不會覆蓋存檔。接著在觀察者模式選居民，再按執行或單步，觀察位置、年齡、飢餓、精力、健康及目前活動。

自己的世界需先放可到達的食物，再切到上帝模式點一塊陸地新增居民。生存不使用網路或模型。詳見 [P03 人物生存](docs/P03-SURVIVAL.md)。

### 試做一張地圖

1. 建立有種子的世界（預設 512×512 格）。在 3D 正交視窗平移、四向旋轉、縮放，切換格線。換視角不會改變地圖。
2. 查看一格，或選取矩形區域。選地形筆刷畫森林；用高度工具改變地面，再用平滑工具柔化相鄰格高度。填滿只影響起點相連、原本同地形的格子，選定範圍時不跨出選區。
3. 選內建資源（食物、木材或石材）及儲量；半徑 0 是單點，增加半徑可用密度配置多格。這是資源資料配置，還沒有 NPC 採集或經濟系統。
4. 使用復原／重做比較變化，再按儲存。離開後重新啟動、讀取目前存檔；連存兩次後可切回上一份。編輯歷史只保留在本次工作階段，不會連同存檔還原。SQLite 的兩份紀錄位於同一檔案（`user://world.sqlite3`），不能取代異機備份。

儲存世界資料時仍由 Rust 作為唯一依據，Godot 顯示的是其投影。P01 建立的世界可在 P02 開啟；P02 儲存後使用新版世界格式，**不要用 P01 開啟新版存檔**。若要在兩分支間往返，先另存系統層級的備份。

這是 P06 首次可玩預覽：有本機生存、部落經濟、可選模型、外交與抽象方格對抗；也沒有驗證 1080p/60 FPS。P02 的尺寸、筆刷與歷史限制是原型的可更改安全界限，不是最終規格，詳見 [P02 使用及驗收紀錄](docs/P02-MAP-EDITOR.md)。

## 規劃文件

- [完整 300 項需求](docs/REQUIREMENTS.md)
- [遊戲設計](docs/GDD.md)
- [技術架構](docs/TDD.md)
- [分階段路線與任務](docs/ROADMAP.md)
- [決策及待審閱事項](docs/DECISIONS.md)
- [測試及安全驗收](docs/TESTING.md)
- [延後擴充清單](docs/BACKLOG.md)
- [專案進度](docs/PROGRESS.md)
- [開發規範](AGENTS.md)

## 首次可遊玩版本

手動及隨機地圖、四種智慧種族、人物生存與基礎繁衍、資源交易、部落建國、多 AI 部落、結盟／背叛／戰爭、手動與自動存檔。宗教、神祇、主動魔法、進階政治經濟及獨立伺服器後續實作。

Q300：使用者已要求按文件開始建立本專案；此指示不代表批准未決細節。驗收證據與後續待辦見 [PROGRESS](docs/PROGRESS.md)。
