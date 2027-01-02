# 測試、安全與驗收

## 測試策略（規劃）
| 類型 | 最低驗收方向 |
|---|---|
| 單元 | 固定 Tick、資源交易、人口、角色權限、合法/非法指令、種子。 |
| 整合 | Godot ↔ Rust 狀態、Chunk 更新與尋路、AI 決策輸入輸出、SQLite 存讀與遷移。 |
| 模擬 | 正常遊玩持續運轉，生存、繁衍、建屋、交易、外交，部落戰鬥；達人口上限拒絕新增，不重複扣款或憑空產資源。 |
| 存檔 | 異常中斷保留上一份可讀，跨平台讀取，後續快照重放一致、歷史回放無 LLM。 |
| AI | 模擬 Provider 測試 JSON、逾時、重試、備援、預算、權限、過時行動、離線，不在 CI 強制消耗付費 API。 |
| 安全 | 惡意 Prompt、偽造角色、越權命令、非法效果、秘密洩漏、憑證遮蔽、分享地圖不含世界敏感資料。 |
| 效能 | 512×512 地圖正常遊玩，代表性 100～1,000 智慧人口，記錄 1080p FPS 與 Tick；目標 60 FPS，允許調降品質及速度。 |
| 跨平台 | macOS arm64/x86_64，Windows x86_64，Linux x86_64；CI 編譯與測試、適當執行環境驗證。 |

每任務必須確認當前 commit 所需測試及 CI，失敗先修正原任務。CI 成功不代表全部驗收通過；重大里程碑需要可遊玩版本及功能驗收紀錄。未核對的測試或平台標記尚未驗證。此階段僅檢查需求文件，不宣稱測過遊戲。

## 安全底線
- AI 是不受信任的遊戲指令提案者，非執行任意程式的 Agent；引擎是唯一規則裁決者。
- 白名單指令及 Schema、權限、當前狀態、人口、資源、成本重新驗證；不可執行 shell、任意 SQL 或讀取系統檔案。
- 桌面系統安全憑證與伺服器 Secret；Prompt、存檔、日誌、資料分享不含 API Key。日誌遮蔽敏感資訊。
- 伺服器單一玩家憑證及安全私人網路；HTTP 與 WebSocket 皆驗證授權，避免未授權遠端操作。
- 不受信任的地圖及資料模組須驗證版本、大小、結構與相依。第三方程式碼模組未授權實作。
- Provider 逾時、模型錯誤及費用限制必須由調度中心處理；已進行外部 API 呼叫的實際費用可能需由 Provider 回報。不得保證無法控制的外部計費。

## P01 可重現驗證

```sh
cargo fmt --all -- --check
cargo clippy --locked --workspace --all-targets -- -D warnings
cargo test --locked --workspace
python3 tools/run_client.py --fetch-engine --smoke
```

最後一項會編譯並載入本平台原生函式庫，使用正式入口場景但隔離使用者資料，檢查 Rust/視圖同步、固定種子重播、合法和非法操作、SQLite 兩個存檔世代，並要求輸出 `GENESIS_SMOKE_OK`。測試通過不代表 GUI 點選、所有硬體、遊戲效能或完整 P06 玩法均已驗收。儲存測試中單獨標記忽略的 worker 是由母測試明確啟動並強制中止的輔助程式，不是跳過斷電模擬。

## P02 地圖資料與編輯器

相同 smoke 指令也必須通過 P02 地圖編輯、自動輸入及獨立行程資料重開探針。範圍、輸出標記、512² 測試指令及限制見 [P02 使用及驗收紀錄](PLAYER-GUIDE.md#p02-map-editor)。即使測試綠燈也不能據此宣稱完成 NPC 生存、P06 或實機效能。

## P07-T32 雙谷模型自我適配

- Rust workspace 的 learning 與 valley_learning 回歸：typed lesson 證據、真實 native snapshot clone、匱乏 always-share 負對照、真正合成 loopback 5 呼叫 train/盲 holdout 採用與拒絕、取消在途、retry 證據、共享實體 slot、獨立預算、same model save/stage/rollback、上一世代 digest 跨槽及 malformed/初次失敗/滿版本拒絕。
- tools/run_client.py --smoke 納入 LEARNING_UI_PASS 與 GENESIS_LEARNING_NATIVE_UI_OK；後者以真的 native bridge、合成 loopback profile（不推進 Tick、不送請求），驗證上帝模式明確設定、12→24、有限模型拒絕、觀察者禁止、正常預算及原生世界不變。模型反思、配對與採用流程在 Rust 真實 native 測試中由自管 localhost fixture 回覆；從未使用真實模型、憑證或付費推論。
- P07-T32-R01 本次 Mac 實際結果：完整 Rust 221/0/7 ignored、fmt/clippy/build通過；Godot 兩種學習 UI probe、現有 valley、journal、world setup、主場景30 markers rc0。獨立 project 名和 custom user dir、獨立 HOME、合成世界，不接觸公開/真實資料。Windows/Linux CI 尚未執行；測試不能證明真實模型收斂或訓練品質。

### P07-T33-R01 雙谷危機驗收

- Rust locked offline workspace 231/0/7 ignored；core 覆蓋不守糧、實際轉移守恆、援助化解、離線自主／外部代理不強制、同一種子東西各有成功及失敗、無庫容/對方餘量、重複/晚到/越權、存檔偽造來源及冷卻；v16 空危機相容，legacy 不得夾新危機。舊和平八季完全保留。
- AI provider strict schema 專用 crisis scope；native mock 確認真實 runtime 接收村 request／原生登記／結算，38:0→34:4，舊 scope、T32 五請求學習系統與隔離重播全部通過；機制版本2 metadata 路徑獨立且覆核舊實際 SQLite v1 bytes 不變。外部 loopback mock 非真實模型。
- Godot 新 probe `GENESIS_VALLEY_CRISIS_UI_OK` 納入 tools/run_client.py；額外 opt-in test-owned synthetic SQLite 以環境變數指定給 probe 驗證真實遊戲讀檔與結果。涵蓋 pending/混合來源、雙語、取消、不採取、無舊欄位、map geometry。舊 journal/multi-model/learning/native terrain/world wizard/main smoke rc0；main 30 markers。非危機額外摘要原先造成大字可見列 6→5，修為完整提示與側欄保留原因、活躍才展開，舊 density 驗收再通過。原生場景均唯一隔離 project/profile；不取代跨平台 CI。

### P07-T34-R01 — 文明糧食爭端驗收

- Mac locked offline Rust workspace 239/0/7 ignored；fmt、clippy -D warnings、native bridge build rc0。原生 eligibility/三村候選綁定、零糧登記、外部設定抑制新離線爭端、實際 game contact、expiry/無優勢/截斷證據、庫容/餘量/缺糧解除/停用、存讀去重、v17 既有雙谷和文明兼容、forged counters、刪冷卻及重複結果均驗證。保留原 battle/civilization/valley/learning suite。
- Loopback fixture 驗證真正 runtime strict JSON schema、native receipt、實際 contact evidence [7,6]、合成快轉到期末、原生守恆 [0,25] → [4,21]。Test-only 可選 `GENESIS_DISPUTE_FIXTURE_DIR` 保存兩份新 synthetic SQLite，供 Godot probe 使用，原生標準測試不寫此 fixture。不是實際外部模型、真實長時間遊玩或真實戰爭模擬。
- Godot 4.4.1 獨立 project/HOME `GENESIS_CIV_DISPUTE_UI_OK`（native pending/settled fixture，加中英方向與所有村可用性）已接入標準 runner。Exact build 既有 `GENESIS_CHRONICLE_REAL_MODELS_OK`、`GENESIS_BATTLE_REAL_MODELS_OK`、`GENESIS_VALLEY_TWO_MODEL_OBSERVER_OK`、`GENESIS_VALLEY_CRISIS_UI_OK`、`GENESIS_LEARNING_NATIVE_UI_OK`、主場景30 markers / GENESIS_SMOKE_OK 全部 rc0。REAL_MODELS 是既有 QA marker，全部是 test-owned localhost synthetic responses。無 Script Error。未執行跨平台 GitHub CI 或 Origin；沒有正式發布或實際模型長期選擇驗證。


### P07-T35-R01 — 區域自然資源驗收
- `cargo test --workspace --locked`：249 passed／0 failed／7 ignored（既有忽略；不算成功測試）。`cargo fmt --all --check`、`cargo clippy --workspace --all-targets -- -D warnings`、`cargo build --locked -p genesis-bridge` 通過。
- native Rust：立即消失、種子與氣候一致、有限區域槽位、重複採集、石材山區、遮蔽及舊 v9/v18 的 v19 遷移真實測試，學習 v3 與舊 sidecar 不互用。
- Godot：隔離 `target/ecology-random-ui-20261231` 使用獨立 user dir 確認 3D 採盡消失、原先採得 24 木材、保存重開沒有舊樹、從另一個合法格取得新來源。舊固定生長測試保留為 legacy fixture。最終最新原生 bridge 實跑 `GENESIS_SMOKE_OK` 共 30 個成功標記、`GENESIS_NATURAL_TERRAIN_UI_OK`，兩程序 exit 0，無 Script Error。Windows/Linux 必要 CI 尚未觸發。


### P07-T36-R01 動作回歸
- 原生 bridge motion_history 單元測試：正傷害接觸／死亡獨立窗口、事件雜訊不驅逐、到期及清除、容量上限。
- `tools/resident_full_motion_probe.gd`：四種族關節資料、休息分類、接觸及倒地事件保留、不可選取殘影、暫停、期限、起身／坐下／躺下及世界重置。
- `tools/resident_native_motion_probe.gd`：真正原生文明交鋒、受擊、休息、死亡，無外部模型；兩 probe 皆納入 `tools/run_client.py --smoke`。本機 Godot 4.4.1 兩 probe 及主場景 30 標記均 exit 0；完整 Rust workspace 251/0/7，fmt、clippy、bridge build PASS。遠端 CI 尚未執行。

### P07-T37-R01 批次模型開局
- `tools/chronicle_batch_profile_probe.gd` 實際 Godot 主場景、既有 native profile fixture、viewport 點擊，檢查全部／議會／代表居民、離線選項與個別覆寫、alias 重排與移除、MCP 安全草稿操作、無原生世界和 AI 狀態變更；不呼叫模型。RED 缺欄位，GREEN PASS。標準 smoke 接入，主場景 30 標記及不限次數 UI probe PASS；Python 5/5、Rust 251/0/7、fmt/Clippy PASS；跨平台 CI 尚未觸發。

### P07-T38-R01 動物、生態及 AI 觀察
- Rust 原生 wildlife fixture：陸水通行、受傷零糧逃離、捕魚/狩獵一次性收益、v20 持久重播、v19 餘量、地形清除、拒絕偽造與重複、容量及普通採集防繞過。Scheduler: 附近9格正值、遠方不洩漏、停用省略、白名單與經濟 freshness 保留。workspace 261/0/7；fmt、Clippy、bridge build 通過。
- `tools/wildlife_visual_probe.gd`：四模型 RGB/關節/HP、512/96/64 budgets、移動與暫停、事件與歷史載入 floor、scope UI/手札、移除/重置。初次真實 OpenGL 全黑已增 pigment RED→GREEN；獨立複審暫停 redraw 及舊事件重播修正後 GO。
- `tools/wildlife_native_probe.gd`：從隔離自然世界實際找到陸生與河魚、真實移動、原生居民自然飢餓後岸邊魚 hit/harvest 與陸生 hit/harvest（無人為傷害、不注入飢餓、不連外部模型），真實 Godot 主場景圖與收穫一致。兩 probe 納入標準 smoke。最終本機主場景30+兩 probe，原生自然地形與既有居民動作回歸 PASS，無 Script Error；Python 5/5。跨平台 CI 未觸發。


### P07-T39-R01 模型連線記憶與原生路由
- 標準 smoke 新增兩個獨立 Godot 程序：進階與嚮導各保存合成無金鑰 profile；重新啟動僅進入上帝模式後載入，批次六個角色及嚮導可選；忘記僅指定 ID，拒絕非法欄位與 URL，MCP 人工限定；合成 HTTP fixture 確認零請求。
- Mac native /10 直連路由 RED→GREEN：與 signed service 前綴遮罩完全一致才接受；拒絕 gateway/default、錯誤介面/遮罩、重複欄位、假 host、黑洞。保留 HOST + IFSCOPE 路徑及 TCP 綁定。
- 另行進行授權 Mac live read-only catalog 驗證與隔離 route-only restore；實際清單取得 13 模型，未推論。真實玩家存檔不參與測試；跨平台 CI 尚未觸發。

### P07-T40-R01 可調整主頁工作區
- 真實 Godot 回歸 `tools/workspace_layout_probe.gd` 已納入標準 smoke：1920 預設左 380／右 520；左右實際滑鼠輸入、三種預設、另開場景重讀偏好、1120 保留地圖、720 右側至少 330、3840 大寬度重新載入，頁籤不抖動且手動攝影機姿態不變。初次缺兩分隔線及寬度 RED，另有副窗／720／3840 RED→GREEN。
- macOS M2 Max OpenGL 實際原生視窗驗收，右側寬頁脫離再縮至 560×600、不裁切、重新停駐仍保留原寬。實際 1920×1080 截圖量測 380／932／520（其餘為間距及分隔線）。地圖與手札取自隔離雙谷原生遊戲，不是生成圖。
- Godot 4.4.1 標準 smoke exit 0，83 個 GENESIS 成功標記＋1 個 LEARNING_UI_PASS，無 Script Error；UI 測試使用更新後完整幾何及初版 MCP 註冊，最終 MCP 另獨立驗證共 237 個登錄、choice 禁止選自訂、既有六個未登錄學習控制明確保護為 human_only（不增加模型授權）。Python 5/5、Rust workspace 262/0/7 ignored、fmt、Clippy、bridge build 全通過。獨立複審 GO。
- 不呼叫真實外部模型、不讀寫玩家存檔、不替換正在執行的應用。隔離測試留必要日誌與本機實際截圖，Windows/Linux CI 尚未觸發。

### P07-T41-R01 共用 UI 元件基礎
- `tools/design_system_probe.gd` 實際主場景 RED→GREEN：暖金主按鈕、背景/文字及欄位邊框對比、焦點框、原生 SVG 開關/核取/下拉/數字按鈕、清單與 Range 主題、選中狀態、永久欄位名稱、原生表單錯誤、有效保存、刷新保持真實紅綠狀態、模型編輯清掉錯誤又保留清單、六步入口及次要地圖操作。使用合成 loopback profile，不送出真實模型請求。
- macOS 真實 M2 Max OpenGL 1920×1080 新主頁、AI 連線與嚮導錯誤畫面取得，native probe 成功；既有 10 項布局/字體/手札/控制窗/欄位驗收全通過，最後兩項純視覺微調另跑 layout、settings center、workspace、設計系統及原生畫面確認。
- Godot 標準 smoke 首段 69 個成功標記，至學習 UI 斷言失敗；在原始 HEAD acd42aa 對照副本重現。原因是 T40 將原本未登錄的學習控件明確標為 human_only，但 T32 舊測試只認 ID 不存在。斷言修正為六個 ID 皆 human_only 且實際 get/set/invoke 均拒絕，不更改權限實作、不降低標準；GREEN。從失敗步驟用最新原始碼逐項續跑至結尾，15 個 GENESIS 標記＋LEARNING_UI_PASS，合計 85 個成功標記；這是分段完整覆蓋而非全套同一程序一次 exit 0。
- MCP E2E 237 個登錄、Python 5/5、Rust 262/0/7 ignored、fmt、Clippy、bridge build 均通過；獨立審查原始問題修正後 GO，最終增量複審 GO。跨平台 CI 未觸發。實際畫面使用者指出整体觀感仍近舊版，視覺驗收尚未滿足，下一次改動應另做整頁設計核准。

### P07-T42-R01 整頁工作區與設定中心
- 新增 workspace_redesign、settings_workspace（繁中及英文）、observation_timeline 原生檢查，皆進標準 smoke；保留原分隔線、AI 控制、模態、設定原始欄位與手札可讀性等斷言。
- 標準檢查分段執行：前段 63 成功標記，首次在完整天氣 caption 失敗後以固定斷點還原獨立行；修正後天氣 integration 1 成功；後段 25 成功、exit 0。新增密度修正後的原手札測試及 3 組 288 列測試均 exit 0；原布局穩定、最大字、歡迎、三欄及主場景均另行通過。設定最終底部狀態欄更新後九組 probe 與 MCP 重跑通過；原生 Metal 相容渲染工作區、雙窗、設定通過。Rust 262/0/7 ignored、fmt、Clippy、Python 5/5。不可將分段本機驗證記為遠端 CI。
- 最終實際 1920×1080 frame 核對：workspace SHA-256 f870ad0c654d0823797fb18fd59a124d90bfa93cfe829eb540382216d6552eab；settings SHA-256 72fffcf5d4e9ac7ada69594bc11737f470f66c443f1781fd269faf8a26a6c05b。此為隔離測試世界、合成未連線設定，無真實模型呼叫。

### P07-T43-R01 任務工作區、手札與指定服務模型清單
- 標準 smoke 分兩段：整合版前段 70 成功標記，在後續新加「寬窗授權欄位不需捲動」的斷言失敗（舊快照）；欄位排列已修正，在最終快照重新執行該測試及所有後段，24 成功標記、exit 0。最終受影響的工作區、原分隔線、布局穩定、最大字、設定繁中／英文、手札及兩種字級、catalog 及 MCP 共 11 組重跑通過。不是單次全套 exit 0，也不是跨平台 CI。
- Native Metal/OpenGL 1920×1080 擷取四張真實遊戲畫面；探索 1422px、觀察右 864px。兩窗停駐與分頁測試通過。設定 720／1120／1920 寬、12／22／32 字級、雙語及真實來源清單測試通過。隔離 loopback 累計 5 GET／0 POST，沒有真實模型推論。
- Rust 262 passed／0 failed／7 原先 ignored、fmt、Clippy、Python 5/5、MCP 249 registered／11 tools 通過；獨立複審 GO。使用者真人可用性驗收及 Windows/Linux CI 未執行。

### P07-T44-R01 玩家全流程
- 標準 smoke 依修訂分段覆蓋 98 成功標記：最終 Rust SHA-256 確認版核心前段 43；穩定工具列版中段 34（至開局嚮導前）；最後取消復原版後段 21，另重跑工作區 1，exit 0。最後版實際主場景及兩程序存讀檔在工具列修正後另跑 34 標記 exit 0。未聲稱單次整套 exit 0；兩個舊快照故意遇到新增的 RED 斷言（存檔指紋／分頁／幾何／取消模式），修正後相關原生測試 GREEN。
- 新增四組：wizard_flow（18 組繁中英文×720/1120/1920×12/22/32、快速兩情境全部離線、120 Tick 無外部模型請求、批次與個別分配）；event_flow（真實村落、文明紀事及水生事件座標、無證據拒絕、三尺寸字體與獨立窗原生通過）；player_flow（空槽、手動/自動、損壞、唯讀預覽、實際改變 payload 的 SHA-256 拒絕、取消原模式、原分頁及畫面幾何）；model_status_flow（原生公開狀態形狀與 assignment_id／actor 識別、雙語）。實際 catalog 5 GET/0 POST，開局 fixture 另測 4 GET/0 POST。
- Rust 262 passed／0 failed／7 既有 ignored、fmt、Clippy -D warnings、Python 5/5、MCP 312 controls 及既有 11 tools，最後版 MCP exit 0。獨立複審發現並修正同秒更新、紀事原分頁、工具列換行、取消原角色，複審 GO。Mac 原生 1920×1050 實際四張流程畫面；存檔流程測試通過，但該截圖未成功捕捉設定層，不交付不可靠畫面。未測真人完成時間、未用真實外部模型，未觸發 Windows/Linux CI。

### P07-T45-R01 三種 AI 效能預設
- 最終快照單次完整 Godot 4.4.1 標準 smoke 102 個成功標記、exit 0；原生三模式各 180 Tick 離線快照一致，UI 99 個檢查（雙語、尺寸、字級、偏好、錯誤回饋），真實 localhost HTTP fixture 25 次請求，低配／平衡／高效能各峰值 1／2／4，從 4 降至 1 排空，503 後仍前進 100 Tick；沒有真實模型呼叫。
- Rust workspace 269 passed／0 failed／7 既有 ignored，fmt、Clippy -D warnings、bridge build、Python 5/5、MCP E2E 313 controls 均通過；新增效能預設人工限定，既有 AI 授權不變。三位獨立審查均 GO。
- Release benchmark：Mac M2 Max，固定種子、100／500／1,000 初始人口各 300 Tick，三模式完整快照一致、外部請求 0；1,000 人單 Tick P95 低配 1.085 ms／平衡 1.106 ms／高效能 1.071 ms。指標只涵蓋原生模擬與排程，不是 FPS 或模型推論速度；GTX 1050 Ti 尚未實測。Windows/Linux CI 未觸發，未打包。

### P07-T46-R01 預設上帝模式
- 原生 RED：初始 UI 與原生權限兩項未符合上帝模式；GREEN：兩項通過，啟動暫停 tick=0、不建立外部連線、手動三模式仍可切換。跨程序記住設定恢復兩筆有限 profile、實際 HTTP 0 GET／0 POST；.env 本身仍不授權。最後版主場景 30 成功標記／exit 0，player flow、wizard flow（18 組）、performance UI（99 檢查）、fresh startup、MCP 313 皆通過；沒有修改 Rust 核心。完整 102 標記為上一個 T45 提交的驗證，此次另跑受影響的回歸，不冒稱全套重跑。未觸發 Windows/Linux CI。

### P07-T47-R01 不限次數儲存狀態
- 真實 Godot UI RED：首次儲存後勾選被清除；GREEN：原生不限狀態及勾選一致，第二次儲存／記住連線均保留；明確取消勾選再儲存回有限，變更模型清除草稿許可但不改動已儲存 profile。Wizard 勾選保留、MCP 無法代存、記住檔案不含不限次數；兩程序重新載入仍有限及零 HTTP。全套標準 Godot 103 個成功標記／exit 0；Rust 269 passed／0 failed／7 既有 ignored，fmt、Clippy、Python 5/5、MCP 313、獨立安全複審 GO。無真實模型請求；Windows/Linux CI 未觸發。

### P07-T48-R01 真人式角色對話與決策監控
- 原生 Rust 278 passed／0 failed／7 既有 ignored；fmt、Clippy -D warnings、bridge build、Python 5/5。新增嚴格 public speech/schema（裸 action/reflection 不變）、最近同組意圖、1/2/4 上限保留對方模型意圖、原生自然語句與實際數據分離、精確 serial 收據等 RED→GREEN。1,000 初始居民、720 Tick 的兩獨立觀察帳本一致，遊戲 snapshot 不變；兩組實際原生世界 72 Tick 開啟與關閉對話結果一致。獨立原生、wire、UI 複審 GO。
- 最終 Godot 單次完整標準 smoke 107 個成功標記／exit 0；UI 183/183（繁中/英文、720/1120/1920、12/22/32，窄窗三頁、選取、搜尋及暫停捲動、提案名稱、實際觀察）。實際 native 72 Tick、7 對話組、0 外部連線；原生真實 Metal/OpenGL 截圖 1920×1080 有自然原生對話及右側實際數據。
- 原生 Godot→Rust→真實隔離 localhost HTTP fixture 共 6 requests，兩模型三輪的後續角色實際收到前一位同組語意，首兩合法提案 executed、第三提案 native rejected（精確 decision serial），畫面真實呈現。測試無對話模式舊 schema、非法欄位／URL 拒絕、停用重啟後在途 speech 不復活、當時 actor/peer facts 與 worker cap。不是對真實 LLM 的品質驗證；無真實模型呼叫。MCP 314 controls、AIDialogueMode human-only、對話內容不登錄。未觸發 Windows/Linux CI、未打包。

### P07-T49-R01 單一 .env 多模型來源
- Parser RED→GREEN 35/35；舊未編號與最多 8 組編號、跳號、格式/ID/權限等拒絕、相容舊草稿。進階 AI 與嚮導真實 UI 兩組獨立連線、明確儲存、不同角色指派、切換來源撤銷舊草稿授權、語言/大小回歸；進階同 ID 覆寫 RED→GREEN，明確手動更新仍可用。Wizard 57/57。
- 最終 Godot 標準 smoke 111 成功標記／exit 0，兩個隔離 HTTP 來源皆 0 GET／0 POST；Rust 278 passed／0 failed／7 既有 ignored，fmt、Clippy、Python 5/5、MCP E2E 316 controls、獨立複審 GO。原生核心不變。依使用者授權更新本機被忽略 `.env` 並使用同一原生 Godot loader 只讀驗證兩組有效、指定模型優先且原來源保留；沒有呼叫實際模型、沒有把真實設定寫入 Git。Windows/Linux CI 未觸發。

### P07-T48-R02 / P07-T50-R01 — 雙層調度、去重、外交會議

- Rust 1.94.0 全 workspace：328 passed／0 failed／7 既有 ignored；fmt 與 Clippy -D warnings 通過、bridge build 已佈署本機。18 新 scheduler 帳本／lease／時效測試及 64 組虛擬 1/5/15/30s × 1/2/4/8× × 4 proposal 矩陣（非真實等待），實際 150 Tick 合法長期 SetPolicy 通過；普通短期超限、原生 target 失效、等於 deadline 拒絕。慢服務觀察 bytes 減少、完整當前 typed facts 不變；無真實模型 token/s 測量。
- 原生 100/500/1,000 人各 720 Tick 確定性，snapshot 不變，雙語同組近期發言去重、真實外交事件觸發。學習物理 worker 發送 result 後仍活著時保留 lease；普通逾時/撤銷、會議在途與重試專用測試通過。
- 合成 HTTP fixture：兩 alias 共用單槽、五輪模型會議，世界 4 Tick/回呼持續前進，僅一次 exact-pair native agreement；原生測試覆蓋拒絕/期限相等/反提案版本/晚回覆/重複/存讀檔與取消、精確 B→C 不改選。另實際已配置未知容量預設1，明確 GET /slots 返回4，三模式實際峰值1/2/4、降檔排空；總 5 GET/25 合成 POST。均只用隔離 localhost fixtures、不呼叫真實 qwen35 或其他實際服務。
- 初輪標準 Godot battle 回歸未出現有效普通文明選擇／真實接觸；根因把整份 observation 變動當失效。改用有限短時間＋原生精確候選／當前資格，修正後原生 battle probe 通過。最終完整 Godot 4.4.1 smoke 單次 exit 0、111 成功標記、0 SCRIPT ERROR；雙語對話 UI 193/193；模型三輪公開意圖原有 fixture 6 requests 仍通過。MCP E2E 319、額外 3 控制 human_only，Python 封裝清單及安全底線 5/5；獨立 whole-branch 複審 GO。
- 最終 `client/bin/libgenesis_bridge.dylib` 與 `target/debug/libgenesis_bridge.dylib` SHA-256：2dda7c33e0a438331a3c5e6174d9da0405737c694b8f86cae9e4deeb57527286。未強制停止現役遊戲、未呼叫真實模型、未觸發 Windows/Linux CI、未打包。舊版已在運行的程序需自行正常存檔關閉後重新開啟才能載入新版本。

### P07-T49-R02 — .env 精確持久不限次數
- Parser 38/38；實際進階設定及嚮導記住兩組，八個隔離程序覆蓋重啟、來源改變、停用偏好、嚮導普通保存、進階改身分、手動撤回與 MCP 阻擋；兩個合成 HTTP fixture 0 GET/POST。原生本機兩組核准設定讀取均回傳 unlimited=true、requests=0（含 Tailscale 原生路由驗證），不意味模型推論成功。Rust 328/0/7 既有 ignored、fmt／Clippy 通過。獨立審查初審 NO-GO 後修正，複審 GO。
- 最終完整標準 Godot smoke exit 0，無 SCRIPT ERROR（舊規格測試更新後整套重跑）；Python 5/5、MCP E2E 319 控制項。

### P07-T51 模型連線管理
- Rust 335 passed／0 failed／7 既有 ignored；fmt、Clippy -D warnings、native bridge build。精確歷史 alias flight/receipt、其他 alias 共用槽不變、孤兒 pending 拒絕、revision、未結算撤權、受影響會議/學習與遲到回覆不復活。
- 完整 Godot smoke exit 0／122 成功標記／0 SCRIPT ERROR；真實四程序隔離 fixture 零 GET/POST，精確選取、取消、.env 防誤刪與無效、記憶/原生過時、寫入失敗、僅記憶 alias、重建 race、重啟；繁中/英文、720/1120/1920 × 12/22/32、寬窄配置檢查；Python 5/5；MCP E2E 323；獨立複審 GO。未呼叫真實模型或必要遠端 CI。

### P07-T52-R01 — 行動可用性與思考強度
- 全 workspace 367/0/7 既有 ignored、fmt／嚴格 Clippy；Python 5/5；MCP E2E 344（新增設定為 human-only）。原生遮罩、只 Wait 零 POST、精確目標、不可用提案拒絕、票據期限與強度、輸出用量超限、固定 lease、學習 v5/live replay、正確認知能力及隱私均有回歸；雙語 3 種寬度 × 3 字級設定頁、獨立兩程序原生強度持久與恰一合成 POST 通過。
- Godot 4.4.1 標準 smoke 第二次至居民 activity 之前 119 OK 標記，當次 exit 1（舊 fixture 的 Rest 時機不符合實際派發遮罩）；修正 fixture 的合法資源與派發/執行時機，不改產品或降低原驗收。獨立 review GO；實際 resident activity 3 次合成 POST、GENESIS_RESIDENT_AI_ACTIVITY_RUNTIME_OK；尾端 GENESIS_PLAYABLE_NATIVE_OK、GENESIS_TUTORIAL_ISOLATION_OK、GENESIS_WELCOME_FIT_OK、GENESIS_OVERVIEW_RESET_OK 均成功、無 SCRIPT ERROR。完整測試範圍分段通過，無單次完整 exit 0 宣稱。證據位於 target/t52-root-validation。Native SHA-256 303469e582f8b47df1278367892a066be644e0376da333d95a3f5bc318ae4290。未呼叫真實模型；Windows/Linux CI 尚未觸發。


### P07-T48-R03 多輪日常對話與分類（2027-01-01，本機）
- Rust workspace 最終 382 passed／0 failed／7 原有 ignored；`cargo fmt --all -- --check`、嚴格 workspace Clippy exit 0。新增 17 項對話相關測試：呈現真實近距離 3–8 句（2–4 Tick 間隔）、工作狀態、危急／短暫離開中止、清空、同種子與 100／500／1000 人規模固定 720 Tick 世界快照不變、模型隊列容量保護。精確雙居民查詢直接掃描 ECS，不複製全部居民；1,000 人 debug 500 次查詢約 49ms，非整體 FPS 量測。獨立原生與 UI/提示詞複審 GO。
- Godot 4.4.1 真實隔離 `dialogue_runtime_probe.gd` 22 筆原生發言／正常離線 Tick；另從真實橋接器取得居民 1/2 在 Tick 12、14、17、21、23、26、30、32 的八句實際對話；`dialogue_ui_probe.gd` 271/271、`dialogue_wire_probe.py` 六個合成 loopback 請求（3 模型回合、既有白名單/回執維持），MCP 344 controls、Python 5/5。無真實模型推論、無使用者存檔與設定變更。
- 完整標準 `run_client.py --smoke` 第一次既有動畫尺度檢查只有 1 中間幀（anchor error 0.002 px），第二次在 90s 程序期限未結束；診斷保留所有斷言、僅程序期限 180s 仍逾時，但截至 `GENESIS_ARTICULATED_RESIDENTS_UI_OK` 已看到前面 26 個成功標記（包含原相機動態）。Mac 同時有使用者圖形程序在執行，負載可能是因素，根因未完全確認；沒有修改或放寬相機驗收。完整標準 smoke 必須另重跑，**尚未通過**，不可把局部通過或先前 SHA 證據算成全部完成。Windows/Linux CI 尚未觸發。


### P07-T53-R02 重新基準化速度（2027-01-01，本機）
- RED：舊版純時計 48 項條件與九選項 UI 缺少；GREEN：實際 Godot 4.4.1 `GENESIS_PACING_CLOCK_OK`、`GENESIS_PACING_UI_OK`（寫入與兩程序重新開啟），主代理獨立重跑皆 exit0。八手動與 Auto 同種子／Tick 快照一致，實際 0.25、0.5、1、32× timer 及最高 native batch 8，2 秒回升、暫停、教學、編輯、三尺寸/字級與繁中英文顯示；動畫的物理倍率最低放寬至 0.0625，世界規則不變。
- `GENESIS_PACING_WIRE_OK` 真實隔離 loopback 僅一個 synthetic POST，普通/重要分類與回升使用新版倍率；MCP E2E 344 controls、相容數值 ID（含 `get`/`set`）、真實加速確認／拒絕、`state.speed` 舊欄、`displayed_speed` 與 `target_ticks_per_second`；Python 5/5。既有正式場景拆出 EditorSmoke、ResidentMotionSmoke、ModeContinuitySmoke 與 world atmosphere v20 均通過，獨立複審 GO 已處理額外真實速率測試及無關未使用變數。
- Rust 原生程式無變更，沿用既有已編譯橋接器；本次未重新聲稱新 SHA 的 Rust workspace 套件通過，未推送／CI。上一次完整標準 Godot smoke 因併行圖形負載時的動畫檢查／程序逾時尚待補驗；安排本次 commit 完整標準運行的補驗，不降低原有檢查標準。

### P07-T50-R02｜外交會議延期回歸（2027-01-01）

Provider schema RED 4，GREEN 46/0/1；Bridge meeting 16/16，loopback 模型協議測試 6 次請求、五輪有效發言及一次精確原生 pact、物理峰值 1；雙語 Godot dialogue UI RED 30+8、最終 389/0。Rust workspace 388/0/7 既有 ignored、fmt、Clippy 嚴格、Python 5/5、MCP 344/exit 0。實際日誌 `target/t50r02-final/{rust,clippy,build,python,mcp}.log`、`target/t50r02-envelope-green/ui.log`。完整標準 smoke 及 Windows/Linux CI 待驗證，不當作已通過；無真實模型。

### P07-T50-R03｜會議議程與可調式上限（2027-01-01）

Provider 48/0/1、Bridge meeting 22/22（ledger18/18）及合成 HTTP 10/9/1、queue cap 1/1。Godot UI 510/510、設定 write/read/invalid 三程序 exit0。完整 Rust workspace 396/0/7（既有 ignore）、fmt、Clippy、Python5/5、MCP345。保留 `target/t50r03-final/{rust,clippy,build,python-final,mcp}.log`、`target/t50r03-ui-final/ui.log`、`target/t50r03-limit-final/{write,read,invalid}.log`；完整標準 smoke/Windows/Linux CI 及真實模型品質尚未驗證。

### P07-T35-R02｜自然食源、野生動物與舊存檔（2027-01-01）

4 richer integration +3 map/slot/lottery +1 actual SQLite legacy v20 unchanged and richer v21 replay；learning 15/15。18 map/seed scenarios 45 villages reachable fruit 1–10步、600 Tick 全部存活並採食，7 demo 600 Tick 存活及覓食，原預置測試 fixture 保持。`GENESIS_WORLD_SETUP_WIZARD_OK`、`WIZARD_FLOW_RESPONSIVE_CASES 18`／`GENESIS_WIZARD_FLOW_OK`、`GENESIS_NATURAL_TERRAIN_UI_OK` 全部 exit0；Rust workspace 410/0/7、fmt、Clippy、Python5/5、MCP345。日誌 `target/t35r02-final/{rust,clippy,python,mcp,natural}.log`、`target/t35r02-playable-ui/{native-world-setup,native-demos,world_setup_wizard_probe,wizard_flow_probe}.log`。完整標準 Godot smoke/Windows/Linux CI 待驗；無真實模型。

### P07-T49-R03｜啟動對話與學習預設（2027-01-01）

Provider source parser 53/53；實際 startup `GENESIS_AI_ENV_STARTUP_OK`（default、true/false、invalid、settings-only、manual override、MCP guard、0 model requests）；`GENESIS_DIALOGUE_RUNTIME_OK` 22 native turns；`GENESIS_AI_TRANSCRIPT_WINDOW_OK`/`GENESIS_AI_TRANSCRIPT_WIRE_OK requests=2`（合成）。Rust workspace 411/0/7、fmt、Clippy、Python5/5、MCP345/exit0。日誌 `target/t49r03-final/{rust,clippy,python,mcp,transcript-final}.log`、`target/t49r03-env-tests/{parser,ai_env_startup_probe,dialogue_runtime_probe}.log`。全套 Godot smoke/Windows/Linux CI 未驗證。

最大字體實際佈局 `GENESIS_MAX_FONT_LAYOUT_OK`：3 尺寸 × 2 語言通過（target/t49r03-final/max_font_layout_probe.log）。

### P07-T50-R04｜外交原生預檢與公開發言（2027-01-01）
Provider 48/0/1、原生 bilateral 6/6、Bridge 85/85；合成 HTTP 10 次含一次無效修正，等待期間零 worker／零新增派發、Tick 正常前進、同一協議只結算一次；世界變化使協議失效。Godot 562/562、720×720 英文 32px 窄畫面驗證，Rust workspace 416/0/7 既有 ignored、fmt、Clippy -D warnings、Python5/5、MCP345/exit0、獨立審查 GO。日誌 target/t50r04-final/{rust,clippy,build,python,mcp}.log、target/t50r04-ui-green/ui.log、target/t50r04-geometry/output.log。實際安裝 native dylib SHA-256 31b60ed76c34931e42bf01bcb66d03ecd8384abbef52cfc9c30fd874487373ce。完整標準 Godot smoke（Mac 其他圖形程式高負載）與 Windows/Linux CI 尚未驗證；無真實模型。

### P07-T48-R04｜雙向居民對話、真實結果（2027-01-01）
RED：原模型連續發言、原生對方不回應；parser argue、provider 閉合 enum、UI 標籤與等待狀態、combat/not_dispatched/no_new_speech 原缺失。GREEN：22 ledger 測試，含 1000 人原生不變、同人阻擋、精確對方/票據/世代、同一對新世代原生再回覆、保留最新相同意圖不同 Tick、360 Tick／90s expiry、撤銷、離開/緊急/有限模型、cap，真實 runtime 同 Tick combat 先取消公開發言而 ordinary Wait 照常結算。Rust workspace 423/0/7 原有 ignored、fmt、Clippy -D warnings；Godot 實際對話 22 native turns，UI 725/725；合成 HTTP 10 次（6 舊部落及4新居民）、精確雙向、普通 request 無 dialogue_context 且實際回執 stale（原位置 freshness 未放寬）；Python5/5、MCP345、獨立複審 GO。日誌 target/t48r04-final/{rust,clippy,fmt,wire,runtime,ui,python,mcp,smoke}.log；native dylib ce1a9dc70122f8adb09025143142679b0f3473d934f7f1a66b38950693a83bc9。標準 smoke exit1：Generate 512² 斷言失敗，核對 client/biome_generation_smoke.gd 仍要求 20，原生 SNAPSHOT_VERSION=21，另修過時的驗收條件，不放寬地形與地圖尺寸。Windows/Linux CI 未觸發，未呼叫真實模型。

### P07-T35-R03｜新版存檔與地形驗收一致
RED: target/t48r04-final/smoke.log 實際 Generate 512² 失敗，舊測試固定 v20 與 native SNAPSHOT_VERSION=21 不符。GREEN: target/t35r03-final/smoke.log 中 GENESIS_BIOME_GENERATION_UI_OK 與 GENESIS_SMOKE_OK 通過；完整程序 exit1，後續 GENESIS_LLAMA_CPP_RUNTIME_FAIL: native fixture request failed to complete: llama-tribe 是另一項待查，未改該測試標準。修改僅測試版本預期，未修改產品原生程式；上一提交 Rust423/0/7 不冒充新 CI。Windows/Linux CI 尚未觸發。

### P07-T49-R04｜action-only fixture 與正式預設解耦，整合標準 smoke
RED：實際完整 smoke llama-tribe 失敗，診斷 mock schema 收到可選 speech 分支及 dialogue_context=true。GREEN：獨立兩個原樣嚴格 fixture 都成功，GENESIS_LLAMA_CPP_RUNTIME_OK（3 次）、GENESIS_LOCAL_UNLIMITED_RUNTIME_OK（104 個 unlimited＋1 finite），原 provider contract 完全未放寬；預設 dialogue=true 由 GENESIS_AI_ENV_STARTUP_OK 獨立驗收。完整標準 Godot 4.4.1 原流程 exit0，131 marker（128 unique），0 ERROR、0 SCRIPT ERROR；target/t49r04-final/{llama,smoke}.log。雙向 725/725、10 次合成請求、主圖、地形、動物、速度、學習、嚮導、模型來源與存檔全通過。T48-R04 最後 native dylib SHA-256 ce1a9dc70122f8adb09025143142679b0f3473d934f7f1a66b38950693a83bc9 不變；本修訂僅兩個測試 GDScript 和文件，原生程式與前 T48-R04 423/0/7 測試相同，未假稱新 SHA 的 CI。獨立複審 GO，未呼叫真實模型，Windows/Linux CI 未觸發。

### P07-T50-R05｜真實外交貿易、議題推進與原生結算
RED 已觀察：原議程兩方討論後仍可繼續 discuss；原 provider static enum 丟棄合法 trade；UI 缺交易及拒絕標籤；首次 trade cooldown 原未攔截。GREEN：原生 bilateral 8/8，精確木材10換糧食5、雙方 stock guard、容量/庫存/互補/敵對/錯對象/冷卻失敗不改世界、實際歷史及冷卻；Bridge 96/96，含 25 ledger、固定議題/一次釐清/有限 counter/舊 token/原生拒絕及真正兩邊同意。真實 loopback 10 次交易完整轉折（含反提案）、原生實際精確交換及總量守恆；既有 pact 10 次／包含冷卻時世界正常前進仍通過。Provider 50/0/1，trade-only schema 從主機 mask 精確閉合且非法候選零 transport。Rust workspace 432/0/7 既有 ignored、fmt、Clippy -D warnings；Godot 749/749、全套標準 smoke exit0，131 成功標記（128 互異）、0 ERROR/SCRIPT ERROR；Python5/5、MCP345；獨立複審 GO。實際 native dylib SHA-256 1ede7cb5bdb2bdfc68bd96590ec6ec99a8b893ca5d37c275c7ca2004a8ad334d。日誌 target/t50r05-final/{ledger-red,ledger-green,trade-cooldown-red,trade-cooldown-green,trade-wire,rust,fmt,clippy,build,ui,python,mcp,smoke}.log。未觸發 Windows/Linux CI、未呼叫真實模型，後續實玩觀察模型語句品質；已核准語意變更使舊測試的無限 discuss 期待改為明確結束，派發上限絕對邊界另驗證，未放寬原生規則、權限或既有測試。

### P07-T51-R02｜來源管理、原子編輯／移除與授權保護
RED：舊 v2 記憶復活、有效新來源草稿未列入（target/t51r02-red.log）、native 精確替換尚未存在（target/t51r02-native-red.log）。GREEN：native 精確替換／batch 兩個新增測試；來源 parser 53/53；實際來源管理兩程序 ENV_SYNC_MANAGEMENT/RESTART failures=0，包含實際 native 容量阻塞回滾、檔案同時修改、有效空清單、未明確來源標記保留、symlink 及 Unix 寫失敗原子性、嚮導與一般儲存的現行快照核對、MCP 守門；合成 HTTP listener GET/POST 皆 0。舊來源不限次數、記憶跨程序、設定頁 3 尺寸 × 3 字級 × 雙語、wizard 57/57、既有所有整合案例維持。標準 Godot 4.4.1 smoke exit0、134 成功標記（130 互異）、0 ERROR/SCRIPT ERROR；Rust workspace 434/0/7 原有 ignored，fmt、Clippy -D warnings、Python5/5、MCP350/exit0，獨立複審 GO。原生 dylib SHA-256 f977bd1da3e9fe62bbd2957685d6cf5153157efe2b003d251d70fb921b4ab83f（建置與實際 client/bin 相符）。日誌 target/t51r02-{red,native-red,native-green,batch-native,env-final,focused-suite}.log 與 target/t51r02-final/{smoke,rust-final,fmt-final,clippy-final,python,mcp}.log；首次並行 smoke 逾時與 MCP 速度斷言失敗原日誌保留，未修改驗收條件，標準序列重跑全部 exit0。Windows/Linux CI 未觸發，無真實模型、無直接真實設定寫入、不推送、不打包。

### P07-T50-R06｜原生／模型外交前置議程與精確結算
RED：精確 T83 即時結盟、普通模型/legacy/non-civ/中立爭糧旁路；舊關係票據可能被重解讀、原生接手模型-only 戰爭及未就緒冷卻。GREEN：core 40/40；bridge 真實合成 ledger 31/31 含雙方發言、Pact/Peace、警告/回應/確認宣戰、拒絕、撤權、時效、關係 stamp、精確對象與冷卻。原生 T83→T98 五輪、同一 intent 唯一事件；既有合法已敵對爭糧／守衛仍可用。
Godot UI1129/1129、正式議程因果連結、native/model 分離、精確 actor/target/action/serial/tick/state、失效／拒絕與繁英多尺寸。標準 smoke 首次失敗於舊 `dialogue_wire_probe` 立即結盟及已失效冷卻假設；定點修正為模型意向已登記、真正未結算與拒絕／精確原生結算、 真實不可用的 peace，保留原始隱私、授權、交替說話及 HTTP 上限。監控台舊即時 pact 斷言同樣依新語意 RED→GREEN，保留原始 system、observation、redaction、MCP 測試。全套第二次 exit0（133 GENESIS_*_OK 行，129 不同標記名、0 ERROR/SCRIPT ERROR），`GENESIS_DIALOGUE_NATIVE_PACT_OK intent=97 turns=5 events=1`、`GENESIS_DIALOGUE_WIRE_HTTP_OK requests=11`、`GENESIS_AI_TRANSCRIPT_WIRE_OK requests=2`。Rust workspace458/0/7、fmt、Clippy -D warnings、Python5/5、MCP350、獨立複審 GO；實際 client dylib SHA256 460a5ab22a20fbaab680c0bb4bef7af36ba8fadca4f6987a670e65de2d66b3ca。日誌 target/t50r06-final/{rust-final,fmt-final,clippy-retry,python,smoke,smoke-retry,mcp}.log、target/t50r06-bridge/dialogue-wire-green.log。Windows/Linux CI 未觸發，實際模型行為未測。

### P07-T48-R05｜居民發言、原生動作、真實前文及容量保護
RED：現有 provider claimed resident schema 有 bare action branch、wire 缺 peer 真實上一句及缺話產生假 turn（target/t48r05-final/wire-red-behavior.log）；UI RED 1199/56，ledger 滿額「未開口 reservation 淘汰歷史」另有 RED。GREEN：provider 52/0/1、ledger26/26（同代/跨對象/惡意快取重驗、無話不產生空群，24 組不被四個隱藏預約排擠；實際首句才淘汰），parser action-only／invalid speech 仍維持封閉 action 檢查、transcript privacy canary RED→GREEN。UI1199/1199 繁中/英文、原生 action status 與 dialogue_outcome 分離，保留上一真實句與終止原因、T50 事件精確連結。
完整 Godot smoke exit0，134 GENESIS_*_OK 成功行／130 不同標記名、0 ERROR/SCRIPT ERROR；`GENESIS_RESIDENT_REAL_SPEECH_BOUNDARY_OK`、`GENESIS_DIALOGUE_WIRE_HTTP_OK requests=15` 真正合成原生撤離守衛 effect 與 no_speech 並存、缺回覆保留一真實句無假發言、同世代 precise latest_peer_speech 和 raw transcript redaction、一般 action-only 無對話上下文、原先外交 native pact 及拒絕、精確 HTTP 次數不增加；`GENESIS_AI_TRANSCRIPT_WIRE_OK requests=2`。Rust workspace465/0/7、fmt、Clippy -D warnings、Python5/5、MCP350，獨立複審 GO。原生 dylib SHA256 a4f2983b67dc43d52af341900174709a8544994b30838ac28abd24b8f24290fa（實際 client 與 build 一致）。日誌 target/t48r05-final/{fmt,rust,clippy,python,smoke,mcp,wire-red-behavior,wire-green}.log、target/t48r05-ui-evidence/{red,green}.log、target/t48r05-plan/bridge-provider-regression2.log。未使用真實模型；Windows/Linux CI 未觸發。

### P07-T50-R07｜跨階段重複、真實角色及可用議程
RED：重複 Invite→Accept 可被計入發言、實際角色資訊缺 self.id；GREEN：不同角色及精確階段、自我/對方庫存、上一公開句、跨階段正規化拒絕、同一條款不同角色短確認例外、雙方精確原生結算，五組合成 HTTP 議程情境；不增加推論/結算權限。獨立複審發現無可用提案仍出現 propose，補回歸及修正，最終 GO。
完整驗證：Rust 468/0/7、fmt、Clippy -D warnings、Python5/5、Godot smoke exit0、136 GENESIS_*_OK 行／132 不同標記、0 ERROR/SCRIPT ERROR、UI1203/1203、既有 GENESIS_DIALOGUE_WIRE_HTTP_OK requests=15、MCP350/exit0。實際 client dylib SHA256 1bbd72a1d49d453762c5ce9f617b885fa66cd760a7834fd2e3851a671821cfd0。日誌 target/t50r07-final/{fmt-final,rust-final,clippy-final,python-final,smoke,mcp}.log。未以真實模型驗證自然度，Windows/Linux CI 未觸發。

### P08-T01-R01 階段驗收（尚未完整結案）
- `cargo test --locked -p genesis-core --test economic_development` 6/6（新世界開關、v21 保留、農田真實庫存／重播、實體運輸和貨幣守恆、獨立災害設定、偽造到貨和貨幣拒絕、銀行還款與逾期）。
- 活體捕捉 unit 1/1，既有 wildlife fixture 6/6；舊 SQLite food_knowledge/residential 7/7，richer_ecology_persistence 2/2（包括新增的 v21 位元組保留、v22 經濟快照讀回及 120 Tick 事件重播）。
- 隔離 Godot 4.4.1 `GENESIS_ECONOMIC_DEVELOPMENT_PASS`；真實新世界、上帝／觀察者／編輯者權限、舊世界、文明嚮導及部落面板。實際 MCP E2E 352 個 control，Python 5/5。嚴格 Clippy、bridge build 已通過；完整 Rust workspace 479/0/7，完整隔離 Godot 標準 smoke 單次 exit 0、152 個 GENESIS 成功標記（140 互異）、無 SCRIPT ERROR。R01 隔離 native SHA256 728af1ea97b8184a60c17ea01d20a6578a7e894e571476dc02dfb1a7b54e9fa4。
- 本機合成／離線世界，不使用真實外部模型，不碰使用者真實世界或現役 binary。遠端 CI 未觸發。

### P08-T01-R02 階段驗收
- economic_infrastructure 6/6：實際資助道路和阻擋後失效、工坊支付運具、加工收據、v22 舊格式不引入新規則及拒絕偽造、實際自訂作物成本與重播。commerce infrastructure unit 2/2：道路只收一份石材，手推車連續走兩格而步行一格。
- richer_ecology_persistence 3/3，包括 v22 原始讀取位元組相同、v23 自訂設定 SQLite 重播。R01 economic_development 6/6 仍通過。Godot 真實隔離場景 `GENESIS_ECONOMIC_INFRASTRUCTURE_UI_PASS` 驗證原生道路清單、兩種地圖呈現與刪除、Godot UI 提交自訂作物及觀察者／無效配方拒絕；地圖幾何使用合成兩格，原生道路實作另外由 Rust 真實模擬驗證。MCP E2E 358、Python5/5、嚴格 Clippy 通過。完整 Rust workspace 488/0/7；隔離 Godot 標準 smoke exit 0、153 成功 GENESIS 標記（141 互異）、無 SCRIPT ERROR；R02 native SHA256 2cfb60d08fb48cf7fcd1d52a020acadadfd6155a8f9f197c754d7b5aa76235a1。

### P08-T01-R03 自然演化與市場回歸（本機通過）
- 三個真實新文明 seed31／88／427，3 部落 36 人，600 Tick；修正前零貿易，修正後各 6／8／4 個部落成交計數、16／28／19 格道路、2／1／1 組織；累計糧食收成 133／113／109。每 Tick 貨幣守恆、人口上限與最後完整快照還原相等，不以人工注入國家／庫存作自然驗收。增加明確回歸斷言。
- 受控 1,000 初始居民／20 村／200 Tick 壓力驗證另列；最終數據以全套當前程式測試為準。
- 完整當前 Rust workspace 504/0/7（原有 ignored），fmt、嚴格 Clippy、Python5/5、MCP 365 登錄通過。最佳化 Release 原生千人／20 村／200 Tick：p95 7.812ms、最大 10.316ms，維持 1,000 人、貨幣守恆及快照重播；此為原生 Tick，非 Godot 整機 FPS 或 Windows/Linux 效能驗收。
- 額外 2,400 Tick 原生觀察（同三種子、完整守恆／重播通過）：期末人口 16／28／19，部落成交計數 16／14／6，道路 50／54／35，組織 8／6／3，貨幣發行 300／300／200。三世界尚存活但人口下降，不能保證長期穩定或持續成長；銀行貸款的真實交易、還款與逾期具受控原生回歸，這三自然世界沒有貸款發生。原生數據不代表完整奇幻社會演進或實機玩家驗收。
- 第一輪標準 Godot smoke 在新拆除 fixture T36 失敗，因實際自然村落的占用與必要倉庫保護皆生效，當時沒有合法可拆建物。診斷同 seed31 T48 工人離開後才有合法目標；測試增設 T36 兩種實際拒絕原因，原世界前進至 T48，原生守衛及確認／取消／過期／觀察者／實際拆除驗收均維持。修正後單項真實 Godot probe 通過；完整重跑通過。
- 完整當前版本隔離 Godot 4.4.1 重跑 exit0；157 GENESIS 標記行（145 互異，其中 150 OK/PASS 行），0 ERROR／SCRIPT ERROR；對話介面 1225/1225、效能介面 99/99、多環境嚮導 57/57。原生 SHA256 340c7308a94db9fb65e82cd00b8f40f8894f16407dae3a17b4f7097f2af11f6f，隔離測試二進位相符。Windows/Linux 必要 CI 尚未觸發。
