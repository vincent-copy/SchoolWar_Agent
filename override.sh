#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Chrome DevTools Local Overrides 自動建置與前端 JS 覆寫腳本
# 目標：schoolwar.yunhaigames.com
# 功能：
#   1. 自動偵測並下載最新 app.js 至 Chrome Overrides 對應目錄結構
#   2. 移除前端 isTrusted 偵測與封包 u: 1 異常標記
#   3. 注入內建防疲勞、防驗證彈窗、隨機抖動的自動點擊控制模組 (window.__ac)
# ==============================================================================

TARGET_HOST="schoolwar.yunhaigames.com"
TARGET_URL="https://${TARGET_HOST}"
OVERRIDE_ROOT="${1:-$(pwd)/chrome_overrides}"

echo "=================================================="
echo "🛠️  準備建置 Chrome Local Overrides 環境"
echo "    覆寫目錄: ${OVERRIDE_ROOT}"
echo "=================================================="

command -v curl >/dev/null 2>&1 || { echo "❌ 找不到 curl，請先安裝。"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "❌ 找不到 python3，請先安裝。"; exit 1; }

mkdir -p "${OVERRIDE_ROOT}/${TARGET_HOST}"

echo "[1/4] 正在抓取首頁並解析 app.js 路徑..."
INDEX_HTML=$(curl -fsSL "${TARGET_URL}/")

APP_JS_PATH=$(python3 -c '
import re, sys
html = sys.stdin.read()
m = re.search(r"<script[^>]+src=[\"'\'']([^\"'\'']*app\.js[^\"'\'']*)[\"'\'']", html)
if m:
    print(m.group(1))
else:
    print("app.js")
' <<< "${INDEX_HTML}")

# 去除開頭斜線與 query string，取得 Chrome Overrides 對應的本地相對路徑
CLEAN_PATH="${APP_JS_PATH#/}"
NO_QUERY_PATH="${CLEAN_PATH%%\?*}"

if [[ "${APP_JS_PATH}" == http* ]]; then
    DOWNLOAD_URL="${APP_JS_PATH}"
else
    DOWNLOAD_URL="${TARGET_URL}/${CLEAN_PATH}"
fi

LOCAL_FILE="${OVERRIDE_ROOT}/${TARGET_HOST}/${NO_QUERY_PATH}"
mkdir -p "$(dirname "${LOCAL_FILE}")"

echo "    偵測到遠端腳本: ${DOWNLOAD_URL}"
echo "    本地覆寫路徑:   ${LOCAL_FILE}"

echo "[2/4] 正在下載最新 app.js..."
curl -fsSL "${DOWNLOAD_URL}" -o "${LOCAL_FILE}"
cp "${LOCAL_FILE}" "${LOCAL_FILE}.bak"

echo "[3/4] 正在執行前端 JS 修補 (Patching) 與注入控制模組..."
python3 - "${LOCAL_FILE}" <<'PYEOF'
import re
import sys
from pathlib import Path

file_path = Path(sys.argv[1])
code = file_path.read_text(encoding="utf-8")

# Patch 1: 移除 pointerdown / pointerup 的 isTrusted 檢查
# 原始邏輯: t.isTrusted || (gn = Date.now())
p1 = re.compile(r'([a-zA-Z0-9_$]+)\.isTrusted\s*\|\|\s*\(\s*([a-zA-Z0-9_$]+)\s*=\s*Date\.now\(\)\s*\)')
code, n1 = p1.subn('true', code)

# Patch 2: 移除封包組裝時的 u = 1 標記
# 原始邏輯: Date.now() - gn < 1500 && (n.u = 1)
p2 = re.compile(r'Date\.now\(\)\s*-\s*([a-zA-Z0-9_$]+)\s*<\s*1500\s*&&\s*\(\s*([a-zA-Z0-9_$]+)\.u\s*=\s*1\s*\)')
code, n2 = p2.subn('false', code)

print(f"    ✔ Patch 1 (isTrusted 偵測移除): 命中 {n1} 處")
print(f"    ✔ Patch 2 (封包 u:1 標記移除):  命中 {n2} 處")

if n1 == 0 and n2 == 0:
    print("    ⚠️  警告：未命中預設特徵，遊戲可能已改版或混淆變數結構改變，請手動檢查 app.js.bak")

# 注入自動點擊控制模組 (不依賴混淆後的內部函式名，直接透過 DOM 與 PointerEvent 觸發)
injected_module = r'''
/* === [Local Override] Auto-Click Controller === */
(() => {
  if (window.__ac) return;

  const CFG = {
    minDelayMs: 145,       // 單次點擊最小間隔 (ms)
    maxDelayMs: 215,       // 單次點擊最大間隔 (ms) -> 約 5.5 次/秒，低於 8 次/秒上限
    workLimitMs: 570000,   // 連續點擊 9.5 分鐘後自動休息 (避免 10 分鐘疲勞懲罰)
    restDurationMs: 65000, // 休息 65 秒 (高於 60 秒 REST_MS)
    enableFatigueRest: true
  };

  let running = false;
  let timer = null;
  let sessionStart = 0;
  let restingUntil = 0;
  let totalClicks = 0;

  const $ = (id) => document.getElementById(id);
  const rand = (a, b) => a + Math.random() * (b - a);

  function isVisible(el) {
    return !!(el && !el.classList.contains("hide") && el.offsetParent !== null);
  }

  function firePointerDown(el) {
    const rect = el.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) return false;
    const x = rect.left + rect.width * rand(0.25, 0.75);
    const y = rect.top + rect.height * rand(0.25, 0.75);
    const ev = new PointerEvent("pointerdown", {
      bubbles: true,
      cancelable: true,
      pointerId: 1,
      pointerType: "mouse",
      isPrimary: true,
      button: 0,
      buttons: 1,
      clientX: x,
      clientY: y
    });
    el.dispatchEvent(ev);
    return true;
  }

  function updateBadge(text, bg) {
    const btn = $("__acBtn");
    if (!btn) return;
    btn.textContent = text;
    if (bg) btn.style.background = bg;
  }

  function tick() {
    if (!running) return;
    const now = Date.now();

    // 1. 偵測真人驗證彈窗 (#checkBox 或 Turnstile #humanBox) -> 立即暫停
    if (isVisible($("checkBox")) || isVisible($("humanBox"))) {
      stop("驗證暫停");
      console.warn("[__ac] 偵測到驗證彈窗，已自動暫停。");
      return;
    }

    // 2. 疲勞保護休眠
    if (CFG.enableFatigueRest) {
      if (restingUntil > now) {
        const left = Math.ceil((restingUntil - now) / 1000);
        updateBadge(`💤 休眠 ${left}s`, "#4b5563");
        timer = setTimeout(tick, 1000);
        return;
      }
      if (restingUntil && restingUntil <= now) {
        restingUntil = 0;
        sessionStart = now;
      }
      if (now - sessionStart >= CFG.workLimitMs) {
        restingUntil = now + CFG.restDurationMs;
        updateBadge("💤 疲勞休眠中", "#4b5563");
        timer = setTimeout(tick, 1000);
        return;
      }
    }

    // 3. 選擇點擊目標（優先天災 Boss，其次主按鈕 #actBtn，絕不碰 #atkFast）
    const bossBox = $("boss");
    const bossHit = $("bossHit");
    const actBtn = $("actBtn");

    if (isVisible(bossBox) && bossHit) {
      if (firePointerDown(bossHit)) totalClicks++;
      updateBadge(`⚡ Boss (${totalClicks})`, "#b45309");
    } else if (actBtn && !actBtn.classList.contains("off")) {
      if (firePointerDown(actBtn)) totalClicks++;
      updateBadge(`⚡ 運行中 (${totalClicks})`, "#15803d");
    } else {
      updateBadge("⏸️ 等待目標", "#374151");
    }

    timer = setTimeout(tick, Math.round(rand(CFG.minDelayMs, CFG.maxDelayMs)));
  }

  function start() {
    if (running) return;
    running = true;
    sessionStart = Date.now();
    restingUntil = 0;
    updateBadge("⚡ 啟動中...", "#15803d");
    tick();
  }

  function stop(label = "▶ 自動點擊: 關") {
    running = false;
    if (timer) clearTimeout(timer);
    timer = null;
    updateBadge(label, "#1f2937");
  }

  function mountUI() {
    if ($("__acBtn")) return;
    const btn = document.createElement("button");
    btn.id = "__acBtn";
    btn.textContent = "▶ 自動點擊: 關";
    Object.assign(btn.style, {
      position: "fixed",
      left: "10px",
      bottom: "10px",
      zIndex: "999999",
      padding: "6px 10px",
      borderRadius: "8px",
      border: "1px solid rgba(255,255,255,0.25)",
      background: "#1f2937",
      color: "#fff",
      fontSize: "12px",
      fontWeight: "700",
      cursor: "pointer",
      boxShadow: "0 2px 8px rgba(0,0,0,0.4)"
    });
    btn.onclick = () => (running ? stop() : start());
    document.body.appendChild(btn);
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", mountUI);
  } else {
    mountUI();
  }

  window.__ac = {
    start,
    stop,
    cfg: CFG,
    status: () => ({ running, totalClicks, restingUntil })
  };
  console.log("[__ac] Local Override 模組已載入。點擊左下角按鈕或呼叫 __ac.start() 開始。");
})();
'''

code = code + "\n" + injected_module
file_path.write_text(code, encoding="utf-8")
print("    ✔ 已成功注入自動點擊控制模組 (window.__ac)")
PYEOF

echo "[4/4] 完成！請依照以下步驟在 Chrome 啟用 Local Overrides："
echo "=================================================="
echo "  1. 用 Chrome 開啟 ${TARGET_URL}"
echo "  2. 按 F12 (或 Cmd+Option+I) 開啟 DevTools"
echo "  3. 切換到 [Sources] -> 左側分頁選 [Overrides]"
echo "  4. 點擊 [+ Select folder for overrides]，選擇以下資料夾："
echo "     👉 ${OVERRIDE_ROOT}"
echo "  5. 瀏覽器上方跳出權限提示時，點擊 [允許 (Allow)]"
echo "  6. 確認 [Enable Local Overrides] 已勾選後，重新整理網頁 (F5 / Cmd+R)"
echo "  7. 頁面左下角出現「▶ 自動點擊: 關」按鈕，即代表覆寫生效"
echo "=================================================="