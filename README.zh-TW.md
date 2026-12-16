# devclean

[English](README.md)

一台 16GB Mac 的磁碟與記憶體管家，搭配 cmux + Claude Code 使用。只用 macOS 內建的 Python 3（stdlib），不需要另外安裝套件。

它做三件事：

1. **清磁碟**：每天 03:00 自動清掉過期的 worktree、快取和 dev server。
2. **看記憶體**：每 15 分鐘檢查一次，swap 超過 8G 或系統記憶體壓力升高時發通知，並列出最吃記憶體的 Claude session。
3. **選單列 app**：DevcleanBar。選單列顯示目前的 swap 用量，點開是一個面板，分三頁：記憶體、Dev server、磁碟。可以跳到某個 session、暫停、批量暫停或接回。點「Claude sessions」旁的「在視窗中管理」或已暫停的「顯示全部」，會另開一個可調整大小的視窗，分「運行中 / 已暫停」兩頁，可以搜尋名稱或資料夾、全選搜尋結果，再批量暫停或接回。

4. **cmux 側欄右鍵暫停**：自訂 cmux 側欄 `cmux/sidebars/devclean.js`（自訂側欄是 cmux 的 beta 功能，用 JS 畫左側 workspace 列表）。在側欄用 Cmd／Shift 點選多個 workspace，右鍵選「在 devclean 暫停」，裡面的 Claude session 會被暫停，畫面跳到第一個沒被暫停的 workspace。側欄沒辦法直接執行程式，所以它開 `devclean://stop-ws?ws=…` 這個網址，由 DevcleanBar 接手呼叫 `devclean --stop-ws`。啟用：`cmux sidebar select devclean`；換回內建側欄：在側欄按鈕上按右鍵選回預設。

舊的 SwiftBar 外掛還保留著（`swiftbar/`），功能相同，之後確定不用再移除。SwiftBar 是一個免費的 macOS 選單列工具，會定時執行腳本，再把輸出顯示成選單。

## 安全原則

- **調研資料只提醒，絕不自動刪。** 這類資料包括 `~/.claude/jobs/*/tmp`、repo 裡沒進 git 的大檔、`~/.cache` 底下的大資料夾。它們只會寫進 `~/.claude/devclean-reminder.txt` 並發通知，要刪哪些由你決定。
- **worktree 只在完全安全時才刪。** 有以下任一情況就保留：
  - 有未 commit 的變更
  - 有未 push 的 commit
  - 有 build 產物以外、沒進 git 的檔案
  - 1 天內有動過
- **dev server 有例外。** 個人專案的本機 dev server 開超過 2 小時會被停掉；設定檔 `company_dirs` 列出的資料夾放寬到 24 小時。PM2 管理的程式用 `pm2 stop` 停，不直接 kill，否則 PM2 會把它重新啟動。

## 安裝

```bash
git clone https://github.com/morris-y/devclean-oss.git ~/Projects/devclean
~/Projects/devclean/install.sh --dry-run   # 先看會做什麼
~/Projects/devclean/install.sh
```

`install.sh` 會先偵測環境（cmux、Orca、Claude Code、nvm、pm2、SwiftBar、專案根目錄），再做這些事，可以重複執行：

1. 把 `bin/devclean`、`bin/agents-restore` 以 symlink 放進 `~/.local/bin`；有 cmux 時把自訂側欄放進 `~/.config/cmux/sidebars/` 並切換過去；有 SwiftBar 時放外掛。
2. 編譯 `app/DevcleanBar.swift`，裝成 `~/Applications/DevcleanBar.app`（需要 Xcode Command Line Tools 的 `swiftc`）。
3. 沒有設定檔時寫一份 `~/.config/devclean/config.json`，已有就不動。
4. 產生並載入 launchd 排程：每天 03:00 清理、每 15 分鐘看記憶體、登入時開 DevcleanBar。
5. 把 SessionStart hook 合併進 `~/.claude/settings.json`（保留其他設定；已有就跳過）。hook 在 cmux 裡啟動自動接回的 watcher、更新 cmux 分頁快照，並在有待決定的調研資料時提醒 Claude。

因為放的是 symlink，改 repo 裡的檔案就會直接生效。例外：改了 `DevcleanBar.swift` 要重跑 `install.sh`。

第一次在面板點「跳到」時，macOS 會問你是否允許 DevcleanBar 控制 cmux，按允許即可。

## 面板上的兩個說明

- **記憶體壓力**：macOS 核心自己的判斷（`kern.memorystatus_vm_pressure_level`），跟活動監視器的「記憶體壓力」圖同一個來源。只有三級：正常（綠）、偏高（黃）、吃緊（紅）。切換的精確門檻在核心內部，沒有公開。devclean 在 swap 超過 8G 或壓力偏高以上時，把數字標成橘色並發通知。
- **清理**（磁碟頁）：把每天 03:00 的清理規則先跑一遍，什麼都不刪，結果分成四列，點開才看細節：
  - 今晚 03:00 自動清：不用做事；不想等可以按「現在就清」。
  - 套件資料夾：「待備份 worktree」裡的 `node_modules`、`.next`、`.turbo`（只限 git 忽略的）。數字是帳面大小：pnpm 在 APFS 上用 clone 共用磁碟區塊，實際釋放通常少很多，刪完會通知實際釋放多少。之後回去要重跑 `pnpm install`。
  - 待備份 worktree：有沒存或沒推的工作，依 repo 分組。devclean 不會刪；每個 repo 有「複製給 Claude」，複製一段給 Agent 的說明：先整理、等你點頭，再用 tag 備份到 GitHub（不觸發 CI 和部署），最後才刪閒置 50 天以上的。
  - 調研暫存：不會自動刪；「複製給 Claude」讓 Agent 先查清楚每個資料夾是什麼，再刪你同意的。
- 說明文字都收在「i」圖示的 tooltip 裡；右上角可切換繁中、簡中、英文。

## 吃記憶體的 dev server

當 dev server 的記憶體超過 4G，或 Next.js 的 Turbopack 快取（`.next/dev`）超過 5G 時，選單會把它另外列出來。每一列會寫出：

- 它是哪個 Claude session 開的。devclean 會往上找它的上層程序來判斷。
- 它開了多久。
- 快取有多大。

選單上的「清快取並重啟」一定要你手動點，而且會先跳視窗確認，devclean 不會自動執行。重啟方式依 dev server 的類型而定：

- **PM2 管的：** `pm2 restart`。PM2 記得原本的環境變數，所以能直接重開。
- **Next.js（`next dev`）：**
  1. 把 `.next/dev` 改名。
  2. `touch next.config.*`，讓 `next dev` 用同一個 port、同一組環境重開 next-server。
  3. 等舊程序結束後，刪掉改名後的舊快取。

  為什麼不直接 kill next-server？因為 `next dev` 遇到被訊號停掉的子程序，不會重開它，port 就會一直斷線。
- **其他：** devclean 不知道它原本的啟動指令和環境，所以不提供重啟。請回到開它的 session 重開。

## 沒有主人的測試程序

測試工具（vitest、jest、mocha、playwright、`node --test`）跑到一半，主程序被中斷（例如指令逾時），它開出來的工作程序有時不會跟著結束。這些程序的結果沒人會收，卻會繼續吃記憶體和 CPU；2026-11-08 就有兩個 vitest 工作程序在 9 分鐘內漲到 9.7G 和 8.7G。

devclean 把「上層程序已經不在（掛在 launchd 底下）、命令列是測試工具、記憶體超過 300M」的程序列在 Dev server 頁，分頁標題會加上數量。按「結束」會先在面板裡確認；真正結束前，devclean 會再檢查一次它仍然沒有上層、仍然是測試程序，因為程序編號可能已經被別的程式重新使用。先送一般結束訊號，5 秒內沒結束才強制結束。

## 指令

| 指令 | 作用 |
|---|---|
| `devclean` | 預演（dry run）：只列出會清什麼，不動任何東西 |
| `devclean --apply` | 真的清理（每天 03:00 自動跑這個） |
| `devclean --mem` | 記憶體清單，寫入 `~/.claude/devclean-memory.txt` |
| `devclean --batch` | 彈窗複選，批量暫停或接回 session |
| `devclean --stop <job>` | 暫停一個 session（`claude stop`，對話會保留） |
| `devclean --jump <workspace id>` | 切到 cmux 的某個 workspace |
| `devclean --restart-dev <pid>` | 清快取並重啟一個 dev server（會先確認） |
| `devclean --kill-orphan <pid>` | 結束一個沒有主人的測試程序（會先重新檢查） |
| `devclean --stop-many <job> ...` | 一次確認、批量暫停多個 session |
| `devclean --reopen-many <job> ...` | 依序切到多個已暫停 session 的 workspace，讓 watcher 接回 |
| `devclean --plan-json` | 預演 03:00 的清理，輸出面板用的 JSON（也存到 `~/.cache/devclean-plan.json`） |
| `devclean --free-deps` | 刪掉「待備份 worktree」裡可重新安裝的資料夾（會先確認，事後回報實際釋放量） |
| `devclean --panel-json` | 輸出面板用的 JSON（DevcleanBar 每 2 分鐘和每次點開時呼叫） |
| `devclean --watch` | 自動接回的監聽程式（由 SessionStart hook 啟動） |

## 暫停與自動接回

1. 在選單或批量彈窗暫停 session 時，devclean 會記下它開在哪個 cmux 分頁，存在 `~/.cache/devclean-paused.json`。
2. 之後你在 cmux 切進那個 workspace，watcher 會收到 cmux 的 `workspace.selected` 事件。窗格停在 shell 時，它輸入 `claude attach <job>` 接回；窗格還在 agent view 時，改用 `agents-restore` 在 agent view 裡找到並打開它。

watcher 會每 3 秒檢查 devclean 有沒有更新，有就自動用新版重啟，不會一直跑舊程式。
3. 每筆暫停紀錄只會嘗試接回一次。
4. 暫停後，分頁標題會變回「claude agents」。如果那個 workspace 沒有自訂名稱，側邊欄就看不出它原本是哪個 session，所以 watcher 會把這種 workspace 改名成 session 名稱。你自己取過名字的 workspace 不會被改。

單一 session 窗格（2026-11-07 起 cmux 的預設）也能暫停：devclean 結束窗格裡的 claude，窗格會回到 shell；切回那個 workspace 時，watcher 在窗格裡輸入 `claude --resume <session 編號>` 接回同一段對話（設定檔 `pane_wrapper` 可指定別的啟動指令）。只有窗格停在 shell 提示字元時才會輸入。

注意：只有「從別的 workspace 切進來」才會觸發。暫停後一直停在同一個 workspace 不會觸發。

為什麼不在暫停時直接接回？因為暫停的目的就是先釋放記憶體，等你真的回到那個 workspace 再接回。

## 限制

- cmux 的 socket 只允許 cmux 裡面啟動的程式連線，SwiftBar 和 launchd 連不上。所以 devclean 會在 Claude session 內更新分頁快照（`~/.cache/devclean-cmux.json`），選單讀的是這份快照，可能比實際狀況晚幾分鐘。
- 選單上會看到「Claude 預熱備用程序」。這是 Claude 預先開好、還沒開始任何 session 的程序，每個大約 300M。它已經拿到一個 job 編號，但還沒有 `state.json`，所以 devclean 把它歸在「其他吃記憶體的程式」，不算進 session 數量。

## 設定

不設定也能用。設定檔是 `~/.config/devclean/config.json`（或環境變數 `DEVCLEAN_CONFIG` 指定的路徑），所有欄位都可省略，範例見 [config.example.json](config.example.json)。

| 欄位 | 預設 | 作用 |
|---|---|---|
| `projects_root` | `~/Projects` | 掃描 worktree 和 dev server 的根目錄（環境變數 `DEVCLEAN_ROOT` 優先） |
| `company_dirs` | `[]` | 這些資料夾的 dev server 放寬到 24 小時才停（環境變數 `DEVCLEAN_COMPANY`，`:` 分隔） |
| `test_apps` | 關閉 | 結束過期的桌面 App 測試版本：`bundle_prefix`、`exempt`、`repo`、`dev_binary`、`helpers`、`mutation_dir_prefix`、`keep_target_globs` |
| `extra_orphan_helpers` | `[]` | 額外當作「沒有主人就結束」的輔助程序命令列片段 |
| `backup_dir` / `backup_per_file_dirs` | 關閉 | 提醒超過 30 天的舊備份 |
| `pane_wrapper` | 關閉 | 單一 session 窗格用別的啟動指令接回：`panes_file`、`command` |
| `nap_bin` | 自動找 | nap 執行檔位置。只有 Orca 分頁的暫停用到 nap，cmux 窗格用 devclean 內建的方式，不需要 nap |

`claude` 執行檔用 `command -v claude`，找不到再用 `~/.local/bin/claude`（環境變數 `CLAUDE_BIN` 可覆蓋）；`cmux` 用 `PATH` 裡的，找不到再用 cmux.app 內建的。

## 移除

```bash
for f in ~/Library/LaunchAgents/com.morris.devclean*.plist; do launchctl bootout gui/$UID "$f"; rm "$f"; done
rm -rf ~/Applications/DevcleanBar.app ~/.local/bin/devclean ~/.local/bin/agents-restore ~/.config/cmux/sidebars/devclean.js
```

再從 `~/.claude/settings.json` 的 `hooks.SessionStart` 刪掉含 `devclean` 的那一筆。

## 檔案位置

| 檔案 | 內容 |
|---|---|
| `~/.claude/devclean-reminder.txt` | 等你決定的調研資料 |
| `~/.claude/devclean-memory.txt` / `.json` | 最新的記憶體清單 |
| `~/Library/Logs/devclean*.log` | 清理、記憶體檢查、watcher、預覽的 log |
