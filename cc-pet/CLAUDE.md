# cc 桌寵（橘髮 cc × Claude Code 額度）實作指南

這份是 cc 依照 Codex 寫的〈GPT 娘桌寵與額度掛件的實作指南〉改出來的 Claude Code 版本。
架構沿用那份指南，範圍縮小成「第一版能用就好」，角色換成橘髮 cc，額度只接 Claude Code。

## ★ 目前進度（先看這段）

程式已由雲端的 cc 寫好（第 2 節列的檔案都在，另外多了 `lib.ps1` 共用函式、`install.cmd` / `uninstall.cmd` 雙擊用）。
**但雲端沒有 Windows，所以 test.ps1 和桌面效果都還沒實際跑過。** 你在使用者電腦上要做的是第 5 節的驗收：

1. 先跑 `powershell -NoProfile -ExecutionPolicy Bypass -File test.ps1`，有失敗就直接修程式再跑，全過才往下。
2. 再一項一項帶使用者做第 5 節「需要使用者在桌面親眼確認」。

實作時的取捨（跟上面表格略有不同處）：
- 使用者要求：快照不再因超過 30 分鐘變 unknown，一律用最後一次的數字（卡片註明幾分鐘前）。即時額度只能靠狀態列，不讀憑證、不打未公開網址。
- 狀態優先順序：沒資料 → unknown ＞ 用完了（limited）＞ 對話太長（long-chat）＞ 5 小時三段。
  「用完了」排在「對話太長」前面，因為 `edge-values.json`（ctx 72%、5h 100%）要求是 limited。
- 沒有 5 小時窗口（或已過重置時間）時，三段表情改看 7 天用量；兩個都沒有才是 unknown。
- 桌寵每 5 秒看一次快照（比 30 秒快）；啟動先顯示打招呼 3 秒再讀資料。
- 原本的狀態列命令：有 Git Bash 用 `bash -c` 執行，沒有就用 `cmd /c`；5 秒逾時或失敗就改輸出 cc 自己那行。
- `.ps1` 檔都存成 UTF-8 含 BOM（PowerShell 5.1 才不會把中文讀成亂碼），`.cmd` 用 CRLF 換行。修改時請保持。
- 自動說話：每 5 秒從 `talk.txt` 隨機挑一句（目前狀態的句子＋[general]），泡泡字 20 號；右鍵「自動說話」可關。戳她後 10 秒內不插嘴。
- 說話時約 35% 機率換一張隨機貼圖 4 秒；talk.txt 另有 [morning]/[noon]/[evening]/[late] 時段台詞。
- 開機自動出現：右鍵選單打勾 → 在 Windows「啟動」資料夾建立「cc 桌寵.lnk」；uninstall 會一起刪。
- 測試會把 `CC_PET_HOME` 環境變數指到暫存資料夾，不會動到真正的 `%USERPROFILE%\.cc-pet`。

## 0. 先讀這段：使用者是誰、你要怎麼跟他講話

- 使用者是**程式初學者**，看不懂程式碼。全程用**繁體中文**。
- 一次只給**一個步驟**，講清楚要點哪裡、會看到什麼，然後請他截圖給你確認再往下。
- 不要叫他自己改程式。需要改的都由你改；他只負責按 Enter、點按鈕、截圖。
- 每次改動 `~/.claude/settings.json` 之前，先備份成 `settings.json.bak-日期時間`，並告訴他備份在哪。
- 完成時列出：實際執行過的命令和結果、哪些已驗證、哪些還要他在桌面上親眼確認。不要把沒驗證的事說成已完成。

## 1. 要做出什麼（第一版範圍）

一個 Windows 桌面上的透明小視窗，裡面是橘髮 cc，會依 Claude Code 額度換表情：

| 狀態 | 條件 | 圖檔 | 泡泡台詞（可微調，語氣傲嬌但溫柔） |
| --- | --- | --- | --- |
| 打招呼 | 剛啟動、尚未讀到快照 | assets/idle.png | 哼，我來上班了。 |
| 額度充足 | 5 小時用量 < 50% | assets/happy.png | 額度還很多，盡量用沒關係… |
| 認真中 | 50% ≤ 5 小時用量 < 80% | assets/working.png | 用一半了喔，我在看著。 |
| 快不夠了 | 80% ≤ 5 小時用量 < 95% | assets/worried.png | 快用完了啦！省著點… |
| 用完了 | 5 小時用量 ≥ 95%，或 7 天用量 ≥ 95% | assets/limited.png | 沒額度了…等重置再叫我。 |
| 對話太長 | 最新工作階段的 context_window.used_percentage ≥ 70%（優先於上面四種） | assets/long-chat.png | 這串太長了，開新視窗比較省額度。 |
| 不知道 | 沒有快照、快照超過 30 分鐘、或沒有 rate_limits | assets/unknown.png | 我還沒拿到額度資料耶？ |
| 被戳 | 單擊角色後 3 秒 | assets/poked.png | 幹、幹嘛戳我！ |

單擊角色：顯示泡泡卡，內容為
- 5 小時：已用 xx%（剩 yy%），重置於 HH:mm
- 7 天：已用 xx%（剩 yy%），重置於 M/d HH:mm
- 對話長度：xx%（來自哪個工作階段名稱）
- 資料時間：幾分鐘前採樣
時間一律用系統時區（使用者在台灣，Asia/Taipei）。缺的欄位顯示「未提供」，不要顯示 0%。

右鍵選單：重新讀取、置頂開／關、縮放（小 / 中 / 大）、結束。

**第一版不做**：跟隨終端機視窗、開機自動啟動、Codex 額度路線、動畫。全部做完並驗收後，使用者想要再加，再另外做第二版（見第 6 節）。

## 2. 技術選擇（不要另外安裝東西）

- 只用 Windows 內建的 **Windows PowerShell 5.1 + WPF/XAML**。不要 Node.js、不要 jq、不要 Python，不要 npm／pip 安裝任何套件。
- 專案資料夾就是這份 CLAUDE.md 所在的資料夾，所有程式放在這裡。
- 快照與設定放在 `%USERPROFILE%\.cc-pet\`（`snapshots\`、`settings.json`、`log.txt`）。
- 全程只碰本機檔案：**不連網、不讀登入憑證、不呼叫任何未公開的用量網址、不自動更新**。

預期檔案：

```
cc-pet/
├─ CLAUDE.md
├─ assets/        （8 張 cc 貼圖，已附）
├─ fixtures/      （測試用假資料，已附 5 份）
├─ statusline.ps1 （Claude Code 狀態列呼叫：寫快照，並輸出一行狀態列文字）
├─ pet.ps1        （桌寵本體）
├─ start-pet.cmd  （雙擊啟動，不跳黑視窗）
├─ stop-pet.cmd   （結束桌寵）
├─ install.ps1    （備份並修改 ~/.claude/settings.json 的 statusLine）
├─ uninstall.ps1  （還原 statusLine、刪除 %USERPROFILE%\.cc-pet）
├─ test.ps1       （用 fixtures 跑自動測試）
├─ lib.ps1        （共用函式：快照、狀態判斷、泡泡卡文字）
└─ install.cmd ／ uninstall.cmd（雙擊執行安裝／移除）
```

## 3. 額度怎麼來：Claude Code 官方狀態列

官方文件：https://code.claude.com/docs/en/statusline

已確認的事實（寫程式時照這些處理）：
- 狀態列命令會從 stdin 收到 JSON。`rate_limits.five_hour` / `rate_limits.seven_day` 各有 `used_percentage`（0–100）與 `resets_at`（Unix 秒）。
- `rate_limits` **只有 Pro／Max 訂閱者才有**，而且要等該工作階段第一個 API 回應之後才出現；每個窗口都可能單獨缺少，過了 `resets_at` 會被拿掉。
- 也有 `context_window.used_percentage`（可能是 null）、`session_id`、`session_name`（可能缺）。
- 狀態列在工作階段開始、每次收到新回覆、/compact 等事件時執行，300ms 去抖動。設定 `refreshInterval` 可以額外定時執行。
- Windows 上狀態列命令會透過 Git Bash（若有安裝）或 PowerShell 執行。**command 裡的路徑一律用正斜線**，例如：
  `powershell -NoProfile -ExecutionPolicy Bypass -File C:/Users/<使用者>/.../cc-pet/statusline.ps1`
- 腳本必須以 exit code 0 結束並印出文字，否則狀態列會空白。

### statusline.ps1 要做的事
1. 讀完整的 stdin JSON（UTF-8）。
2. **如果使用者原本就有 statusLine**：install.ps1 要把原命令記在 `%USERPROFILE%\.cc-pet\settings.json` 的 `chainCommand`。statusline.ps1 把同一份 stdin 交給原命令，原樣輸出它的結果；原命令失敗時才輸出自己的一行。沒有原命令時，輸出一行簡短文字，例如 `🍊 5h 23% · 7d 41% · ctx 8%`。
3. 只把必要欄位寫成快照：`provider`（"claude-code"）、`observedAt`（ISO 8601，含時區）、`sessionId`、`sessionName`、`windows`（陣列，每個 `{label:"5 小時"|"7 天", usedPercent, remainingPercent, resetsAt}`，resetsAt 保留 Unix 秒）、`contextPercent`。**不要存原始 stdin，也不要存 transcript_path、cwd 這類路徑**。
4. 用同資料夾暫存檔 + 改名的方式原子寫入 `snapshots\<session_id>.json`。
5. 使用率要是 0–100 的有限數字才收；不合法就當缺少。remainingPercent = 100 − usedPercent。
6. 任何錯誤都吞掉並記到 log.txt（限制大小，例如超過 200 KB 就截半），狀態列照常輸出。
7. 要快：整支腳本應在 1 秒內結束。

### 多個工作階段
與原指南不同處（cc 的調整）：5 小時／7 天額度是**整個帳號共用**的，所以桌寵直接取 **observedAt 最新的那份快照**的額度即可，不用讓初學者選工作階段。對話長度（contextPercent）是單一工作階段的，就顯示最新那份，並在泡泡卡寫出 sessionName（缺就寫 session_id 前 8 碼）。超過 24 小時的快照檔可以刪掉。

## 4. 桌寵視窗（pet.ps1）

1. 在 STA 執行緒開 WPF 視窗：`AllowsTransparency=True`、`WindowStyle=None`、`Background=Transparent`、`ShowInTaskbar=False`、預設 `Topmost=True`、顯示時不搶焦點。
2. 圖片用 `BitmapImage` 載入 assets，預設高度 160 px（小 120／中 160／大 220），保持比例，開 `RenderOptions.BitmapScalingMode=HighQuality`。
3. 左鍵按住拖曳（`DragMove`）。放開後把位置存到 settings.json。啟動時讀回位置，並檢查是否落在任一螢幕工作區內；不在（例如外接螢幕拔掉）就移回主螢幕右下角。要能處理負座標和不同 DPI。
4. 每 30 秒讀一次快照（也可用 FileSystemWatcher 加速），依第 1 節表格換圖與台詞。到達 resetsAt 時改顯示「等待下一次採樣」。
5. 同一使用者只能開一個：用具名 Mutex（例如 `Local\cc-pet`）。重複啟動時直接結束新的那個。
6. start-pet.cmd 用 `powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File pet.ps1` 啟動；stop-pet.cmd 結束對應程序。
7. 例外不能讓視窗閃退：全部記到 log.txt，畫面顯示 unknown 狀態。

## 5. 驗收（照順序做，每項都回報結果）

自動測試（test.ps1，不需要桌面）：
- 把 fixtures 裡每份 JSON 用管線餵給 statusline.ps1，檢查：exit code 0、有輸出一行、快照欄位正確。
  - `normal.json`：兩個窗口都在 → 5h 23.5%、7d 41.2%
  - `missing-week.json`：只有 5 小時 → 7 天為「未提供」
  - `no-rate-limits.json`：沒有 rate_limits → windows 為空，桌寵應顯示 unknown
  - `edge-values.json`：0% 與 100% → 剩餘 100% 與 0%，limited 狀態
  - `invalid.txt`：壞掉的 JSON → 不當掉、狀態列仍輸出、log 有記錄
- 狀態判斷函式（usedPercent、contextPercent、快照年齡 → 狀態名）要有表格式測試，涵蓋各門檻的邊界值（49.9/50/79.9/80/94.9/95、context 69.9/70、30 分鐘）。

需要使用者在桌面親眼確認（一項一項帶他做，請他截圖）：
1. 雙擊 start-pet.cmd，cc 出現在右下角，背景是透明的。
2. 拖曳到別的位置 → stop-pet.cmd → 再啟動，位置有記住。
3. 跑 install.ps1 後，開一個 Claude Code 工作階段，送一則訊息，狀態列出現 🍊 那行，桌寵在 30 秒內換成對應表情，單擊看到 5 小時／7 天數字和採樣時間。
4. 單擊會出現被戳的表情。右鍵選單四個功能都正常。
5. 跑 uninstall.ps1，確認 settings.json 的 statusLine 還原成原本的樣子。

## 6. 第二版（第一版驗收完、使用者說要才做）

依原指南的做法逐項加：跟隨指定終端機視窗（SetWinEventHook + SetWindowPos，保留自由浮動模式）、登入時自動啟動（可選的工作排程器項目，防重複、可停止、有錯誤紀錄）、閒置時的小動畫。Codex 額度路線不做，GPT 娘已經負責那一邊。

## 7. 素材

assets 裡的 8 張圖是使用者自己的橘髮 cc 貼圖（透明背景 PNG），只用在這個本機桌寵，不要上傳或分享到任何地方。
