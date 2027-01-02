# GenesisMap AI 與 MCP 指南

分清兩種 AI：遊戲居民／部落的模型連線，以及玩家授權的本機查修 MCP。預設離線；MCP 預設關閉，配對碼及模型憑證不可分享。後續相容性與授權規則保留於各章。此指南也隨遊戲預覽包附在 mcp 目錄。末尾 MCP 原始計畫的分支限制屬歷史紀錄；本次文件整理後，功能納入 main，安全與授權要求不變。

## 目錄

- [P05 多 AI](#p05-ai)
- [llama.cpp 相容模式](#llama-cpp-compatibility)
- [自架 llama.cpp 不限次數](#llama-unlimited)
- [Windows／macOS 透過 Tailscale 連線到 llama.cpp](#tailscale-llama)
- [給 AI 查修 GenesisMap：本機 MCP](#debug-mcp)
- [P07-T08 本機 MCP：遊戲控制對照表](#debug-mcp-inventory)
- [P07-T08：本機查修 MCP（使用者已同意）](#debug-mcp-plan)

## 快速開始

上方「設定」或左側「更多」會開啟獨立設定中心（一般、顯示、操作、世界、AI 模型、存檔、進階、教學）。地圖不被內容寬度推動，模擬繼續原本的執行／暫停狀態；離開用「返回遊戲」或 Esc。AI 六步嚮導由上方直接開啟，或於設定中心的 AI 模型頁開始。手動連線／憑證與預算仍在進階 AI 設定；離開設定會清掉未儲存 API Key，不變更已儲存金鑰。MCP 配對移至「設定 → 進階」。世界替換或載入須經真人明確確認。

### 使用「開始 AI 世界」六步嚮導

1. 選情境：雙谷糧約（兩村、兩位議會代理）或文明紀事（三村、六位議會與人物代理）。
2. 選地圖：開闊平原、河谷、林地丘陵是真實原生地形；每次開啟嚮導提供新隨機種子，可重新抽選或手填。尺寸可用情境原始大小（64×48 或 80×64）、128×96、256×192。相同設定與種子可重現初始世界，外部模型後續決策未必相同。選「原始示範」則保留以前固定種子、尺寸與角色。
3. 選種族與人口：各村可為人類、精靈、矮人、獸人，種族實際影響居民生命週期與消耗；雙谷每村 4–12 人（預設8）、文明紀事 6–24 人（預設12）。人口較多可能加重糧食壓力，兩個情境的模型代理數量仍是2／6。「原始示範」使用固定人口及種族。
4. AI 連線：已有模型可跳過。新增時填服務位址（例如 `http://127.0.0.1:8080`），自動補全 Chat Completions 端點。按「測試 API／讀取模型清單」才送出清單請求（無推論）；失敗可手填模型。按「儲存此連線」僅限本次工作階段；無金鑰的本機或 Tailscale 連線也能選「儲存並記住無金鑰連線」，下次進入上帝模式時自動重新載入。
5. 分配模型：每位參與者選已儲存的模型或「離線規則」。選單立即反映連線變動，不需推進遊戲時間。文明紀事可設定每位代理的外部請求次數。
6. 核對種子、尺寸、種族、總人口、代理、決策與請求上限，再按「開始觀察」才替換目前未儲存的世界。建立失敗時原世界不變。不覆寫任何存檔；兩種情境均沿用既有「暫停自動存檔」規則，內容需手動儲存。

「已設定」不等於 API 可用；「API／清單測試成功」也不等於模型推論或遊戲決策成功。開始之後才會依既有安全與預算規則送出遊戲決策。Linux 或無法驗證通道的裝置，遠端 HTTP 需手動 SSH 轉送到本機迴圈，或使用需要 API Key 的遠端 HTTPS；Windows／macOS Tailscale HTTP 保留既有驗證與明確同意，不能傳 API Key。進階控制仍可使用。取消不替換世界，保持暫停以避免意外啟動外部代理。

### 本機 `.env` 預填連線（源碼開發版）

在專案根目錄複製 `.env.example` 為 `.env`（若已有檔案請直接編輯，不要覆寫），填入以下四個純文字欄位：

```dotenv
GENESIS_AI_PROFILE=llama-local
GENESIS_AI_BASE_URL=http://127.0.0.1:8080
GENESIS_AI_MODEL=your-local-model
GENESIS_AI_LLAMA_CPP=true

# 第二個來源（不同 ID、URL 或模型）
GENESIS_AI_PROFILE_2=llama-local-two
GENESIS_AI_BASE_URL_2=http://127.0.0.1:8081
GENESIS_AI_MODEL_2=your-second-local-model
GENESIS_AI_LLAMA_CPP_2=true
```

未編號的原本四欄等於來源 1；也可將第一組四欄全部寫成 `_1`，不可兩種格式混用。其他來源使用 `_2` 到 `_8`，可跳號。每組必須有完整四欄；另可選 `GENESIS_AI_UNLIMITED=true`（其他組加相同編號後綴），限 llama.cpp。ID 不可重複（不分大小寫）；未知欄位、非法 URL、不完整來源或超過 4096 bytes 會忽略整份 `.env`，不部分載入。

重新開啟遊戲，「開始 AI 世界」第 4 步與進階 AI 設定會預填並標記 `.env` 來源。有多組時，選「.env 模型來源」即可切換草稿，選取後必須逐一按儲存；切換來源不會覆寫已儲存的其他連線、自動指派、發送模型請求或授予不限次數。切換時清除未儲存金鑰、Tailscale 許可與不限次數勾選；相容模式按各來源配置。已明確儲存的多個來源可在角色分配選單任意選擇；多來源不預先指派任何角色。 多來源草稿若撞到既有連線 ID，儲存會拒絕覆寫。若確定更新既有連線，請在進階設定的管理清單按「編輯選定連線」、確認更新；嚮導只可確認尚未註冊的指定來源或使用新 ID，不會改寫 .env。支援 `127.0.0.1`、`localhost`、`[::1]` 的本機無金鑰連線；macOS 也允許預填精確 Tailscale IPv4:port 草稿，仍須親自勾選許可，且原生驗證路由。遠端 HTTPS 走既有手動設定。請核對模型後按「儲存此連線」；未保存不建立連線，未主動測試不讀取模型清單，不自行推論、建立 SSH 或開始世界。雙谷新分配可預選剛確認的同一連線，仍可自由更改並按最後「開始觀察」。不限次數偏好可由 `.env` 指定，仍須真人核對且明確儲存並記住；只有相同 ID、完整端點、模型、相容模式與路由的既有授權才在重啟時還原。`API Key`、Token 等禁止加入；須用系統安全憑證儲存。未知、重複、展開、URL 夾帶憑證等不合法內容會整份忽略，回到手動填寫。

`.env` 是 Git 忽略的本機檔案，不能提交；只有不含個人資料的 `.env.example` 進入版本控制。源碼版只從自身專案根讀取，不搜尋執行目錄；正式預覽包不包含、不讀此檔。既有存檔與已運行的世界不受影響。

### 記住已確認的本機模型連線（P07-T39）

首次須親自核對模型、連線位址與 Tailscale 授權，按「儲存並記住無金鑰連線」。此按鈕與一般僅本次有效的儲存操作分開；記住設定只含 ID、端點、模型、相容模式及明確 Tailscale 許可，保存在本機應用程式偏好檔，不進遊戲存檔或 Git。下次開啟 AI 嚮導或手動進入上帝模式時，使用原生驗證流程重新建立記住的連線（預設有限；符合 .env 的明確不限授權可還原）；不自動連模型、讀取清單或指派任何角色。Tailscale 路由無效時不載入，可恢復路由後重新進入上帝模式。新來源／修改身份須重新確認；將 .env 的 UNLIMITED 改為 false 後同步會撤回舊不限許可，再改回 true 須重新明確授權；也可用進階「編輯」取消勾選後確認更新。API Key／遠端需金鑰的連線仍維持本次工作階段，系統憑證規則不變。P07-T51 起，在進階 AI 連線設定「管理已設定連線」，選定 ID 後按「移除選定連線」，核對指派、在途、等候、會議及學習數量再按「確認移除」。P07-T51-R02 起，開發原始碼版的管理清單也會顯示尚未確認的 .env 草稿，可以直接編輯或移除；確認時精確寫回該筆 .env 欄位（保留其他組、註解及全域設定），並同步移除／更新記憶及原生連線，重啟不復活。新來源與修改身份仍要求明確驗證及授權。正式打包版不讀寫 checkout .env。確認後即時更新清單；受影響代理回到離線規則，取消未結算的該來源請求；世界、模型檔及憑證保留，已結算行動不回溯，遠端已收到的請求可能繼續直至退役。若外部手動修改 .env，請按「重新載入 .env」預覽確認（或下次啟動），失效的已證明 .env 來源即撤銷並同步清理；缺檔保留未確認舊記憶，可個別移除；空白或非法檔不自動刪除，最後一筆刪除會保留有效的全域設定標記。舊有限且沒有可證實來源標記的記憶保留為手動／舊版；同 ID 衝突須透過編輯確認，僅本次註冊不誤刪舊記憶。若預覽過期或來源不明，拒絕變更，重新預覽即可。非法或過大的設定檔整份拒絕，不覆寫原檔；MCP 無法操作記住、編輯、移除、來源同步。

### 在完全離線或自訂模型間切換

預設完全離線，部落及居民使用本機傳統規則。啟動雙部落示範後可切「上帝」，打開「更多 → AI」指定一個部落或重要人物；選 `local` 不發網路請求。外部連線只在你建立連線並指派 Agent 後使用，詳見 [P05 模型設定與限制](#p05-ai)。 Windows／macOS 上，不需要 API Key 的 llama.cpp 也可明確設定為 [透過 Tailscale 連線](#tailscale-llama)，不用另外開 SSH。


<a name="p05-ai"></a>

## P05 多 AI

### 試用

GenesisMap 預設使用本機規則；沒有模型相依，也不會自動建立或連接任何服務。切到「上帝」後開啟 AI 管理：

1. 試用雙部落示範。用部落或重要人物的 ID 綁定 `local`，可在不連網、不付費的情況看狀態。處理提案與讀取結果在固定 Tick 邊界。
2. 若你要使用 OpenAI-compatible API，給連線一個別名，填入完整的 `.../chat/completions` HTTPS 網址及模型名稱。非 loopback 的 HTTPS 連線需要 API Key；本機無金鑰伺服器可用 `http://127.0.0.1:<port>/v1/chat/completions`。唯一非本機例外是本預覽的 [Windows／macOS Tailscale HTTP 選項](#tailscale-llama)；任何其他 HTTP 主機都會拒絕，不使用代理或跟隨重新導向。不是所有名為「兼容」的服務都回傳此版所需欄位；沒有宣稱測過真實帳戶。
3. 需要 API Key 時，勾選後由金鑰欄寫入系統安全儲存。macOS 用 Keychain、Windows 用 Credential Manager、Linux 用 Secret Service。無法使用或被鎖定時不改用明文。輸入框清空，不提供讀回金鑰，勿把密鑰貼到網址、專案、聊天室或遊戲名稱。連線與綁定目前只保留在這次執行；重新啟動後請用相同別名及端點重新建立連線以使用已保存的金鑰。端點改變時不自動搬移原金鑰。
4. 觀察者只能讀取經過刪減的狀態、公開處理結果與 Provider 回報的用量；上帝才能連線、綁定、要求下一次決策或編輯憑證。這是本機模式，不是遠端登入機制。

### 邊界

### 雙谷 AI 自我適配（P07-T32）

設定 → AI 模型 → 進階 AI 設定（上帝模式）→ 雙谷學習與適配。預設關閉。只有已手動授權的本人自架、無金鑰、llama.cpp 不限次數連線可啟用相應部落的額外學習，付費或有限模式不自動擴張。獨立學習額度預設 12，可明確調到 24 或 48；不能低於已用與預留。一次完整候選最多五個請求（反思一個、相同歷史快照兩組 A/B 四個），模型不能更改額度、系統提示、遊戲速度或遊戲規則。學習不阻塞原生世界，正常遊戲工作優先，共用至多四個實體 worker 中的一個。

每累積四個**有效已結算模型糧約**才收集案例，沒有模型或僅等待／失敗／超時不算已學會。反思提供已結算的機制證據與有限列舉策略，固定遊戲機制手冊不可自行改寫。每次候選在世界快照獨立副本以同樣的 seed/RNG/Tick、同一原始觀察和另一側固定原生政策進行配對重播；訓練嚴格改善且未透露給反思模型的另一輪 holdout 不退步、自己的原生生存與糧食安全不得降低才採用。比較資料是隔離重播而非實況。各村有各自的有效策略；保留糧食是合理選項，不要求所有模型都分享。失敗／無更佳候選／預算或版本上限分開停止，**並不代表模型已收斂穩定**。

暫停學習保留現在使用的策略，復原回上一已採用版本並停止學習。手動儲存雙谷世界時，同一 app-private 存檔旁另保存小型學習 SQLite sidecar，只含版本、typed lesson、已驗證重播指標及 opaque 身分和世界 digest，原生世界 v21 格式與 sidecar 分離；不儲存原始 Prompt／對話／模型 Key／端點。讀取時須精確符合世界快照、機制版本及同一連線與模型身份，重新連線後仍需明確啟用；沒有匹配、上限或格式錯誤不會默默套用。世界與 sidecar 分開提交，若學習儲存失敗，世界本身仍已保存。不含模型權重訓練或自動跨世界移植。現行測試僅合成 loopback，不代表真實 8B 適配率。

雙谷糧約每 60 Tick 結算一次，只詢問當季真正收成村。新版 1× 約 24 秒，8× 約 3 秒，32× 約 0.75 秒；等待模型不會阻塞遊戲。模型如果未在同季、原生截止線前完成，依既有離線規則處理，不能把舊糧約套到下一季。清單中的「糧約已登記（未結算）」是核心已收到政策，不代表有糧食移轉；實際援助數量與來源仍看觀察手札。模型得到目前狀態的原生預估（收成、受潮、需求、餘糧、庫容、欠糧與前幾季紀錄），非保證的未來事實；部落可基於自己的安全與長期互助目標選擇保留、分享或回報；等待不新增糧約，也不撤銷同季已登記的糧約（尚未登記才由本機規則決定）。模型仍可以合法選擇保留，程式不強制分享。

派發時只有所在部落或人物的結構化遊戲資料。模型沒有 shell、SQL、檔案、瀏覽、金鑰及任意網路工具；輸出只有有限 JSON 動作，不能指定其他人的 ID。錯誤欄位、跨角色動作、過時觀察、失敗或逾時會取消；合法動作依然由 Rust 規則決定，不以「入列」當已執行。網路工作與 Tick 分離，無資料或超限會退回原有本機規則，或依設定暫停外部顧問。暫停外部顧問不代表停掉整個世界。

同一世界最多 32 個外部或本機顧問、同時 4 個外部工作；決策週期 10–3,600 Tick；有限模式每個 Agent 最多 1–100 次外部嘗試、每個連線 40、單次執行有限請求總量 100。自架 llama.cpp 可經真人明確授權選擇 [不限次數](#llama-unlimited)，但不影響付費／有限模式的額度。失敗重試會計入。存讀世界不補回連線／全域額度。這是請求次數與輸出限制，不是費用保證或 Provider 帳單核對；Provider 沒回報 Token 時，畫面不能把未知當成零費用。API 請求的真實計費請依服務商規則。

### 驗證

`cargo test --locked --workspace` 驗證資料範圍、事件和週期、延遲及上限、跨目標或格式錯誤、回退、傳輸逾時和回應限制。Godot 4.4.1 的 `python3 tools/run_client.py --fetch-engine --smoke` 額外用唯一本機合成 API 回傳測試資料，不使用實際憑證、費用、網站或帳戶，並保留先前地圖、生存與部落回歸。Windows 用 `py -3`。系統資料庫實際解鎖及各服務商帳戶授權需另以你的裝置驗證；此階段沒有 P06 外交／戰鬥、實機效能或新發行。


---

<a name="llama-unlimited"></a>

## 自架 llama.cpp 不限次數

1. 「開始 AI 世界」第 4 步，或「設定 → AI 模型 → 進階 AI 設定」的連線設定，選 llama.cpp 相容模式、關閉 API Key，填寫本人控制的本機迴環連線（含你自行建立的 SSH 轉送）或 Windows／macOS 已驗證 Tailnet HTTP。
2. **只有確認是自己管理、非付費代理的 llama.cpp**，才手動勾「自架 llama.cpp：不限次數」，再儲存連線並指派角色。預設有限；同一份本機連線草稿儲存成功後保留勾選，連續儲存或記住無金鑰連線不會取消本次授權。更改身分、端點、模型、憑證／信任或相容模式會撤銷草稿勾選，重新儲存不勾選即回有限模式。Tailscale 儲存後仍清空草稿，已儲存連線的狀態以原生連線清單為準。一般僅本執行階段有效；相符 .env 且明確記住的連線例外。不能由 MCP 啟用或代為儲存不限連線。URL 和相容勾選不代表已確認服務所有權。HTTPS 遠端付費服務、需金鑰連線均保持有限額度。
3. 觀察畫面可見每位代理實際嘗試數、連線實際派發數、有限用量與上限、暫停原因。有限模式耗用的額度獨立於不限模式，不會因更換 alias 的設定、重開世界或在兩模式間切換而補回連線或全階段額度。單一世界的角色額度與舊版一致。
4. 不限次數只解除累計配額（角色、連線、工作階段）；仍受每位代理間隔、每次決策最多兩次、12 秒請求／27 秒決策、四個實體並行工作、128 輸出 token、安全傳輸與結構化提案驗證限制。逾時或服務失敗仍按原備援設定執行。暫停代理和暫停世界是不同狀態。

不保證零成本：由本機端點轉送到第三方可能計費，必須由你確認；程式沒有探測伺服器所有權或費用。Windows／macOS Tailnet 連線仍須 OS 路由驗證，每次請求重新確認；Linux 只支援自行轉送的 loopback 或既有 HTTPS 有限模式。模型用量缺失仍不等於零 Token。世界存檔不含端點、金鑰、授權或推理原文。

<a name="llama-cpp-compatibility"></a>

## llama.cpp 相容模式

供確實支援 OpenAI 相容 Chat Completions 與 JSON Schema 的 llama.cpp 伺服器使用。只改該連線送出的遊戲決策格式，其他服務預設不變。

1. 切到上帝模式，開啟「更多 → AI → AI 設定 → 連線設定」。
2. 輸入服務的完整 `/v1/chat/completions`，以及伺服器列出的完整模型 ID。若使用 Windows／macOS 已驗證的 Tailscale HTTP 路由，另勾「允許 Tailscale HTTP（此連線）」並保持 API Key 關閉。如果走 HTTPS 或本機，沿用原本的連線規則。
3. 勾選「llama.cpp 相容模式」，儲存此連線，再把部落或居民的模型設定指向該連線。這項選擇只存在本次執行的連線，不寫入遊戲存檔；切換連線時請重新核對設定。

### 功能界線

- 相容模式傳送關閉思考的樣板選項與嚴格 JSON Schema：部落可等待、提出已支援建造、製造和基本政策；居民只可等待或休息。提議仍須通過遊戲現行權限、狀態和成本驗證。沒有工具、任意命令、歷史／存檔或憑證存取。
- 只有正常結束的結果才能驗證。模型先把額度用在思考、輸出截斷、拒答或回傳不合規資料時，不會猜測行動或放寬規則，改走原先指定的本地規則／暫停備援。
- 一般連線每次至多 5 秒；相容模式每次至多 12 秒、同一次決策總上限 27 秒；維持原有最多兩次及每次 128 個輸出 token。失效的工作若底層仍未返回，保留其既定的最多四個並行槽之一，不重複派出同一角色的請求。此期限不是要求所有模型都能在時限內完成。
- 私人 Tailscale HTTP 僅限 Windows／macOS 的原生路由驗證，禁止 API Key、代理及重新導向；沒有新增明文遠端通道。失敗分類不存放原始回應或推理內容。


---

<a name="tailscale-llama"></a>

## Windows／macOS 透過 Tailscale 連線到 llama.cpp

GenesisMap 預設離線、使用本機規則。在 Windows／macOS 預覽，若你的無金鑰 llama.cpp 伺服器只能由同一個 Tailnet 存取，可明確允許該條模型連線走 Tailscale HTTP，而不用自己先開 SSH。普通區域網路、其他 VPN、公開 HTTP、主機名稱（含 MagicDNS）、使用者名稱、金鑰、查詢字串及重新導向均不適用這個例外。

### 開始前

- Windows／macOS 電腦與模型主機都需登入同一個 Tailnet，且允許這台電腦存取模型服務連接埠。Windows PowerShell 或 macOS 終端機執行 `tailscale status`，對照模型主機名稱和 Tailscale IPv4。請勿把 Tailnet 裝置清單張貼出去。
- 模型服務只應接受你在 Tailnet 內授權的裝置。不要為了免金鑰連線而在路由器開啟轉發、公開服務，或取消需要的防火牆限制。若服務原本要求 API Key，保留其驗證，改用 **HTTPS**。
- 用模型伺服器實際提供的模型 ID 或啟動時設定的別名。遊戲不會自動掃描或探測模型主機。

### 遊戲設定

1. 上方切「上帝模式」，開啟左側「更多 → AI」。
2. 在模型連線填別名（例如 `llama-tailnet`）、完整網址（例如 `http://100.100.1.2:8080/v1/chat/completions`，替換成你在 Tailscale 看到的實際位址與連接埠）、模型 ID。
3. 勾「允許 Tailscale HTTP（此連線）」。遊戲會停用「此連線需要 API Key」和金鑰欄。按「儲存連線（僅本次工作階段）」或「儲存並記住無金鑰連線」，再依 [AI 操作](#p05-ai) 指派部落或重要人物並讓時間前進。儲存設定不等於模型已成功回覆；請看 AI 提案的實際狀態。
4. 連線與此同意只保留在本次執行。重新啟動要重新設定；在表單變更網址等資料時也要重新確認。

嚮導可直接填寫精確的 Tailscale IPv4:port（例如 `100.100.1.2:8080`），程式自動補完端點；其他裸 IP 不會自動轉成 HTTP。

### 安全邊界及疑難排解

Windows／macOS 必須實際選到已啟用的 Tailscale 通道；僅符合 `100.64.0.0/10` 的 IP 並不足以允許連線。程式儲存設定時只查本機路由，不傳資料。真的要送出模型請求時，會再次確認系統選出的路由、已啟用且符合官方 Tailscale Tunnel 身分的介面、來源 IPv4 和具體的節點網段路由（不接受 exit node 單純提供的預設路由）。之後將一條 TCP 連線綁定到該介面與來源位址，連上後再次核對來源、目的及目前路由，全部符合才送模型請求。沒有代理、重新導向、API Key 或驗證標頭，也沒有平行嘗試其他網路。模型只看到既有的結構化遊戲觀察；它的提案仍需通過原生白名單和遊戲規則。

macOS 僅支援已驗證的官方 Standalone 系統延伸功能：系統啟用狀態、Apple 程式碼簽章與 Team ID、原生連線 service 和介面、來源 IPv4、精確目的主機路由或與已驗證服務前綴／遮罩完全一致的直連 CLONING + STATIC 網段路由皆須一致（不接受預設路由或閘道）；TCP 使用 IP_BOUND_IF 和來源位址綁定，連線後再次查核。App Store 或自訂 Tailscale 模式尚未驗證，拒絕而非降級。

- 顯示無法驗證 Tailscale 通道：檢查 Tailscale 已連線、IP 正確、路由確實經過 Tailscale；不要改用其他 HTTP 主機。使用者空間代理模式或無法驗證成官方 Tailscale 介面的自訂安裝亦會拒絕。
- 已有有效路由但逾時：檢查模型伺服器正在運作、連接埠正確、Tailnet 權限與主機防火牆。本機的路由檢查不證明伺服器接受連線或模型 ID 正確。
- Linux 或目前沒有可驗證的 Tailscale 通道：改用有 API Key 的 HTTPS 端點，或先自行建立 SSH 本機轉送，再在既有設定使用 `http://127.0.0.1:<本機轉送埠>/v1/chat/completions`。不會靜默降級成直接 HTTP。
- 對已授權的模型主機，Tailscale 保護 Tailnet 傳輸；HTTP 本身沒有 TLS，也不驗證模型服務身分。不要用此模式傳 API Key；需要 HTTP 層的金鑰或服務身分驗證時選 HTTPS。

參考：[Tailscale IPv4 位址與範圍](https://tailscale.com/docs/concepts/tailscale-ip-addresses)、[CGNAT 路由衝突](https://tailscale.com/docs/reference/troubleshooting/network-configuration/cgnat-conflicts)、[Tailscale CLI](https://tailscale.com/docs/reference/tailscale-cli)、[Windows IP socket 選項](https://learn.microsoft.com/en-us/windows/win32/winsock/ipproto-ip-socket-options)。


---

<a name="debug-mcp"></a>

## 給 AI 查修 GenesisMap：本機 MCP

這是**控制你眼前這一場遊戲**的開發工具，不是居民使用的模型連線。預設關閉；不修改存檔格式、不開區網服務、不啟動外部模型。建議先開測試世界，並只配對信任的本機 MCP 用戶端。只需安裝 Python 3.9+；不需要安裝 pip 套件。

### 第一次使用（Windows / Linux）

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

### 從 AI 開始一次實際查修

「先讀 state；切到地圖編輯模式，打開地圖分類，選塗繪工具；把座標 (4,3) 設成森林，讀回地形並拍遊戲畫面。不要呼叫模型或覆寫存檔。」

1. `set {id:"Mode",value:1}`、`invoke {id:"TabMap"}`。
2. `set {id:"Tool",value:2}`、`set {id:"Terrain",value:1}`。選單索引由 0 開始；可先用 `get` 查目前選項。
3. `map {action:"edit",x:4,y:3}`，看 `terrain` 與遊戲訊息。用 `screenshot {}` 看該視窗。無實際顯示器（headless）不能截圖。
4. 要復原：`invoke {id:"Undo"}`。地圖選格不會幫你暗中畫地；繪圖模式下請先切回「檢視」再 select。
5. AI 提交 Save、Load、建立世界、觸發模型、多格地圖覆寫／復原，或可能間接消耗外部模型預算的指令（含已連外模型的執行中加速），會先收到 `pending / ticket`。你在遊戲確認、拒絕或等待逾時。AI 用 `approval_status` 查結果；**不能自行批准**。情境若改變，請先暫停再重送。確認畫面不會出現在 MCP 截圖中。`dispatched` 只表示送到原有遊戲邏輯，世界是否接受／排隊請讀回狀態與事件。

### 工具與涵蓋範圍

| 工具 | 用途 |
| --- | --- |
| inventory / get | 依穩定 ID 列出控制項、種類、可見與可用狀態；get 提供選項及範圍 |
| set / invoke | 經過檢核，沿用設定欄／按鈕原有操作；先開對應面板及模式，不能跳過遊戲規則 |
| state / map | 暫停、速度、模式、時間、地圖與角色統計；指定 tile 檢視、對焦、生成、畫地形、矩形選取 |
| diagnostics | entities 用 kind=resident + resident_id；events 為近期原生事件；ai 為連線、計數、最近錯誤與已驗證的決策；audit 為最近 64 次 MCP 操作，不記入參數或憑證 |
| screenshot | 遊戲 viewport PNG（最長 960×720），不拍桌面或其他應用程式 |
| save_slots / backup | 檢查手動、自動及查修備份槽是否存在。暫停後用 backup(create/restore/restore_previous) 在專用槽輪替備份；不是異地備份。原遊戲的 Save/Load/Previous/AutoLoad/AutoPrevious 保持原有行為 |
| approval_status | 用短效 ticket 讀取本次人工授權結果 |

遊戲設定群包含時間、七區導覽、視角、地形／資源／筆刷、居民、部落建築／製造／交易、外交、教學、雙谷與文明六個角色、角色決策預算、模型設定與遊戲顯示。具體 ID 見 [逐項清單](#debug-mcp-inventory)。AI 連線頁可編輯端點草稿、模型與 profile ID，選角色、分配已存設定、調整間隔及上限。提交／替換 profile 及送出模型決策必須人工同意。已存在的連線只公開 Rust 明確列出的資訊，**不回傳已儲存 URL、金鑰、提示詞、模型原始回應或私有推理**。MCP 不能設定或移除 OS keychain；Tailscale HTTP 信任及自架 llama.cpp 不限次數勾選只能由你自己操作；不限草稿開啟時 MCP 不得提交連線。

不提供任意腳本、SQL、磁碟路徑、OS 滑鼠鍵盤、系統日誌、彈窗確定鍵或其他程序的截圖。不取代 GPU profiler／IDE 程式碼除錯器。配對不是作業系統安全邊界：若有人能讀你的用戶端環境、剪貼簿或帳號，請關閉配對並換碼。


---

<a name="debug-mcp-inventory"></a>

## P07-T08 本機 MCP：遊戲控制對照表

以下是文明分支本版逐項審閱的穩定 ID；工具會重新查詢目前畫面並檢查可見、可編輯狀態。未列入的新控制項預設拒絕，僅以類型與未審閱個數列出，不回傳文字內容。

六步 AI 世界嚮導另有明確的人員限定 ID：`StartAIWorld`、`WizardScenario`、`WizardMapPreset`、`WizardMapSize`、`WizardMapSeed`、`WizardMapReroll`、`WizardVillageSpecies0` 至 `WizardVillageSpecies2`、`WizardVillagePopulation0` 至 `WizardVillagePopulation2`、`WizardAlias`、`WizardAddress`、`WizardRequiresKey`、`WizardTailnet`、`WizardLlama`、`WizardKey`、`WizardProbe`、`WizardCatalog`、`WizardModel`、`WizardSaveProfile`、`WizardRole0` 至 `WizardRole5`、`WizardBudget`、`WizardCancel`、`WizardBack`、`WizardNext`、`WizardFinish`。另含 `WizardUnlimitedLocal`。這些控制不透過 MCP 讀取、執行或截圖；動態角色 ID 僅在對應頁面建立，仍保留固定分類。原有進階設定 ID 與權限不變。設定中心安全頁籤可透過既有 More 按鈕或新增 SettingsGeneral、SettingsDisplay、SettingsControls、SettingsAdvanced、SettingsCenterClose 導覽；SettingsStartWizard、SettingsCancelAction、SettingsConfirmAction 只允許人工操作。

- 文明紀事 AI 開局：`ChronicleBatchProfile` 選既有連線或離線、`ChronicleBatchScope` 選全部／議會／代表居民、`ChronicleBatchApply` 僅更新六個開局草稿選項。原有 `StartCivilization` 人工確認與 AI 使用限制不變。

### BUTTONS (116)

`WorkspaceToolsToggle`, `AIWorkspaceConnection`, `AIWorkspaceAssignment`, `AIWorkspaceLearning`, `AIWorkspaceStatus`, `ObservationTabJournal`, `ObservationTabChronicle`, `ObservationTabAI`, `ObservationAIClose`, `ObservationAITranscript`, `AITranscriptToggle`, `AITranscriptClose`, `ControlWindowToggle`, `ControlWindowDock`, `ControlWindowControls`, `ControlWindowJournal`, `ControlWindowChronicle`, `HudCollapse`, `HudExpand`, `ValleyJournalMapToggle`, `ValleyJournalToggle`, `ValleyJournalClose`, `ValleyJournalDock`, `ValleyJournalWide`, `ValleyJournalAll`, `ValleyJournalModel`, `ValleyJournalLocal`, `ValleyJournalAid`, `ValleyJournalFollow`, `ValleyJournalLatest`, `Settings`, `SettingsCenterClose`, `SettingsGeneral`, `SettingsDisplay`, `SettingsControls`, `SettingsAdvanced`, `TabObserve`, `TabMap`, `TabResidents`, `TabBuild`, `TabTribes`, `TabMore`, `TribeEconomy`, `TribeDiplomacy`, `MoreWorld`, `MoreSave`, `MoreAI`, `MoreHelp`, `RunPause`, `Step`, `FullMap`, `DetailMap`, `FitDetail`, `Rotate`, `ZoomIn`, `ZoomOut`, `PanLeft`, `PanRight`, `PanUp`, `PanDown`, `CloseSelectionCard`, `FocusObject`, `SelectionCardDetails`, `ChronicleToggle`, `CloseChronicle`, `ChronicleHistory`, `ChroniclePeople`, `ChronicleNations`, `ChronicleBattle`, `ChronicleWildlife`, `ChronicleSetup`, `ChronicleFollow`, `ChronicleBattleFocus`, `ChronicleBatchApply`, `CivilizationSetup`, `ApplySelection`, `ClearSelection`, `Undo`, `Redo`, `Spawn`, `Generate`, `ActivateEcology`, `EcologyDemo`, `ResidentialDemo`, `SurvivalDemo`, `TribalDemo`, `PlayableDemo`, `StartCivilization`, `StartValley`, `LocateTribe`, `FoundTribe`, `SendTribeOrder`, `Pact`, `DeclareWar`, `Betray`, `Peace`, `Save`, `Load`, `Previous`, `AutoLoad`, `AutoPrevious`, `BeginnerTutorial`, `TutorialStart`, `TutorialLocate`, `TutorialPlaceFood`, `TutorialStep`, `TutorialObserve`, `TutorialFinish`, `TutorialRestart`, `TutorialSkip`, `Language`, `DisplayResolutionReset`, `HudFontReset`, `AIProfileSave`, `AIAssign`, `AITrigger`

### OPTIONS (37)

`WorkspacePreset`, `Mode`, `Speed`, `Tool`, `Terrain`, `Species`, `Follow`, `Deposit`, `DisplayResolution`, `HudTextSize`, `HudFontFamily`, `HudFontSize`, `TribeRoster`, `TribeSpecies`, `TribeAction`, `HarvestResource`, `Building`, `TradeTarget`, `TradeGive`, `TradeReceive`, `NationPolicy`, `DiplomacyActor`, `DiplomacyTarget`, `AIActorType`, `AIActor`, `AIAgentProfile`, `ChronicleResident`, `ChronicleBatchProfile`, `ChronicleBatchScope`, `ChronicleProfile0`, `ChronicleProfile1`, `ChronicleProfile2`, `ChronicleProfile3`, `ChronicleProfile4`, `ChronicleProfile5`, `ValleyProfile0`, `ValleyProfile1`

### NUMBERS (14)

`Radius`, `Elevation`, `Amount`, `Density`, `WorldWidth`, `WorldHeight`, `TribePopulation`, `HarvestAmount`, `CraftBatches`, `TradeGiveAmount`, `TradeReceiveAmount`, `AIPeriod`, `AIBudget`, `ChronicleBudget`

### TOGGLES (11)

`Grid`, `GuardDuty`, `CombatRule`, `NewWorldEcology`, `AutosaveEnabled`, `HudLargeText`, `AIToggle`, `AIRequiresKey`, `AILlamaCppCompatibility`, `AIPauseOnFailure`, `ChronicleModelsOnly`

### FIELDS (4)

`Seed`, `AIModel`, `AIProfileID`, `AIEndpoint`

### PROTECTED (183)

`EconomicMarketExpand`, `EconomicTaxMode`, `EconomicTaxRate`, `EconomicTaxApply`, `EconomicPolicyMode`, `EconomicPolicyApply`, `EconomicDemolish`, `EconomicCropExpand`, `EconomicCropMode`, `EconomicCropSeed`, `EconomicCropGrowth`, `EconomicCropHarvest`, `EconomicCropApply`, `EconomicDisease`, `EconomicFamine`, `AIWorkspaceThinking`, `AIThinkingOpen`, `AIThinkingMode`, `AIThinkingPreset`, `AIThinkingTokens`, `AIThinkingTimeout`, `AIThinkingTemperature`, `AIThinkingHistory`, `AIThinkingEnabled`, `AIThinkingReasoningBudget`, `AIThinkingApply`, `AIThinkingReset`, `AIThinkingProfile`, `AIThinkingProfileMode`, `AIThinkingProfileApply`, `AIThinkingActor`, `AIThinkingActorMode`, `AIThinkingActorApply`, `AIThinkingProbe`, `AIThinkingProbeConfirm`, `AIThinkingProbeCancel`, `AICapacityProbe`, `AIMeetingPeer`, `AIMeetingStart`, `AIMeetingLimit`, `AIEnvSource`, `WizardEnvSource`, `AIDialogueMode`, `AIPerformancePreset`, `RestoreLatestSave`, `ContinueLastWorld`, `EventLocationReturn`, `WizardQuickStart`, `WizardExistingProfile`, `WizardReuseProfile`, `WizardBatchScope`, `WizardBatchProfile`, `WizardBatchApply`, `ChronicleLatestModelLocate`, `ValleyJournalLocate0`, `ValleyJournalLocate1`, `ValleyJournalLocate2`, `ValleyJournalLocate3`, `ValleyJournalLocate4`, `ValleyJournalLocate5`, `ValleyJournalLocate6`, `ValleyJournalLocate7`, `ValleyJournalLocate8`, `ValleyJournalLocate9`, `ValleyJournalLocate10`, `ValleyJournalLocate11`, `ChronicleEventLocate0`, `ChronicleEventLocate1`, `ChronicleEventLocate2`, `ChronicleEventLocate3`, `ChronicleEventLocate4`, `ChronicleEventLocate5`, `ChronicleEventLocate6`, `ChronicleEventLocate7`, `ChronicleEventLocate8`, `ChronicleEventLocate9`, `ChronicleEventLocate10`, `ChronicleEventLocate11`, `ChronicleWildlifeLocate0`, `ChronicleWildlifeLocate1`, `ChronicleWildlifeLocate2`, `ChronicleWildlifeLocate3`, `ChronicleWildlifeLocate4`, `ChronicleWildlifeLocate5`, `ChronicleWildlifeLocate6`, `ChronicleWildlifeLocate7`, `ChronicleWildlifeLocate8`, `ChronicleWildlifeLocate9`, `ChronicleWildlifeLocate10`, `ChronicleWildlifeLocate11`, `ChronicleMemoryLocate0`, `ChronicleMemoryLocate1`, `ChronicleMemoryLocate2`, `ChronicleMemoryLocate3`, `ChronicleMemoryLocate4`, `ChronicleMemoryLocate5`, `ChronicleMemoryLocate6`, `ChronicleBattleLocate0`, `ChronicleBattleLocate1`, `ChronicleBattleLocate2`, `ChronicleBattleLocate3`, `ChronicleBattleLocate4`, `ChronicleBattleLocate5`, `ChronicleBattleLocate6`, `ChronicleBattleLocate7`, `ChronicleBattleLocate8`, `ChronicleBattleLocate9`, `AIModelProbe`, `AIModelCatalog`, `AILearningLimit`, `AILearningLimitApply`, `AILearningToggle1`, `AILearningRollback1`, `AILearningToggle2`, `AILearningRollback2`, `AIProfileRemember`, `AIProfileForget`, `AIProfileSelection`, `AIProfileEdit`, `AIProfileRemoveConfirm`, `AIProfileRemoveCancel`, `AIProfileEditConfirm`, `AIProfileEditCancel`, `AIProfileRefreshSources`, `AIProfileRefreshConfirm`, `AIProfileRefreshCancel`, `WizardRememberProfile`, `ValleyJournalRow0`, `ValleyJournalRow1`, `ValleyJournalRow2`, `ValleyJournalRow3`, `ValleyJournalRow4`, `ValleyJournalRow5`, `ValleyJournalRow6`, `ValleyJournalRow7`, `ValleyJournalRow8`, `ValleyJournalRow9`, `ValleyJournalRow10`, `ValleyJournalRow11`, `AIUnlimitedLocal`, `WizardUnlimitedLocal`, `AICredential`, `AIKeySave`, `AIKeyRemove`, `AITailnetHttp`, `DebugMcpToggle`, `DebugMcpPair`, `StartAIWorld`, `WizardCancel`, `WizardBack`, `WizardNext`, `WizardFinish`, `WizardScenario`, `WizardMapPreset`, `WizardMapSize`, `WizardMapSeed`, `WizardMapReroll`, `WizardVillageSpecies0`, `WizardVillageSpecies1`, `WizardVillageSpecies2`, `WizardVillagePopulation0`, `WizardVillagePopulation1`, `WizardVillagePopulation2`, `WizardAlias`, `WizardAddress`, `WizardRequiresKey`, `WizardTailnet`, `WizardLlama`, `WizardKey`, `WizardProbe`, `WizardCatalog`, `WizardModel`, `WizardSaveProfile`, `WizardRole0`, `WizardRole1`, `WizardRole2`, `WizardRole3`, `WizardRole4`, `WizardRole5`, `WizardBudget`, `SettingsStartWizard`, `SettingsCancelAction`, `SettingsConfirmAction`

`ControlWindowToggle`／`ControlWindowDock` 與三個 `ControlWindowControls`／`ControlWindowJournal`／`ControlWindowChronicle` 安全導覽只操作本程式內既有 UI；不支援獨立原生窗時不允許開啟；副窗被主窗設定或人工確認封鎖時不能以 MCP 繞過。MCP 截圖仍只擷取主遊戲 viewport。`HudCollapse`／`HudExpand` 與 `ValleyJournalMapToggle` 僅切換介面、不前進遊戲或呼叫模型。分隔線由人員拖曳；MCP 不合成任意滑鼠輸入。`AIWorkspaceConnection`／`AIWorkspaceAssignment`／`AIWorkspaceLearning`／`AIWorkspaceStatus` 在 AI 設定頁切換既有 controls，先選正確分頁才能操作。`ObservationTabJournal`／`ObservationTabChronicle`／`ObservationTabAI`／`ObservationAIClose` 僅操作右側頁面；主確認及設定彈窗開啟時拒絕；`ObservationAITranscript` 僅為現有只讀監控台入口。`WorkspacePreset` 可選平衡／地圖優先／觀察優先，並保存介面偏好；自訂寬度只能由分隔線拖曳。上述嚮導、設定中心及手札明細位置皆為人員限定；手札明細位置會隨最新紀錄或篩選變動，僅供人工操作。

PROTECTED 僅能在遊戲內手動操作。3D／2D 地圖互動以 map 工具及 Pan、Zoom、Rotate、FullMap、FitDetail 對應，不合成滑鼠事件；右鍵角色生成也用 map spawn。物件操作保持原有遊戲規則。系統視窗、剪貼簿內容、憑證與未審閱擴充不屬於遊戲查修控制。


---

<a name="debug-mcp-plan"></a>

## P07-T08：本機查修 MCP（使用者已同意）
遊戲內以原有控制項與核心操作為單一實作來源。只有使用者在設定啟用後才監聽 localhost，每次啟用重新配對，關閉即撤銷。MCP stdio 不讀遊戲存檔路徑或金鑰。先驗證拒絕，後驗證讀取、選項變更、地圖、時間、存檔、模型狀態與實際遊戲截圖。
有副作用的覆寫、重設、載入及可能觸發外部模型的操作須在遊戲手動同意，綁定操作／當時的輸入。診斷只輸出授權的結構化欄位與目前遊戲畫面。原有主分支、文明實驗分支皆不變。
交付：遊戲原生介面、零第三方相依 Python stdio 入口、對照表、Windows / Linux 測試及打包。

### 多 AI 對話監控（P07-T20）

主窗地圖工具列「AI 對話」可開啟獨立原生視窗（可移至其他螢幕、調整大小；不支援原生窗時入口停用）。左側以角色、模型／連線、狀態與時間排序篩選實際決策回合；右側顯示原生 runtime 的模型請求遊戲觀察（發送嘗試不保證遠端接收）、可展開遊戲 System Prompt、公開且符合遊戲提案格式的模型回覆、延遲、可取得的 token、決策結果。離線規則不是模型回覆，等待不代表已完成或已採納；暫停時需等下一次模擬 Tick 才處理收到的結果。預檢未通過的請求只呈現角色與安全狀態，不顯示未驗證模型、連線或提示資料；已排入動作若後續失去追蹤將明示「結果追蹤已結束」，而非誤稱取消。未通過公開提案格式的任意文字以 withheld 提示，不呈現隱藏推理、API Key、HTTP headers、endpoint 或額外 provider error body；狀態及錯誤只有白名單類別。過長觀察只顯示前段並註明截斷。

監控台不觸發推理、不增加請求、不改世界與排程。未變更 revision 時不重複序列化；關閉時清除介面文字、清單、篩選副本並停止監控 UI 刷新；原生暫存最多 32 筆並受 512 KiB 序列化上限限制，世界重設清除、舊回覆不跨世界。不存檔、不輸出對話日誌，不提供匯出。只有 `AITranscriptToggle`／`AITranscriptClose`／`ObservationAITranscript` 安全導覽可由已配對 MCP 使用；篩選、選擇與內容不在 registry，不提供 transcript 工具，監控視窗開啟期間 MCP 截圖拒絕，主窗確認時亦禁止操作。此設計並不保證程序記憶鑑識級清除。

### P07-T33：缺糧接收村的獨立決策

原收成村維持糧約 schema；另一村只有原生危機條件成立才發一次該季危機請求（同一既有模型額度及物理併發上限；重試仍遵循既有規則），schema 只允許 `{"action":"crisis","choice":"abstain"}`、`{"action":"crisis","choice":"raid"}` 或同等的 `{"action":"wait"}`。無目標、數量及其他能力；原生記錄綁定本輪接收村，拒絕同季重複及跨季提案。接受只是登記；普通捐糧之後才有實際危機結果。未啟用外部模型的村落按嚴格離線條件決策，外部模型不因逾時／錯誤觸發離線爭糧。

T32 自我適配只評估和平糧約，排除危機、未結算危機及互信冷卻輪。機制版本 2 使用獨立 `.learning-v2.sqlite`，舊 `.learning.sqlite` 原檔保留且不自動套用，不阻止新版本學習。新學習仍需明確啟用，候選不含危機能力。遊戲 native v17 可讀取舊 v16 世界。

### P07-T34：文明糧食爭端

文明部落原生觀察新增 typed `food_dispute`（eligible、reason、食物缺口、實際餓且無攜糧居民、候選鄰村、最大移轉估計），可選 `{"action":"civilization","choice":"food_dispute"}`。選項只在文明 Tribe scope，模型不得傳任意目標及數量；scheduler 由原始觀察綁定原生候選，套用時再次驗證候選、冷卻、物資及權限。接受的結果是 `dispute_recorded`（**已登記，未結算**）；只有實際原生接觸、完整證據及期末條件成立才有抽象資源移轉。正常模型額度與排程不變，未增加任何新推論。配置外部代理（包括 paused、quota exhausted）不會因等待或錯誤自動觸發新爭端；離線主權信仰的嚴重匱乏村落才有原生選擇。其他文明行動及 T33/T32 保持原規則。遊戲 v18 native 存檔讀取舊 v16/v17。


P07-T35：區域隨機生態會影響雙谷生存重播評分，因此適配機制版本升為 3，使用獨立 `.learning-v3.sqlite`；既有 `.learning.sqlite`、`.learning-v2.sqlite` 保留且不自動套用。只以 v19 世界重新取得證據，仍限定和平糧約。

P07-T38：獨立動物與狩獵影響生存證據，學習機制升至 4，使用獨立 `.learning-v4.sqlite`；舊 v1～v3 sidecar 保留、不自動套用。無額外模型請求。啟用生態時既有模型 observation 加入 `wildlife:{nearby_land,nearby_fish}`，只計算自身／村落中心曼哈頓 9 格，沒有全圖量、動物 ID、座標或預估已取得糧食；模型仍不能自行提出 hunt 等新指令。其他經濟新鮮度檢查與預算不變。

### P07-T43：進階設定的模型清單

與開局嚮導共享既有 native 單一 catalog worker；使用者明確按搜尋後才呼叫指定 OpenAI 相容服務的 `GET /v1/models`，填入合法端點和連線 ID，依據原授權及 Tailscale 驗證規則。無 inference POST、無遊戲資料、無憑證庫讀取；需要金鑰須明確提供草稿。請求中改變來源、授權或模態／離開頁面丟棄結果；下拉填回名稱後仍需明確儲存，手填保留。新增 `AIModelProbe`、`AIModelCatalog` 為人工限定。

### P07-T44：開局與事件導覽安全邊界

快速情境全部離線並進正式確認，既有連線必須使用者選擇後才指派；批次只改草稿，無新增推論或憑證存取。`WizardQuickStart`、`WizardExistingProfile`、`WizardReuseProfile`、`WizardBatchScope`、`WizardBatchProfile`、`WizardBatchApply`、存檔繼續及最新讀取、事件定位與返回（共 63 新人工限定 ID）均保守列為 human_only；舊 MCP 能力與確認不變。AI 狀態資料僅使用原生公開指派識別與報告，不因 requests>0 推論成功、不顯示私密憑證。

### P07-T45 效能預設與模型請求

`AIPerformancePreset` 為人工限定。本機設定索引 0/1/2（Low/Balanced/High），`ai_status_json.performance` 只呈現預設、原生保留工作數、上限 1/2/4、學習共享預約、是否排空、建議 Context/間隔、實際輸出 token 上限 96/128/128 及 timer budget 8/16/32 ms。不會修改既有 provider URL、憑證、模型、費用額度及權限，不接遠端服務配置 API。低配僅在真實重大事件自動判斷，手動已授權請求及原本 retry 仍可用；設定本身不 dispatch。Balanced/High 的明確配置 period 不被覆寫。歷史裁切只影響送出資訊量，原生 Observation、世界狀態與 proposal 白名單維持。系統與使用者既有的離線回退及對外部指派部落的敵對行動保護仍生效。


### 真人式角色對話模式（P07-T48）

在上帝模式「設定 → AI 模型」開啟「真人式角色對話（本次工作階段）」，再開啟主畫面「AI 對話」獨立視窗。三欄顯示所選對話、發言、當時觀察、公開意圖、白名單提案與實際處理狀態；可搜尋、分來源、暫停自動捲動，並切回原始決策紀錄。窄窗改為可切換三分頁。原生名稱與模型來源明確區分；未執行、已登記未結算、拒絕與實際執行不混用。相關事件只表示實際世界觀察，不保證由該發言造成。

- 新啟動預設關閉，要由使用者開啟；不新增或自動指派模型、不授予不限次數，不寫入世界存檔。啟用後原生角色依真實鄰近、飢餓、精力及庫存產生低成本雙人對話；原生遊戲規則不受發言改變。切換世界清除對話，停用清空此工作階段的對話。
- 已指派模型於既有決策請求回合才可發言，不新增推論工作。模型可傳回既有 action 並附可選的 `speech_intent` 與公開 `speech`（兩欄一起提供、最多 80 字／240 bytes）；合法 action 仍由原 scheduler 與 engine 驗證。模型能選擇等待對方下一次決策，或立即作出合規行動。不是每個 Tick 都呼叫模型，也沒有強制等待世界停住。
- 只讓下一位角色取得同一組參與者的結構化意圖及當時確切世界數據，不將原始模型話語重新傳向另一服務；模型的公開發言可在監控台看見，不是私有推理。近期對方模型發言優先；低配／平衡／高效能最多 1／2／4 歷史意圖，原實體工作者上限、額度、逾時、重試及輸出上限不變。學習評估中的代理保持原本獨立流程，避免改變比較條件。裸 action 仍合法且標示沒有發言。
- `AIDialogueMode` 人工限定；MCP 無法直接讀取對話內容、切換模式或控制副窗內對話。取消、世界更換、在途無效票據及停用後重新啟用不會補回舊發言。會話最多 24 組，每組 16 發言及 8 相關事件；未載入外部持久儲存。關閉視窗不影響模擬。

`AIEnvSource`、`WizardEnvSource` 為人工限定；僅預填草稿，不變更原生連線、權限或模型分配。

### 雙層非同步 AI 與外交會議（P07-T48-R02／P07-T50）

- 世界維持固定 Tick；外部模型慢或不可用時原生居民繼續運作。全域 1／2／4 個實體 worker 上限仍有效，同服務的不同 alias 共用保守 1 槽，經使用者在「AI 設定 → 連線」對已儲存的可信 llama.cpp 連線明確按「讀取服務容量」才唯讀查詢 /slots。未查詢、不支援、逾時或無效回應皆不表示已離線；保守 1 槽。探測不發送推論、金鑰或遊戲資訊，不修改服務。服務槽位數只是目前確認的容量，不保證即時其他應用未佔用。
- 在途模型回覆、實際模型錯誤、過期及本地規則分開。監控台列真正回覆及處理 Tick／觀察年齡，不能用請求數當成功。合規長期策略在有限真實時鐘內按目前條件再驗證；即時／指定外交對象／雙谷輪次保持短期時效，普通定向對象在原生執行時必須仍是同一候選，不改選第三方。讀取監控不發送請求。
- 啟用上帝模式的真人式角色對話後，文明世界中已明確指派外部模型的兩個部落可發起會議：AI 設定 → 代理配置，選目前部落及實際另一部落，再按「發起會議」。真實交易或外交關係變動亦可能觸發兩個已授權部落的會議。先等待既有普通決策與原生結算，才開始；雙方輪流透過最多六輪公開意圖溝通，模型等待不阻塞世界。紀錄在 AI 對話監控台；會議狀態包含排隊、邀請、討論、提案待確認、延期、拒絕、決裂、原生確認／拒絕、逾期與取消。只有雙方明確接受同一版本，且核心實際驗證執行才改變關係。第一版協議支援結盟／和約；不因逾時、拒絕或決裂自動宣戰、轉移糧食或捏造對方答覆。普通原生外交與原有遊戲規則保留。
- 會議發言及等待工作只存本次世界工作階段；重置、讀檔、角色重指派及授權撤銷時不恢復未結算內容，實際已成立的外交結果仍由世界既有存檔保存。新增 `AICapacityProbe`、`AIMeetingPeer`、`AIMeetingStart`、`AIMeetingLimit` 為 human_only，MCP 不取得開會、探測或讀取對話的能力。

### P07-T52 — 可調式思考強度與行動可用性
- 進階 AI 設定 → 思考強度。預設自動；快速 128 tokens/12s/0.0/歷史2（一般居民）、平衡 256/20s/0.0/歷史4（一般部落）、深度 512/45s/0.1/歷史8（長期或會議）。可編輯每組請求輸出上限、溫度、逾時、歷史、思考與推理額度，獨立還原預設。深度期望推理額度256且保留至少128給公開 JSON；未確認相容服務不要求思考。不等同保證遠端精確內部推理上限。
- 模型及代理可在當前工作階段覆寫，全域偏好重啟仍保留；模型能力證據及代理覆寫不跨重啟或身分變更繼承。手動測試推論須確認，會用一次請求、占服務與全域工作槽，不改世界；只有經實際測試收到分離推理與合法公開回覆才標已觀察。未知/標準服務不自動傳特殊推理參數。模型回報輸出超過請求上限時拒絕提案，仍如實記錄用量。
- native 先核對當時合法行動（居民照顧須有食物、交易需實際合格對象；雙谷/外交會議保留專屬語意），無合法動作時不發送、不計次；合法候選仍於完成時重新驗證時間及原生資料/確切對象。監控台區分過期、逾時、當下不可用、引擎拒絕、要求/觀察到思考、請求輸出上限與實際用量。已啟用的雙谷策略學習固定非思考、128 tokens、12s、歷史4，同樣 mask 與隔離重播；v5 學習資料不混用舊版。所有新控制仍為 human-only。

### AI 自動遊戲節奏（P07-T53）
有效外部票據才影響遊戲速度：原生已派發、確切 worker 仍在執行、身分與目標仍有效且未過期限。等待容量、完成但待 Tick 結算、撤銷、學習、手動模型能力測試均不降速。普通有效票據為 0.5×；重大事件、經原生授權且至少一項長效策略行動仍可採用、或當前精確綁定有效會議為 0.25×。預設自動，無有效請求則 1×；回升至少持續兩秒的安靜期。手動倍率可獨立覆寫；速度不修改模型額度、輸出上限、worker 槽數、決策時效及世界 Tick 規則。短期 100 Tick 在新版 1×、0.5×、0.25× 的理論牆鐘時間分別約 40、80、160 秒；模型仍必須滿足既有牆鐘期限及原生提案資格。沒有額外模型請求。


### P07-T48-R03 日常多輪對話與分類
- 原生居民對話是根據真實當前情境的公開情境演繹，非外部模型回覆、非已完成行動。閒聊、缺糧、休息、工作話題按實際狀態與前句延續；3–8 句目標、每 2–4 Tick 一句，緊急需求、死亡、離開範圍、戰鬥、真實模型發言或容量不合時中止。使用者觀察不影響遊戲規則與結果。
- 一次最多一個原生居民對話，既有 24 組、每組 16 句上限保留；原生新組不能淘汰已含模型發言的組，等待結算的真實模型紀錄受保護。未完成對話僅限當前世界工作階段，不寫入長期存檔。模型 prompt 依前文公開語意、角色及現況回答，原有白名單、80 字元、配額與請求數保留。
- AI 對話監控台新增「全部／居民／外交會議」。與來源、搜尋交集；普通部落交流獨立於正式會議，僅見於全部。會議零發言但仍在排程時仍顯示真實狀態（原生來源篩選例外）。原始紀錄及 MCP 既有權限不變。


新版速度（P07-T53-R02）：畫面 1× 表示目標 2.5 Tick/s；MCP `Speed` 保留舊的數值 ID 0/1/2/3/4/5/6（顯示 4/8/16/32/1/2×/Auto），新 ID 7/8 為 0.25/0.5×。可從 choices 查 ID 與新名稱，不以畫面排序索引送出。`state.speed` 保留舊物理倍率（相對 10 Tick/s），`displayed_speed` 是新版 UI 倍率，`target_ticks_per_second` 停止／編輯／教學時為 0。加速風險仍按物理速度與 Auto 回升上限確認。

### 外交會議回覆及有限補問（P07-T50-R02）

會議的 `action: wait` 只是傳輸載體，不代表延期；必須選明確合法 `meeting_intent`，提案與允許項目相符。模型收到雙方事實、關係、先前公開發言與當前提案，依階段邀請、討論、提案、接受、拒絕或有原因地延期。已通過 provider 驗證的無效遊戲 JSON 最多由同方下一次正常授權派發補問一次；同場最多十二次派發及 180 秒，provider 無效/截斷/超預算、未回覆及逾時不補問。監控台區別與會者延期、無效會議回覆、模型回覆不符合規格、模型未回覆、回覆逾時、會議期限及派發上限。保留精確雙方同意、原生驗證與持續離線模擬。

### 真人式外交議程與會議上限（P07-T50-R03）

上帝模式、啟用角色對話後，AI 模型的部落配置／外交會議區有「每場會議最多模型派發」選擇 12/24/36/48（3/6/9/12 分鐘），預設24。設定只適用未來手動及自動發起的會議，排隊中的既有選擇固定，不改每次推論逾時、既有額度或容量；選項本身不連線。`AIMeetingLimit` 為 human-only。邀請後雙方各自進行有效討論，才可提出合法協議；釐清保留同一提案，對方明確接受、提案方明確確認，才由原生結算。反覆相同討論有限補問，仍無進展結束，監控台顯示原因。

### 新生態與學習資料相容（P07-T35-R02）

自然食源升級後學習機制為 v6，使用獨立 `.learning-v6.sqlite`；v5 及更舊 sidecar 不刪除、不覆寫，也不自動套用其先前學習策略，避免跨機制使用舊證據。世界舊存檔仍可讀並保持原生態。若要重新學習，仍需明確啟用、指定模型與既有額度；新環境正常離線模擬不需要模型。

### .env 真人對話與學習預設（P07-T49-R03）

- `GENESIS_AI_DIALOGUE_MODE=true`：啟動預設開，false 關閉，遊戲內切換本次有效。
- `GENESIS_AI_LEARNING_MODE=false`：啟動預設不自動學習，明確 true 才於後續人員手動指派合資格的雙谷 keyless unlimited llama.cpp 議會代理時啟用。學習中的角色沿用固定學習決策，與該角色的外交/真人對話隔離；其他角色不受影響。手動關閉或 rollback 當世界不因重新指派復活。
- `GENESIS_AI_LEARNING_LIMIT=12`：每 session 額外學習嘗試預設12，可設24或48；已用及預留、使用資格、worker 容量和原先路由驗證不放寬。
- 三個都是全域非秘密偏好，不能以 `_2` 之類後綴指定模型，也不屬於模型的身份或不限次數授權。沒有配置檔或未設定時使用缺省；非法配置整份拒絕，對話與自動學習安全關閉。沒有模型來源可只寫全域三鍵。真實 `.env` 不進 Git，不讀取憑證、啟動時不推論；需重開遊戲才套用新文字設定。 當自動學習已明確開啟，MCP 不得透過既有 AIAssign/StartValley 間接啟用合資格不限次數雙谷模型，須由人員直接操作；一般有限或已手動抑制的配置沿原同意流程。

### 外交預檢及必需公開發言（P07-T50-R04）

Meeting scope 的所有 `invite/discuss/propose/accept/decline/defer/end` 均需提供有效 1–80 字 `speech`，仍需與 host allowed_intents/allowed_proposals 精確相符。遺漏或非法發言不代表有效意圖，僅保留原本一次有界補問。Native `BilateralReadiness` 查核雙方最近文明決策、關係冷卻、角色及關係合法性；CoolingDown 不是拒絕，會議暫不派發直到原生實際 Tick 達標，無新增 worker/attempt。原牆鐘期限及授權專用票據不放寬；雙方同一 token 明確確認後原生最後再驗證，不強制同意或宣戰。

### 居民雙向對話（P07-T48-R04）
角色的公開對話與一般生存行動分開調度。模型角色開口後，預期回覆者固定為同一個角色；對方已指派外部模型時，使用下一次既有合法排程，不額外請求；原生角色則按自己的實際處境回覆，標明原生來源。同一發言者等待時仍可執行一般行動，但不能再搶先發言。離開、危急、失效或逾期會結束會話，不假造未收到的模型回覆；既有正式外交議程、學習及合法行動規則保留。
公開意圖「爭執」、「拒絕／分歧」、「求助」、「交易意圖」不是行動已成功；戰鬥必須有精確居民配對的原生傷害事件才可標示已觀察。

### 議題驅動外交與真實貿易（P07-T50-R05）
- 會議先以原生關係和真實互補庫存選定議題：和平、貿易、結盟或交流。模型收到雙方人口、飢餓人數、四項資源庫存、容量、聚落、領袖性格與目標（有記錄才提供）、信仰、正當性、士氣、當前關係及最近公開紀錄。
- 開場後雙方各談一次實際需求，必須選擇當下合法條款或拒絕／延期／結束。提案後最多一次雙向釐清，貿易最多三份不同提案，反提案重新綁定主機 token；不因先前同意就默認接受新條款。無可行交易、外部情勢改變或重複無進展時如實結束。
- 貿易只從主機精確候選選取，例如 trade:wood:10:food:5 表示提案者提供 10 木材、收取 5 糧食；數量由原生庫存和既有 check_trade 產生、候選至多八項，沒有任意模型金額或目標。只有對方與提案者對同一條款各自明確同意後，核心才重新核對當前庫存、容量、關係、接觸、存活與 cooldown，原子交換並記錄實際 EconomyEvent::Traded。冷卻不佔推論槽或額度，世界繼續運作。
- 發言可以自然、感性或有分歧；結算只依結構化可用行動，絕不把自由文字當成同意或已發生交易。

### 外交先討論、後結算（P07-T50-R06）
- 模型或原生提出結盟、和平、決裂或開戰，監控台顯示「外交意向已登記（未結算）」；對話頁顯示真正的議題、雙方原因和發言，不把一般聊天當成決策。原生 fallback 每 3 Tick 推進，是否接受取決於實際關係、物資、壓力與角色，而非固定同意。
- 兩方都有合格模型授權才由既有 meeting worker 處理；結盟、和平須雙方同意同份提案。開戰或決裂須有發起理由、對方回覆／明確拒絕接觸、發起方再次確認及原生驗證，不是等待逾期即開戰。冷卻未到不佔 worker。原生唯一結算後，才顯示實際關係變更；已成立的合法敵對行動及人工明確操作保留。現況、關係、授權失效時終止，未結算議程不會從存檔復活。

### 居民真人式對話與一般行動（P07-T48-R05）
- 當居民真正有指定談話對象且輪到自己說話，模型才需要在合法 `action` 之外回 `speech_intent` 與 1–80 字公開短句。下一位只收到同一次談話中對方最近已公開、已驗證的話，才能對問題具體回答，並可拒絕、不同意或先忙自己的事。一般守衛、尋食、休息等不必為了顯示訊息而變成談話。
- 若模型僅回合法行動，行動仍走原生規則、監控台標「缺少公開發言」；不自動追加推論，不虛構或列出空白居民對話。若對話已有真實發言，保留原句並顯示結束原因。非法發言同樣獨立標示；原始監控台不顯示私有推理、對方公開句或機密資料。這些規則不保證任一模型一定能自然發言，需真實模型驗收。

### 外交角色與逐階段提示（P07-T50-R07）
- 每次模型只處理當前會議階段：邀請、答覆、實際需求、可行提案、釐清、確認或結束。顯示雙方真實角色、庫存及最新公開發言；沒有合法條款時可結束，不強迫提出提案。即使模型重複開場也不會當成已同意。
- 同一泛用發言跨階段無效，最多沿用既有一次修正，保留實際重複原因；不同角色對同一精確條款的短確認及真實拒絕不會被誤判為重複。原生同意、資源、關係與授權結算保護不變。合成案例通過，實際模型的自然語氣仍須實機確認。
