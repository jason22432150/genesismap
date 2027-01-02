# 開發路線與任務（提案，待審閱）

## P00 需求、文件與授權

- P00-T01～T14：14 輪需求討論（已取得使用者選項；非程式驗收）。
- P00-T15：整理需求、架構、測試、擴充及初始化文件。驗收：Q001～Q300 連續且無重複；文件可讀、無未確認重大決策視為已批准。當前審閱稿。
- P00-T16：使用者審閱、處理疑問並明確授權。驗收：留下確認紀錄。此任務完成前不得進入 P01。

## P01～P14（提案）

各任務起始修訂 R01；同一任務修正增加 R 編號。表中相依條件是階段最早開始條件，同階段任務依序。完成條件另包含必要測試及當前 commit CI，重大里程碑交付可遊玩版本。所有任務尚未開始。

### P01 基礎架構

相依：P00-T16

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P01-T01 | 工具鏈與授權 | 驗證 Godot/Rust 綁定和 ECS 選型；建立 MIT LICENSE、版本鎖及 Monorepo；CI 編譯測試各目標。 |
| P01-T02 | 獨立核心 | Rust headless 運行固定 Tick、種子、指令與事件；同種子同指令得到一致狀態。 |
| P01-T03 | 基礎持久化 | SQLite schema、交易式手動儲存及讀取、上一份備份；中斷寫入可保留上一份有效存檔。 |

### P02 地圖原型

相依：P01

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P02-T01 | 地圖資料 | 方格、七種首版地形、Chunk、種子隨機地圖；512×512 可載入與區域更新。 |
| P02-T02 | 3D 地圖 | 原創 Low Poly 正交視角，縮放、四向旋轉、格線；地形可辨識且不變更模擬資料。 |
| P02-T03 | 地圖編輯 | 筆刷、高度、平滑、填滿、選取、資源配置與撤銷基本操作；合法性驗證及存檔重開一致。 |

### P03 人物與生存

相依：P02

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P03-T01 | 角色與人口 | 四種族角色、需求、基礎生命週期及繁衍；人口達 1,000 拒絕新增。 |
| P03-T02 | NPC 行為 | Utility AI／行為樹、移動、分區尋路、資源採集、工作；可自行維持基礎生存。 |
| P03-T03 | 互動介面 | 生成／追蹤角色、人物資訊、觀察者、基本上帝權限、暫停／加速／步進；繁中英文基本介面。 |

### P04 部落及聚落

相依：P03

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P04-T01 | 部落設定 | 玩家自訂部落數量、初始人口、出生點；預設每部落 10–30，總數不超限。 |
| P04-T02 | 經濟與聚落 | 建造、倉儲、採集、製造、交易；資源不可因重複指令無故增加。 |
| P04-T03 | 建國與政策 | 依引擎條件建國、管理基本政策及領土；記錄合法與被拒的操作。 |

### P05 多 AI 調度

相依：P04

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P05-T01 | Provider 與憑證 | OpenAI Compatible API 與傳統 AI；多連線設定、系統安全憑證、離線可玩。 |
| P05-T02 | 決策調度 | 部落與重要人物模型配置、事件／定時觸發、佇列、逾時、備援、成本限制；模擬不受無效 JSON 破壞。 |
| P05-T03 | AI 介面 | 模型狀態、使用量、決策摘要與執行結果；觀察者權限不洩漏未公開情報。 |

### P06 首次可遊玩版本

相依：P05

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P06-T01 | 外交 | 自主宣戰、結盟、背叛；有效權限與關係狀態轉換可追蹤。 |
| P06-T02 | 即時戰鬥 | 智慧士兵為實際 NPC，基礎即時戰鬥、傷亡、撤退及戰後狀態；遵守人口及破壞設定。 |
| P06-T03 | 首版整合發行 | 手動及自動存讀檔、跨平台必要 CI、正常遊玩 512×512 效能量測與可遊玩套件；玩家從製圖到部落對抗完整流程。 |

### P07 人物與社會深化

相依：P06

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P07-T01 | 種族與家庭 | 自訂種族、生命週期、相容性、遺傳、家庭、血統及歷史；人口規則不變。 |
| P07-T02 | 個人自主 | 動態性格、情感、目標、財產、單職業、技能與組織；測試繼承、改職與自主拒命。 |
| P07-T03 | 進階 AI | 多 Provider、即時切換、記憶檢索／衰退、情報隔離、語言、反思及完整預算／故障管理。 |

- P07-T35（使用者核准）：區域自然資源無固定冷卻、種子與天氣／季節隨機生成、有限槽位、局部探索與 v19 存檔遷移。驗收原生核心、真正 Godot 地圖及必要跨平台 CI；P07-T32～T34 既有行為保留，學習機制升 v3。

- P07-T36（使用者核准）：四種族近景 16 動作，實際原生交鋒／受擊／死亡及休息過渡；保留顯示預算與存檔相容、暫停與重置。兩新增 Godot probe 及必要跨平台 CI 驗收。

- P07-T37（使用者核准）：文明紀事 AI 開局一次套用全部、議會或代表居民，保留個別選擇及原有授權、預算。驗收三範圍、重排移除連線、MCP 草稿控制、跨平台 CI。

- P07-T38（使用者核准）：獨立陸生／水生動物、隨機移動及受驚、HP、死亡一次食物、舊存檔 v20、真實原生視覺與紀事。驗收生態、守恆、居民探索、重播、512 上限和必要跨平台 CI。

- P07-T39（使用者核准）：已確認的本機／Tailscale 無金鑰模型可明確記住、跨程序重新載入；禁止保存秘密、不限次數或角色指派，重新驗證 native 路由；批次清單顯示未載入原因。驗收兩程序、忘記、非法檔、零 HTTP、MCP 人工限制及必要 CI。

- P07-T40（使用者核准）：主頁兩側加寬，平衡／地圖優先／觀察優先、獨立拖曳與偏好保存、窄視窗閱讀空間、雙視窗相容。驗收 1920／1120／720／3840 邏輯寬度、原生重停駐、攝影機與文字穩定、MCP 清單及必要 CI。

- P07-T41（使用者核准）：全域原生設計系統，暖金主操作、次要／危險／選中／焦點／停用狀態，統一表單、文字、開關、清單、分頁與主題。保留字級及既有資料／MCP 權限，驗收繁中與英文、720／1120／1920px、12／22／32px、主副窗及必要 CI。
- P07-T42（使用者核准兩張整頁設計圖）：主工作區獨立窄導覽、真實人口／部落／糧食卡、右側手札／文明紀事／AI 分頁與事件時間軸；設定中心近全窗，八類導覽、AI 四分頁、雙欄與固定儲存列。驗收原生 1920/1120/720、12/22/32、繁中與英文、分隔線、模態、雙視窗與 MCP，保留原有遊戲、存檔及模型權限。

- P07-T43（使用者批准 UX 稽核全部改善及指定來源模型搜尋）：探索／觀察／管理任務工作區、地圖主導、狀態去重、低頻工具收合、設定可讀性、真實事件因果手札及明確查詢模型清單。驗收 1920px 探索地圖至少 65%、觀察手札 45%、既有任務操作不被移除、原生視窗與完整回歸、GET 清單不做推論、必要 CI。

- P07-T44（使用者批准流程設計）：保留六步嚮導，加入快速全離線開局、既有連線與批次角色、清楚暫停／復原、事件定位與回原視角、統一存檔入口及真正 AI 狀態。驗收：預設快速路徑三次主要操作、真實事件兩次主要操作、無權限自動推論、存檔 SHA-256 確認、相機與地圖幾何穩定、雙語三字級三尺寸、既有安全與必要 CI。

- P07-T45（使用者確認）：AI 低配／平衡（預設）／高效能三種本機排程預設、原生決策與外部模型分工、共用實際工作者上限 1／2／4、合理 Tick 運算預算與離線續跑。相同玩法與存檔；驗收同種子 100／500／1,000 初始人口各 300 Tick 完整快照一致、真實 loopback 上限與降檔排空、無權限自動推論、原生雙語三尺寸三字級、必要 CI。

- P07-T46（使用者確認）：客戶端新啟動預設上帝模式。仍暫停，不自動推論，保留手動切換、讀檔、教學及既有有限連線授權；驗收實際起始 UI/native 權限、模型零請求與回歸測試。

- P07-T47（使用者回報）：修正本機不限次數連線儲存勾選不同步；同一草稿重複儲存不降額，人工關閉及變更身分仍撤銷，重啟仍有限、MCP 仍禁止。驗收真實 UI RED→GREEN、記住設定無不限許可、必要回歸。

- P07-T48（使用者核准三欄設計）：原生與模型真人式多輪對話、同組公開意圖與真實觀察、既有白名單原生決策與結果、獨立唯讀三欄監控台。驗收：不同模型三輪實際前文、原生 1,000 人確定性、拒絕與結算分離、原有 worker/額度/學習/MCP、雙語尺寸字級及必要 CI。

- P07-T49（使用者核准）：同一 `.env` 最多八組來源，原格式相容、編號排序、嚴格驗證、設定與嚮導選取草稿、逐一人工儲存與不同代理分配；不改寫真實 `.env`、不保存金鑰或授權。驗收 parser、雙語三尺寸與字級、舊單來源、零 HTTP、MCP、必要 CI。


- P07-T48-R02（修訂；使用者已核准具體文件）：解決模型過期及原生對話重複；容量感知非同步調度、有限長期策略重新驗證、短期規則保留、狀態與時效證據、對話記憶與事件。驗收見 DESIGN；不另計任務總數。
- P07-T50（新增；使用者已核准具體文件）：外交會議狀態機、兩部落輪流真實發言、雙方接受/拒絕/延期/決裂與核心結果、文明紀事；相依 T48-R02。遊戲內抽象政策與原生結算，不改原先 P08 完整外交與軍事的後續範圍。新增 1 項已定義的 P07 任務；已本機實作及驗證，必要遠端 CI／真實模型尚未驗證，暫不計入完整驗收完成數。

#### 實作計畫（P07-T48-R02 / P07-T50）

> 使用 superpowers:test-driven-development；每項先 RED、GREEN，獨立審查；遵循 docs/DESIGN.md 的同名規格。實際專案目錄與現有分支，不建立 /private/tmp worktree。使用 Rust 1.94.0、Godot 4.4.1，無新相依套件。

| 順序 | 交付與檔案 | 必要 RED→GREEN 驗收 |
|---|---|---|
| 1 | 容量感知調度：`crates/ai/src/lib.rs`（現有 Scheduler poll 入口、保留舊 API），`crates/godot-bridge/src/ai_runtime.rs` (profile→同服務容量、真實 worker/learning 所有權)，`crates/ai-provider/src/lib.rs`（經核准 profile 的唯讀 slot metadata；只回數量、拒絕未知型別/超大回應）。 | `decision_gateway.rs`：一槽不同 alias 峰值1，不同服務各一槽可並行，不發送未派發項、合併待事件且新的 observation 隨時取得；降檔、重試、撤銷/profile 替換仍持有原 backend lease 直到普通/learning worker 實際退出、同 actor 公平性、零授權不發送；未知 /slots 維持1，HTTP 超時和 503 回退。保留歷史 1/2/4 全域測試。 |
| 2 | 策略時效：`crates/ai/src/proposal.rs` 為各既有 proposal 定義短期／可重新驗證策略類別；`crates/ai/src/lib.rs` 的 complete/fresh/retry 保留短期100 Tick 與雙谷輪次，長期只可驗證的 action 用有限牆鐘與當前 typed 條件；`ai_runtime.rs` 的用途別 deadline/觀察摘要與實際證據、`ai_transcript.rs` 及 `client/ai_panel.gd`/`ai_transcript_window.gd` 狀態。 | `decision_gateway.rs`：150 Tick 後合規 SetPolicy 可採用，其他策略需按 DESIGN 閉合白名單及型別條件驗證；舊即時動作、不同目標（第三方 C 取代 B 不可把提案送 C）、世界世代、已死亡 actor、危機輪次、逾時（包含等於 monotonic deadline）不能採用；真正核心執行拒絕仍顯示拒絕。loopback 1/5/15/30s × 1/2/4/8×、非阻塞、負載及摘要品質比較、狀態區別。 |
| 3 | 自然對話：`crates/godot-bridge/src/ai_dialogue.rs` 利用既有 Group/Turn 的有限歷史和真實事件；必要時 wire typed topic，不複製任意文字；UI 保留原生／模型來源。 | 100/500/1000 角色720 Tick，同 seed ledger 一致、snapshot 不變、同雙方近期同句不重複、狀態/關係事件觸發有依據、舊同組模型上下文 1/2/4 cap不退化、無外部請求增加。T48-R02 獨立驗證後提交。 |
| 4 | 外交會議：先以 `crates/godot-bridge/src/ai_meeting.rs` 有界 typed session/state machine（使用既有 canonical Pair/世界世代及 typed public intent），`ai_runtime.rs` 透過容量與 budget 管理與會方輪流派發，`crates/ai/src/dialogue_wire.rs` 專用會議 scope 的 closed intent 結構化驗證；必要的雙方認可委託以 `crates/sim-core/src/diplomacy.rs`/既有模型 command gateway 檢查當前 pair 與原生結算，不讓一般自由模型控制指令。先驗證能力缺口再擴充最小原生 action。 | 兩部落、第三部落、同一槽與兩服務 fixture；same proposal token/version 雙方明確同意只提交一次 exact serial/pair/action；會議 scope 中一般 civic action 拒絕、未同意不得結算、拒絕與決裂分離；拒絕、會議 timeout、死者、角色重指派、已同意未 apply 時存檔/世界 read/load 不得重放（snapshot pending queue 風險）、外交關係變動、舊 ticket/duplicate 都不結算；有實際 native receipt 才完成；無模型時不冒充發言/同意。原生 snapshot 正常，任何交易資源守恆。 |
| 5 | 會議監控與紀事：`client/ai_transcript_window.gd` 及既有手札/文明紀事資料流，唯讀會議狀態、真實發言、世界結果，保留舊分頁及多窗。`tools/dialogue_runtime_probe.gd`、`tools/dialogue_ui_probe.gd`、同現行 smoke/MCP。 | 繁中/英文 720/1120/1920×12/22/32；依真實 native events 顯示間接證據，拒絕與成功不混淆；對話不觸發推論、MCP 不擴權、視窗收合正常；離線、模型慢與快測試全過。T50 獨立複審、提交。 |

全套驗證：`cargo test --workspace --locked`、`cargo fmt --all --check`、`cargo clippy --workspace --all-targets -- -D warnings`、`cargo build --locked -p genesis-bridge`、`rustup run 1.94.0 python3 tools/run_client.py --fetch-engine --smoke` 及現有 Python/MCP E2E；交付前查實際 SHA 與 CI。文件列出未驗證實機/跨平台/外部服務，未經同意不 push、不打包。

### P08 經濟、政治與戰爭深化

相依：P07

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P08-T01 | 產業與金融 | 農牧、疾病、飢荒、物流、完整產業鏈、貨幣市場、銀行、貿易、稅收；保持資源流向可追蹤。 |
| P08-T02 | 治理與文化 | 自訂制度、司法、派系、繼承、移民、文化、社會階級、國家合併分裂及復國；法律結構化驗證。 |
| P08-T03 | 外交與軍事 | 完整談判、條約、補給、指揮、兵種、軍心、攻城、戰俘、戰後與傭兵；延後項目除外。 |

### P09 魔法、宗教、科技

相依：P07、P08

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P09-T01 | 魔法與科技 | 魔力環境、施法條件與反噬、內建效果組合、技能／教育、科技樹及知識傳播；效果及資源均可驗證。 |
| P09-T02 | 宗教與神祇 | 創教、教義、神力、神祇控制、陣營、信仰與神祇外交／事件；智慧化身受人口上限。 |
| P09-T03 | 整合奇幻文明 | 宗教政治、魔法產業、醫療、裝備、召喚、有限特殊魔法；驗證各世界開關。 |

### P10 自然演化與世界事件

相依：P03、P09

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P10-T01 | 氣候與生態 | 曆法、四季、區域天氣、氣候變遷、植物、動物、怪物；各區域數量限制。 |
| P10-T02 | 事件及災害 | 自然／奇幻災害、預警、效果獨立開關、恢復及自主應變；AI 提案必須合法。 |
| P10-T03 | 長期演化 | 文明消亡後世界持續運轉，符合條件可重新建立文明；測試事件歷史。 |

### P11 歷史、分支與實驗

相依：P06、P07

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P11-T01 | 完整存檔 | 排程、記憶、事件、快照、備份、遷移及保留策略；跨平台存檔測試。 |
| P11-T02 | 歷史回放 | 人物檔案、搜尋、歷史地圖、指定點回復及獨立世界分支；回放不呼叫 LLM。 |
| P11-T03 | 自由沙盒實驗 | 公平初始條件、控制變數、批次、佇列、比較與匯出；不引入固定競技模式。 |

### P12 完整製圖與玩家模式

相依：P06、P09、P10

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P12-T01 | 製圖擴充 | 參數、AI 預覽、匯入、區域工具、模板與全部圖層；驗證並可分享純地圖。 |
| P12-T02 | 世界及模式 | 通用多維度／多地圖資料模型與切換、角色扮演、統治、觀察、上帝；依權限控制，指定特殊玩法延後。 |
| P12-T03 | 完整介面 | 各管理面板、搜尋、通知、停靠工作區、快捷鍵、多語系及無障礙；可切換深淺主題。 |

### P13 伺服器與資料模組

相依：P11、P12

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P13-T01 | 獨立伺服器 | 共享核心、HTTP/WebSocket、單一玩家存取憑證、Private network、Docker Compose、背景恢復。 |
| P13-T02 | 管理與模組 | Web 管理面板、客戶端管理、資料模組版本與依賴、安全 Secret、封存及資源限制。 |

### P14 整體驗收與發行

相依：P13

| 任務 | 目標 | 驗收條件 |
|---|---|---|
| P14-T01 | 整合品質 | 核對 Q001–Q300 非延後需求；跨平台、遊玩效能、安全、存檔與 AI 故障驗證；不得以跳過檢查代替成功。 |
| P14-T02 | 發行 | GitHub Releases、校驗及使用說明；實機相容性結果明列，未驗證平台不宣稱支援完成。 |

共 40 個暫定實作任務（P01–P14），P15+ 擴充另行拆分，因此不以此分母宣稱完整遊戲進度。P06 是首次完整可遊玩里程碑；P14 為非延後功能的整體驗收，不承諾日期。各階段驗收細節依實測與核准的設計更新。

<a name="backlog"></a>

## 延後擴充（未開始）

以下需求保留，不列入首次可遊玩版本；P15+ 的細部階段與驗收待各功能開始前規劃。

| 編號 | 延後功能 |
|---|---|
| EXT-001 | 地下城 |
| EXT-002 | 浮空島嶼 |
| EXT-003 | 魔王領域 |
| EXT-004 | 可航行海洋及航海 |
| EXT-005 | 英雄召喚 |
| EXT-006 | 特殊勇者與魔王玩法 |
| EXT-007 | 轉生者特殊玩法 |
| EXT-008 | 奴隸制度 |
| EXT-009 | 特殊稀有血統玩法 |
| EXT-010 | 智慧種族滅絕特殊玩法 |
| EXT-011 | 後天長生不老特殊玩法 |
| EXT-012 | 人物自創技能 |
| EXT-013 | 海戰 |
| EXT-014 | 空戰 |
| EXT-015 | 跨維度戰爭 |
| EXT-016 | 神界實體戰鬥 |
| EXT-017 | 特殊末日世界事件 |
| EXT-018 | 特殊跨維度事件及災害 |

另行規劃：第三方程式碼模組（Q249）、自動更新（Q280）。通用種族生命週期、稀有血統資料、物種消亡、有限復活／轉生等既有確認需求仍保留，不因特殊玩法延後而取消。宗教、魔法及進階模擬已排入 P07–P14，並非從需求刪除。

- P07-T49-R02（使用者核准）：兩組 .env 獨立不限次數偏好、精確身分持久記憶、路由重驗、明確取消與變更隔離；舊有限設定相容，零自動模型請求。驗收六程序與零 HTTP、既有 UI/MCP、必要 CI。

- P07-T51（使用者核准）：模型清單管理、逐筆立即移除、.env 保護、精確角色與票據撤權、記憶原子更新；新增一項任務。相依 T49-R02、T48-R02、T50。驗收見 DESIGN。

#### P07-T51 實作順序
1. Native scheduler/核心：新增唯讀 `profile_removal_snapshot(profile)` 回傳 actors、pending_serials、physical_flights；scoped `revoke_profile(sim, profile)` 精確取消未結算 ModelProposal serial，移除角色模型指定、保留物理 lease 與其他 alias；先 RED、GREEN。
2. Bridge/runtime：`ai_profile_remove_preview_json(id)` 產生無機密的 canonical JSON（ok/id/revision/model/actors/assigned/inflight/queued 等實際資訊）；`remove_ai_profile(id, expected_preview)` 逐字核對當前 canonical 預覽，失效返回錯誤。只有 God 模式、非教學；取消該角色會議/學習與 transcript，保留其他 alias、已結算 history、唯一復用 revision/累計用量。Native 測試在途、同 backend、待結算、重建。
3. Godot UI/main：把原文字「已設定連線」改為選定 ID（而非表單），.env 受保護，human-only。先唯讀預覽、確認，再精確比對記憶紀錄與 native preview；以同目錄原子保存＋原生移除交易失敗復原；行動後刷新所有列表，不讀/寫真憑證或 .env。保留正常新增與編輯流程。原始忘記入口不得再誤忘別筆，移除舊入口並調整測試／MCP inventory。
4. 整合驗收：真實 Godot fixture 0 HTTP、停用、確認取消、過時預覽、在途退役、其他模型不變、重啟、記憶寫入失敗、三尺寸與字級繁中/英文、MCP human-only、Rust workspace、fmt/Clippy、完整 smoke。獨立複審後繁中 commit；不推送或打包。

- P07-T52（使用者核准）：行動可用性與可調式思考強度；相依 T48-R02/T50/T51，新增一項 P07 任務；詳規 DESIGN。分工：
  1. sim-core 共用唯讀合法條件 API，測試真實 resident care / 鄰居 / trade / build / craft / policy / 雙谷；不複製整個世界、不改存檔／遊戲平衡。
  2. genesis-ai Scheduler：在派發擷取 exact closed Proposal list、只 wait 時零請求、mask 拒絕、原生二次核對；ThinkingStrength/Fast 128/12s/2、Balanced 256/20s/4、Deep 512/45s/8，0/0/0.1 溫度；typed immutable per-ticket settings 和期限，auto/fixed 選擇，短期 100 Tick不變。
  3. ai-provider：新增 scoped tuned completion（與舊呼叫相容），schema 與 prompt 僅使用當次 mask／標準端仍嚴格回覆解析；thinking 根據 exact 明確確認支援，reasoning 內容不保留，只使用公開結構化內容及可觀察 usage；合法範圍、不新增任意參數。
  4. bridge：串接 scheduler/provider/觀察資料／監控，提供 native settings JSON、模型／agent strength override、reset per strength、人工測試推論入口（有界合成驗證，不主動送出真實請求），保持 capacity lease、total attempts、學習/會議語意。
  5. Godot：既有 AI 頁分離「思考強度」，三組可編輯、恢復預設、自動固定選擇、模型能力證據、監控 status/失敗原因，非秘密偏好持久化，MCP human-only。
  6. 完整隔離 wire/zero-wait/invalid action/timeout/tick 等測試、三尺寸雙語、Rust/fmt/clippy、Godot smoke、MCP 及獨立驗證；不推送、打包、實機推論除非另核准。

- P07-T53（使用者核准）：遊戲節奏與 AI 自適應速度；相依 T52、T50、T45，新增一項任務。驗收與範圍詳 DESIGN。先驗證原生有效工作分類與牆鐘節奏，再實作倍率、手動覆寫、偏好及理由 UI，最後整合回歸、複審與 Commit；無另行核准不推送／打包。

#### P07-T53-R01 執行計畫
> 使用 Superpowers 測試先行與分工驗證。需求：DESIGN P07-T53。直接使用本機專案，勿另建 worktree；各分工無交叉修改，整合後統一提交。
1. Native：先 RED 測試確切仍在途、期限內且未撤銷的有效 ticket，普通與重要兩級；未派發、純容量排隊、過期／撤銷／完成、學習或手動測試不影響速度。將唯讀 `ai_pacing_level()` 加至 GenesisWorld GDExtension：0 無、1 普通、2 重要（包含有效策略或會議），不改派發或授權；不註冊 MCP 寫入口。再 GREEN Rust workspace、Clippy。
2. Godot：先 RED 時鐘與偏好測試，使用純自適應節奏控制器（可注入毫秒）；預設 Auto，手動 0.25/0.5/1/2/4/8，原生每 tick 規則不改。低倍率改 timer 時間、整數批次至少一 Tick，原有 2/4/8× 軟預算保留；2 秒回升遲滯、立即降速／手動覆寫，暫停及模式切換不積欠 Tick。main.gd 透過 `world.ai_pacing_level()`，獨立於 AI 偏好、動畫顯示實際速率；全域偏好、教學隔離、雙語選單和 readout，MCP 原既有控制不擴張。GREEN 純時鐘、既有 UI、實際 headless。
3. 整合：真實合成 loopback 推論 1/5/15/30s（可加速虛擬時間測試）、有效普通／重要／逾時／取消／錯誤、兩模型、手動與無模型；比對同 seed/Tick 快照、無多發 HTTP、世界仍前進；驗證重啟偏好及 UI、教學、暫停、存檔、播放速率。跑 Rust fmt/test/Clippy、Python、Godot 標準 smoke、MCP，獨立複審；記錄真實結果，統一繁中 Commit，不推送／打包。


#### P07-T48-R03 執行計畫（同 T48 修訂，不增加總任務數）
> Superpowers 測試先行；依 DESIGN P07-T48-R03。沿用實際本機專案路徑，不開 worktree；各項修改互不重疊，最後統一 Commit。
1. Native（`crates/godot-bridge/src/ai_dialogue.rs`）：RED 增加真實世界多輪日常對話、跨 Tick 延續、移動/死亡/危急中止、重置、來源及 ID 唯一、有界/確定性/快照不變測試。保持 `DialogueLedger.observe_native` 及 `view` 介面、group kind、現有模型上下文/會議流程。實作有界居民交談狀態與雙語上下文回覆，保留部落一般議題。GREEN 原生整套測試及 Clippy。
2. UI（`client/ai_dialogue_panel.gd`、`tools/dialogue_ui_probe.gd`）：RED 真實 UI 具 resident/tribe/meeting groups，全部/居民/外交會議分別精確篩選、與來源及搜尋交叉、空結果/舊選取、語言與窄窗。GREEN 安全唯讀分類控制、MCP 不新增控制模型權限；保持原始記錄與會議詳情可用。
3. 整合：核對獨立修改及原有測試、MCP inventory（如果新按鈕列入，只供 UI 分類而不暴露內容或操作 AI）。Rust workspace fmt/test/clippy、完整 Godot smoke、Python/MCP；獨立複審；實際證據記錄 PROGRESS/TESTING/PLAYER-GUIDE/AI-GUIDE 後統一 `[P07-T48-R03]` Commit。未推送、未正式 CI／打包。


#### P07-T53-R02 實作計畫（同 T53 修訂，不增加任務分母）
> Superpowers TDD，直接本機實作。
1. `client/simulation_pacing.gd`／`tools/pacing_clock_probe.gd`：RED 八物理速度、新 Auto、舊穩定索引/ID、實際 2–4 等效倍率與低速間隔；GREEN 分離物理/顯示、既有 batch 最高8，2 秒 recovery。
2. `client/main.gd`／`client/debug_mcp*`／`tools/pacing_ui_probe.gd`、wire / MCP 及實際受影響 smoke：RED 實際排序與索引對應、保存/重開、標題、真實 Timer、舊 MCP、AI auto 與安全確認、原動畫速率再核對；GREEN 統一選擇與顯示，修復呼叫端同義映射，不放寬 assertions。
3. 整合驗收純時鐘/UI/MCP/wire/必要受影響回歸及 Rust/Godot 標準 smoke，獨立複審，更新指引與實際證據後繁中 `[P07-T53-R02]` Commit；不推送或打包。

#### P07-T50-R02 執行計畫（原 T50 修訂，不增加總任務數）

依 DESIGN 已核准規格，使用 Superpowers 測試先行，直接於本機專案執行，使用現有文件，不另開 worktree。
1. Provider：`crates/ai-provider/src/llama.rs` 閉合 grammar 與 exact intent 交集，先 RED 測試，再實作；其他 scope 不變。
2. Bridge：`ai_meeting.rs`、`ai_runtime.rs` 會議票據、錯誤分類、有限重問、prompt 與合法行動；先單元 RED，再驗證補問後正常結算、二次失敗及撤權／期限。
3. UI：`client/ai_dialogue_panel.gd` 及既有 smoke fixture，先測試標籤及原因，再實作繁中/英狀態、保留篩選與唯讀邊界。
4. 整合：核對方案、獨立 code review、Rust workspace fmt/test/clippy、Godot/MCP 回歸，以合成服務驗證無真實模型請求；記錄實際結果後 `[P07-T50-R02]` 本機 Commit；未推送、未打包。

#### P07-T50-R03 執行計畫（同 T50 修訂，不增加任務總數）

使用 Superpowers 測試先行，實際本機原專案，無 worktree。依已核准 DESIGN 真人式議程與 12/24/36/48 選擇。
1. Provider：精確 closed schema 與 Discuss 必需 public speech，其他意圖保持選填，回歸所有 provider scope。
2. Bridge：階段與角色候選、雙方討論、同提案 token/釐清、重複討論有界；每場凍結 cap、排隊 cap、單次 timeout/物理 lease 及原生同意防護；單元及合成 HTTP RED→GREEN。
3. 選擇與保存：native wrapper、既有本機偏好與 human-only UI，無效值、重啟、既有活動保持原 cap，MCP 保護。
4. 監控：議程狀態、最多 48 回應的完整可捲動記錄、可見終止原因/原生結果、繁中/英；不擴權、無請求。
5. 統一 diff 審查及 Rust/Godot/MCP/Python/完整整合可行性驗證，更新既有 docs，`[P07-T50-R03]` 本機 Commit，不推送或打包。

#### P07-T35-R02 執行計畫（同 T35 修訂，不增加任務數）

依核准 DESIGN，Superpowers 測試先行，直接本機實際 repo。
1. Core：獨立新增食源槽、richer profile 及動物機率；保留原候選法與既有上限；v21 schema、舊版讀取及 SQLite 持久回歸。先 RED 再實作，測確定及有界、食物來源正確。
2. World/start：實際 UI 新遊戲和故事/示範的 richer 入口及取消自動食物箱；保留手動、教學與受控 regression/learning fixtures；多種地圖種子可達性/實際居民探索生存，既有木石與 scenario 規則不變。
3. Learning：檢查新版生態/存檔影響舊證據，必要才版本隔離，保留現有 sidecar，不發真實請求。
4. 整合：核對 actual game entry、視覺/原生/存檔/探索、Rust fmt/test/clippy、Godot/Python/MCP；獨立審查、記錄實際測試與風險後 `[P07-T35-R02]` 本機 Commit，不推送、不打包。

#### P07-T49-R03 執行計畫（同 T49 修訂，不新增任務數）

依核准需求直接在本機原專案，使用 Superpowers 測試先行。
1. Parser：全域三鍵和嚴格值、設定-only、原源清單身份隔離，RED→GREEN。更新 .env.example。
2. Native：學習預設、合法額度、之後已授權 Twin Valley 角色指派、自動 opt-in 安全 gate、手動停止／rollback suppression、原 budget 及 lease；RED→GREEN。
3. App 啟動：用設定套用 dialogue/learning defaults、保持人員限定、重開/手動淨行為、隔離探針不讀真實配置。相關 UI 說明。
4. 整合：合成模型零請求驗證、Rust/Godot／Python/MCP、獨立審查。驗證後只針對現有 .env 加三個非秘密設定、不得列印秘密，原權限保留；文件與繁中 Commit，不推送。

#### P07-T50-R04 執行計畫（同 T50 修訂，不增加任務數）

依使用者核准修正規格，Superpowers TDD，實際本機原專案。
1. Core/Bridge：共享 readiness，映射 civic/relationship deadline；先 RED 再單一原生預檢，冷卻等待不派發，真實拒絕/期限/取消、精確 offer 与雙方同意；合成 HTTP 回歸，更新 fixture 為明確公開發言。
2. Provider：所有 Meeting intent 必需 speech，精確 closed schema，其他 scope 不變，RED→GREEN。
3. UI：原生等待及拒絕明細、會議列表結果標籤，真實事件與模型文字分隔，多語尺寸測試。
4. 整合：獨立審查、Rust/Godot/Python/MCP、適當整合回歸、文件與本機 `[P07-T50-R04]` Commit；不推送。T48-R04 雙向回覆及居民清單標籤另修。

### P07-T48-R04｜居民雙向回覆、對話結果標題
> 依 DESIGN.md 核准規格；使用 superpowers:test-driven-development、subagent-driven-development、requesting-code-review、verification-before-completion。
- [x] 封閉公開意圖加入 argue；provider schema 與 parser 先 RED 後 GREEN，既有外交必填發言不變。
- [x] 原生 ledger 與 runtime 綁定確切雙人、世代、ticket、期待發言者；自然 worker/歷史/授權/取消與 Tick、牆鐘上限；原生回覆、實際事件 outcome；測試交替、同人重派、併行、撤銷、失效、離開、期限與零額外呼叫。
- [x] UI 識別已觀察戰鬥與公開爭執／拒絕／求助／交易意圖、等待及結束，保留篩選、既有會議結果、雙語窄畫面，先 RED 後 GREEN。
- [x] 合成 HTTP 回歸及實際原生橋接、Rust 全套 fmt/Clippy、Godot scope、Python、MCP、獨立審查；更新紀錄，本機 Commit；完整標準 smoke 與跨平台 CI 未跑不得聲稱通過。

### P07-T50-R05｜可結算真實貿易與議程收斂
> 使用 Superpowers writing-plans、test-driven-development、requesting-code-review、verification-before-completion；實際本機工作目錄，無新依賴、不推送、不打包。修訂不增加任務總數。
- [x] Core：對 exact pair/terms 建立 pure readiness、候選 generator 及原子 settlement；先測合法交換/守恆、失效/近距/敵對/容量/冷卻/錯對象與零變更，既有 diplomacy/eco 不改。
- [x] Provider：正式會議 schema 仍閉合 wait + intent + speech，動態窄化主機精確 trade ID（四類/2,5,10/不同物資/完整格式）；舊 pact/peace、所有非法 extra fields、未選候選等回歸。
- [x] Ledger/runtime：議題固定、資料真實、第一輪雙方討論後移除 discuss、單一釐清對、有限反提案及同意 token；候選與票據 immutable、冷卻和失效保護、無共識不假造事件。先測重複話術不可再循環、同條款反方向不可重提、真正貿易結果、缺貨拒絕、雙方獨立接受、跨世界與撤銷、舊票據/限額。
- [x] UI：議題/條款/反提案、原生 trade 守恆結果、具體失敗理由及繁英/窄畫面；既有正式外交、居民 725 介面檢查保留。
- [x] 合成 HTTP 完整議程與真正庫存交換，建置實際原生橋接、Rust 全套 fmt/test/clippy、Godot 原生/完整 smoke、Python/MCP；獨立審查、文件、本機 Commit；Windows/Linux CI 尚未觸發不得冒稱成功。

#### P07-T51-R02 執行計畫（同 T51 修訂，不增加任務數；使用者已核准）

- [x] 查核現有來源解析、v1/v2 記憶、native 移除預覽、UI／嚮導和 MCP 路徑；建立隔離的來源檔及記憶重現 fixture，先 RED（舊來源殘留、草稿隱藏、按鈕不可用）。
- [x] 來源資料層：`client/local_ai_preset.gd` 新增來源來源標記及有效空清單行為；明確 legacy migration；選定來源的 compare-and-replace 原子編輯／刪除，保存非目標欄位與註解，新增針對 symlink／無效／競態／寫失敗／最後來源的測試。
- [x] 連線同步層：`client/main.gd` 以有效來源清單同步記憶及受影響 native 授權，避免舊別名復活、精確身份授權／手動連線保留；編輯和移除預覽/確認、失敗復原，使用隔離記憶及 native 真實測試。
- [x] `client/ai_panel.gd`／必要嚮導入口：顯示所有有效來源，選定與編輯 ID 固定，正確帶入非敏感欄位，啟用編輯／移除，確認後持久同步、重新載入、反映實際結果；確認 MCP 無檔案修改權。更新既有真實 UI/來源、保存／移除測試，新增對應 RED→GREEN 與零 HTTP 證據。
- [x] 本機驗證：來源/記憶與 UI 專項、完整 Godot smoke、MCP/Python、Rust workspace 必要回歸，檢視差異、更新進度與 AI 指南，依 `[P07-T51-R02]` 繁中 Commit；Windows/Linux CI 尚未觸發，未推送或打包。

#### P07-T50-R06 執行計畫（同 T50 修訂，2027-01-01 使用者核准）

- [x] 1. 先 RED：重現精確 T83 Pact 直接變關係、兩邊發言未到、native/普通模型/legacy/non-civ/FoodDispute 旁路；固定測試可證明討論期間關係未變。
- [x] 2. 定義 core 意向、唯一驗證／結算及有界原生議程；轉移全部旁路至此，保留玩家直接操作和已敵對防衛、爭糧。驗證拒絕、沉默、到期、世界重置、資源或關係變動、live pending 不復活、無模型零 HTTP 且 simulation 照常、同一議程最多結算一次。
- [x] 3. 整合現有 meeting ledger、模型票據、精確議題、議程狀態／結果（優先沿用、不做另一套模型 worker），補 synthetic HTTP 雙方接受同盟、對方拒絕、開戰前警告及答覆、逾時無戰、撤權、原本正式真實貿易與和平測試。
- [x] 4. UI／紀錄：實際證據連結、native/model 分類、結算和一般聊天區別、原因及雙方發言、真實事件；做 Godot 繁中英文與不同尺寸驗收。
- [x] 5. 全套 Rust fmt/test/clippy、Godot smoke、MCP/Python、獨立審查，文件整合至現有 DESIGN/ROADMAP/PROGRESS/TESTING，繁中 `[P07-T50-R06]` 本機 Commit，不推送或打包，不接真實模型做自動測試。設定同步 P07-T51-R02 先完成再開始衝突的程式碼修改，兩任務各自 commit。

本機驗收完成，Rust 458/0/7、Godot 133 GENESIS_*_OK 成功行、UI 1129/1129、Python5/5、MCP350 與獨立複審 GO。必要 Windows/Linux CI 未觸發、真實模型品質未測，不計新增完整驗收任務，未推送或打包。

#### P07-T48-R05 執行計畫（同 T48 修訂，2027-01-01 使用者核准）
- [x] RED：實際合成 HTTP 中已 claim 的 resident schema 仍允許 action-only、缺發言產生 placeholder、對方只見語意標籤無上一句，保留 T50 議程與一般 action-only 回歸。
- [x] Resident ledger 與 wire parser：exact pair/generation/ticket、單一 validated latest_peer_speech、空組與未發言不公開、已有歷史保留真實結束原因，跨群組、隱私、過期、授權與合法行動回歸。
- [x] Provider/runtime/transcript：確切綁定的 resident scope 必須 speech_intent/speech，合法 action-only 仍可結算，獨立 dialogue_outcome，不新增額度/worker/請求、歷史 raw transcript 不暴露發言。普通／部落／雙谷 scope 保留。
- [x] UI 分開實際 action status 與公開發言狀態，未開口不列為居民對話、已有真實對話顯示無回覆；繁英與尺寸、T50 議程回歸。
- [x] 全套 Rust fmt/test/clippy、Python、Godot 完整 smoke、MCP、獨立審查，整合既有文件並 `[P07-T48-R05]` 本機繁中 Commit；不推送或打包，不呼叫真實模型。

本機完整驗收通過：Rust 465/0/7、UI1199/1199、合成 wire15 次、標準 Godot smoke 134 GENESIS_*_OK 成功行、Clippy/Python/MCP/獨立審查 GO；跨平台 CI 尚未觸發，真實模型品質未測，修訂不重計任務。

#### P07-T50-R07 執行計畫（同 T50 修訂；2027-01-02 使用者核准）
- [x] Ledger RED：Invite/Accept/Discuss 相同回覆、不同角色的同一 offer 短確認、錯誤校正提示/phase/token與嘗試上限回歸。
- [x] 依 meeting phase/agenda 產生 concise system prompt、self/peer 實際事實與 latest 公開說話者；有限校正詳細原因，只有同一已驗證會議/票據保留對方公開句；保留 typed action/結算/拒絕與原權限。
- [x] 原生橋接 loopback synthetic replay 使用者截圖和完整正確議程；跨階段重複、兩 side、先討論再確認、原有 pacing/capacity/期限、未新增 POST。UI 如實顯示重複／拒絕／已確認原生結果。
- [x] 全套 Rust/Godot/MCP/Python 驗證及獨立審查，更新既有文件並繁中本機 Commit；不推送、不打包、不呼叫真實模型。

本機驗收：Rust 468/0/7、Godot 136 成功行／132 不同標記、UI 1203/1203、Python5/5、MCP350、獨立審查 GO。真實模型及 Windows/Linux CI 尚未驗證，修訂不重計任務。

### P08-T01 循序演化執行順序（2027-01-02 已核准）
同一任務的修訂不另外計數；原驗收條件不更動。
1. 原生共同資源帳本、農牧、獨立疾病飢荒、實際運輸、市場及金融基礎；新世界啟用、舊世界相容、雙語面板、原生與存檔回歸（R01）。
2. 真實道路及有成本的運具、供應鏈與有限加工配方、工業／農作可驗證自訂能力、建築生命週期；以實際工人／工程材料／庫存與地圖約束驗收，不由文字假造。
3. 市場內部及外交貿易、企業／公會與商會、自主經濟制度改革、可調稅率及公共支出、合法／非法市場與可追蹤的金融信用；保留已有 P07 外交議程及真正存貨守恆。
4. 驗證完整產業到金融的自然演進、長期自治及 1,000 人口有界效能、存檔版本、全介面、必要跨平台 CI。未完成任何必需驗收項目均不計 P08-T01 完成。與 P09 明確相依的魔法農業按相依階段設計，不能用純文字假功能取代。

本機進度（2027-01-02）：R01 19e7b3c、R02 2d9e7d3 已提交，R03 建築／自治市場／企業及有界研發已本機完整驗證（Rust 504/0/7、Godot 標準 smoke exit0、MCP365、Python5、Clippy、千人原生測試）。P08-T01 正式必要 CI 未觸發，維持未完成；長期存活及真實模型品質不作無依據保證，魔法農業相依 P09。
