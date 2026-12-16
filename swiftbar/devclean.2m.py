#!/usr/bin/python3
# SwiftBar menu for devclean: memory (Claude sessions by cmux group/workspace, jump, pause)
# and disk (research-data reminder, preview / apply cleanup). All logic lives in ~/.local/bin/devclean.
# <swiftbar.hideAbout>true</swiftbar.hideAbout><swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
import json, os, shutil, subprocess
HOME = os.path.expanduser("~")
DC = f"{HOME}/.local/bin/devclean"
PY = "/usr/bin/python3"

def clean(t, n=40):
    t = (t or "").replace("|", "/").replace("\n", " ")
    return t if len(t) <= n else t[:n - 1] + "…"

subprocess.run([PY, DC, "--mem"], capture_output=True, timeout=60)  # refresh data, never notifies
try:
    m = json.load(open(f"{HOME}/.claude/devclean-memory.json"))
except (OSError, ValueError):
    print("MEM ?\n---\n讀不到 devclean 資料 | color=red"); raise SystemExit
claude = [r for r in m["rows"] if r.get("job")]
other = [r for r in m["rows"] if not r.get("job")]
total = sum(r["mb"] for r in claude) / 1024
# menu bar title: just the swap number, small; muted amber (light,dark) when memory is tight
print(f"{m['swap_gb']}G | size=11" + (" color=#B7791F,#F0B95A" if m["hot"] else ""))
print("---")
lvl = {1: "正常", 2: "黃色", 4: "紅色"}.get(m["level"], m["level"])
print(f"swap {m['swap_gb']}G · 記憶體壓力 {lvl} · {m['at'][11:16]} 更新 | color=gray")
print(f"Claude session {len(claude)} 個，共 {total:.1f}G（建議 6~8 個） | color=gray")
print("---")
print("按 App 加總")
for x in m.get("apps", [])[:5]:
    print(f"{x['mb'] / 1024:.1f}G   {clean(x['app'], 28)}（{x['n']} 個程序） | size=13")
print("---")
print(f"批量管理…（複選暫停 / 接回） | bash={PY} param1={DC} param2=--batch terminal=false refresh=true")
print("---")
print("Claude sessions（依佔用排序）")
for r in claude[:20]:
    where = f"{r['group']} / {r['workspace']}" if r.get("workspace") else "沒有開在 cmux 分頁"
    print(f"{r['mb']}M   {clean(r['name'], 32)} | size=13")
    print(f"--{r['state']} · {clean(where, 40)} | size=12 color=gray")
    if r.get("ws_id"):
        print(f"--跳到這個 workspace | bash={PY} param1={DC} param2=--jump param3={r['ws_id']} terminal=false")
    print(f"--暫停這個 session（claude stop，會先確認） | bash={PY} param1={DC} param2=--stop param3={r['job']} terminal=false refresh=true")
    print(f"--job {r['job']} · 開了 {r['up']} · {clean(r.get('cwd','').replace(HOME,'~'), 50)} | color=gray")
devs = [r for r in other if r.get("dev")]
if devs:
    print("---")
    print("吃記憶體的 dev server（記憶體超過 4G 或快取超過 5G）")
    for r in devs:
        print(f"{r['mb']}M   {clean(r['cwd'].rsplit('/', 1)[-1], 32)} | size=13")
        print(f"--開自 {clean(r.get('owner') or '不知道是誰', 40)} · 開了 {r['up']} | size=12 color=gray")
        if r.get("cache_mb"):
            print(f"--.next/dev 快取 {r['cache_mb'] / 1024:.1f}G（Turbopack 快取，越大越吃記憶體） | size=12 color=gray")
        print(f"--{clean(r['cwd'].replace(HOME, '~'), 60)} | size=12 color=gray")
        if r.get("restart"):
            print(f"--清快取並重啟（會先確認） | bash={PY} param1={DC} param2=--restart-dev param3={r['pid']} terminal=false refresh=true")
            print(f"--方式：{clean(r['restart'], 60)} | size=12 color=gray")
        else:
            print("--沒有安全的重啟方式，請回到開它的 session 重開 | size=12 color=gray")
    other = [r for r in other if not r.get("dev")]
print("---")
print("其他吃記憶體的程式")
for r in other[:6]:
    print(f"{r['mb']}M   {clean(r['label'], 60)} | size=12 color=gray")
print("---")
du = shutil.disk_usage(HOME)
print(f"磁碟可用 {du.free / 1e9:.0f}G")
try:
    rem = open(f"{HOME}/.claude/devclean-reminder.txt").read().splitlines()[1:]
except OSError:
    rem = []
print(f"調研暫存等你決定：{len(rem)} 項（只供查看，刪除請跟 Claude 說）" + ("" if rem else " | color=gray"))
for l in rem[:10]:
    print(f"--{clean(l.replace(HOME, '~'), 110)} | size=12")
print(f"預覽清理（只列出，不刪） | bash={PY} param1={DC} param2=--preview terminal=false")
print(f"立即清理（依 devclean 規則） | bash={PY} param1={DC} param2=--apply terminal=false refresh=true")
print("---")
print(f"完整記憶體清單 | bash={PY} param1={DC} param2=--show param3={HOME}/.claude/devclean-memory.txt terminal=false")
print("重新整理 | refresh=true")
