# GenesisMap

> P01 基礎原型｜可執行的原生桌面觀測站，不是 P06 首次可遊玩版｜MIT

GenesisMap 是一款原創的奇幻文明與多 AI 自主生存沙盒。玩家建立世界，讓不同模型控制部落與重要人物，在共同規則下生存、繁衍、建國、結盟、背叛及戰鬥。

使用 Godot 3D Low Poly 正交渲染與獨立 Rust 模擬核心，目標平台 macOS、Windows、Linux。參考 MMOS 的地圖編輯玩法與俯視操作概念，不複製其專有介面、美術、素材或地圖。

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

在左側選種子、建立新世界，於 512×512 地圖平移、旋轉、縮放 16×16 格觀測區。選「觀察」只讀座標，選一種地形再點格子即可下筆；也能新增四種族的人物、推進 Tick 並觀察人口。手動儲存在 Godot 的 `user://world.sqlite3`；連續儲存兩次後，「上一份」讀取前一次提交。兩代在同一檔案，不是異機備份。

此原型沒有自動部落、生存行為、外交、戰鬥或模型連線。地形視覺高度不是可編輯的模擬高度，512×512 邏輯地圖也不等於已驗證 1080p/60 FPS。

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
