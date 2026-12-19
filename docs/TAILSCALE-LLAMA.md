# Windows 透過 Tailscale 連線到 llama.cpp

GenesisMap 預設離線、使用本機規則。在 Windows 預覽，若你的無金鑰 llama.cpp 伺服器只能由同一個 Tailnet 存取，可明確允許該條模型連線走 Tailscale HTTP，而不用自己先開 SSH。普通區域網路、其他 VPN、公開 HTTP、主機名稱（含 MagicDNS）、使用者名稱、金鑰、查詢字串及重新導向均不適用這個例外。

## 開始前

- Windows 電腦與模型主機都需登入同一個 Tailnet，且允許這台 Windows 電腦存取模型服務連接埠。Windows PowerShell 執行 `tailscale status`，對照模型主機名稱和 Tailscale IPv4。請勿把 Tailnet 裝置清單張貼出去。
- 模型服務只應接受你在 Tailnet 內授權的裝置。不要為了免金鑰連線而在路由器開啟轉發、公開服務，或取消需要的防火牆限制。若服務原本要求 API Key，保留其驗證，改用 **HTTPS**。
- 用模型伺服器實際提供的模型 ID 或啟動時設定的別名。遊戲不會自動掃描或探測模型主機。

## 遊戲設定

1. 上方切「上帝模式」，開啟左側「更多 → AI」。
2. 在模型連線填別名（例如 `llama-tailnet`）、完整網址（例如 `http://100.100.1.2:8080/v1/chat/completions`，替換成你在 Tailscale 看到的實際位址與連接埠）、模型 ID。
3. 勾「允許 Tailscale HTTP（此連線）」。遊戲會停用「此連線需要 API Key」和金鑰欄。按「儲存連線（僅本次工作階段）」，再依 [AI 操作](P05-AI.md) 指派部落或重要人物並讓時間前進。儲存設定不等於模型已成功回覆；請看 AI 提案的實際狀態。
4. 連線與此同意只保留在本次執行。重新啟動要重新設定；在表單變更網址等資料時也要重新確認。

## 安全邊界及疑難排解

Windows 必須實際選到已啟用的 Tailscale 通道；僅符合 `100.64.0.0/10` 的 IP 並不足以允許連線。程式儲存設定時只查 Windows 本機路由，不傳資料。真的要送出模型請求時，會再次確認 Windows 選出的路由、已啟用且符合官方 Tailscale Tunnel 身分的介面、來源 IPv4 和具體的節點網段路由（不接受 exit node 單純提供的預設路由）。之後將一條 TCP 連線綁定到該介面與來源位址，連上後再次核對來源、目的及目前路由，全部符合才送模型請求。沒有代理、重新導向、API Key 或驗證標頭，也沒有平行嘗試其他網路。模型只看到既有的結構化遊戲觀察；它的提案仍需通過原生白名單和遊戲規則。

- 顯示無法驗證 Tailscale 通道：檢查 Windows Tailscale 已連線、IP 正確、路由確實經過 Tailscale；不要改用其他 HTTP 主機。使用者空間代理模式或無法驗證成官方 Windows 介面的自訂安裝亦會拒絕。
- 已有有效路由但逾時：檢查模型伺服器正在運作、連接埠正確、Tailnet 權限與主機防火牆。Windows 的路由檢查不證明伺服器接受連線或模型 ID 正確。
- macOS、Linux 或目前沒有可驗證 Windows 通道：改用有 API Key 的 HTTPS 端點，或先自行建立 SSH 本機轉送，再在既有設定使用 `http://127.0.0.1:<本機轉送埠>/v1/chat/completions`。不會靜默降級成直接 HTTP。
- 對已授權的模型主機，Tailscale 保護 Tailnet 傳輸；HTTP 本身沒有 TLS，也不驗證模型服務身分。不要用此模式傳 API Key；需要 HTTP 層的金鑰或服務身分驗證時選 HTTPS。

參考：[Tailscale IPv4 位址與範圍](https://tailscale.com/docs/concepts/tailscale-ip-addresses)、[CGNAT 路由衝突](https://tailscale.com/docs/reference/troubleshooting/network-configuration/cgnat-conflicts)、[Tailscale CLI](https://tailscale.com/docs/reference/tailscale-cli)、[Windows IP socket 選項](https://learn.microsoft.com/en-us/windows/win32/winsock/ipproto-ip-socket-options)。
