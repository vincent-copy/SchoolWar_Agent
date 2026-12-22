#!/usr/bin/env bash
# 深度靜態分析腳本：針對已下載的 ./web_analysis/ 進行排版與邏輯拆解

# ==============================================================================
# 階段一：環境檢查與目錄設定
# ==============================================================================
OUT_DIR="./web_analysis"
JS_DIR="$OUT_DIR/js"
PRETTY_DIR="$OUT_DIR/pretty_js"
REPORT="$OUT_DIR/deep_report.txt"

# 檢查是否已經跑過第一支抓檔腳本
if [ ! -d "$JS_DIR" ]; then
  echo "❌ 找不到 $JS_DIR，請先執行 analysis.sh 下載檔案。"
  exit 1
fi

mkdir -p "$PRETTY_DIR"
# 清空舊報告，寫入標題
{
  echo "=================================================="
  echo "🔬 前端深度靜態分析報告"
  echo "生成時間: $(date)"
  echo "=================================================="
} > "$REPORT"

# 輔助函式：同時印出區塊標題到終端機與報告檔
section() {
  echo -e "\n$1"
  echo -e "\n==================================================" >> "$REPORT"
  echo "$1" >> "$REPORT"
  echo "==================================================" >> "$REPORT"
}

# ==============================================================================
# 階段二：自動格式化壓縮過的 JS (Minified -> Pretty)
# ==============================================================================
section "[1/8] 正在格式化 JS 檔案（轉為可讀多行排版）..."

# 檢查系統是否有 npx (Node.js) 可呼叫 prettier
if command -v npx >/dev/null 2>&1; then
  for file in "$JS_DIR"/*.js; do
    [ -e "$file" ] || continue
    base=$(basename "$file" .js)
    out_file="$PRETTY_DIR/${base}.pretty.js"
    echo "  ✨ 排版中: $file ->$out_file"
    # --yes 避免第一次執行時跳出安裝確認提示
    npx --yes prettier "$file" > "$out_file" 2>/dev/null
    # 統計格式化後的行數，方便評估程式碼規模
    lines=$(wc -l < "$out_file" | tr -d ' ')
    echo "     └─ 共 $lines 行" \vert{} tee -a "$REPORT"
  done
else
  echo "  ⚠️ 未偵測到 npx，直接複製原始 JS（建議安裝 Node.js 或用 VS Code 格式化）"
  cp "$JS_DIR"/*.js "$PRETTY_DIR/"
fi

# ==============================================================================
# 階段三：WebSocket 與資料傳輸協定分析（JSON vs 二進位）
# ==============================================================================
section "[2/8] WebSocket 連線與封包格式分析..."

echo "  🔍 尋找 WebSocket 建立、收發與斷線重連邏輯：" >> "$REPORT"
grep -rnC 3 -E "(new WebSocket|\.send\(|onmessage|onopen|onclose|onerror)" "$PRETTY_DIR/" >> "$REPORT" \vert{}\vert{} echo "（無結果）" >> "$REPORT"

echo -e "\n  🔍 判斷封包為純文字 (JSON) 或二進位 (ArrayBuffer / TypedArray)：" >> "$REPORT"
grep -rnE "(JSON\.parse|JSON\.stringify|ArrayBuffer|Uint8Array|DataView|binaryType|Blob)" "$PRETTY_DIR/" \vert{} head -n 30 >> "$REPORT"

echo "  └─ 已記錄 WebSocket 收發點與封包編碼方式（詳見報告）"

# ==============================================================================
# 階段四：REST API 端點與網路請求
# ==============================================================================
section "[3/8] REST API 端點與 fetch 請求分析..."

grep -rnC 2 -E "(fetch\(|/api/[a-zA-Z0-9/_-]+|XMLHttpRequest)" "$PRETTY_DIR/" >> "$REPORT" \vert{}\vert{} echo "（無結果）" >> "$REPORT"
# 在終端機直接列出不重複的 /api/ 路徑
echo "  📡 偵測到的 API 路徑："
grep -rhoE "/api/[a-zA-Z0-9/_-]+" "$PRETTY_DIR/" | sort -u | sed 's/^/     └─ /'

# ==============================================================================
# 階段五：防機器人（Turnstile）、驗證與本地儲存
# ==============================================================================
section "[4/8] Turnstile 驗證觸發點與 Storage Key 分析..."

echo "  🛡️ Cloudflare Turnstile 呼叫上下文：" >> "$REPORT"
grep -rniC 4 "turnstile" "$PRETTY_DIR/" >> "$REPORT" \vert{}\vert{} echo "（無結果）" >> "$REPORT"

echo -e "\n  💾 localStorage / sessionStorage 存取的 Key：" >> "$REPORT"
grep -rnE "(localStorage|sessionStorage)\.(getItem|setItem|removeItem)" "$PRETTY_DIR/" >> "$REPORT"

# 在終端機摘要顯示 Storage Key
echo "  💾 偵測到的本地儲存存取："
grep -rhoE "(localStorage|sessionStorage)\.(getItem|setItem)\([^)]+\)" "$PRETTY_DIR/" | sort -u | sed 's/^/     └─ /'

# ==============================================================================
# 階段六：遊戲迴圈、計時器、冷卻（Cooldown）與 Web Worker
# ==============================================================================
section "[5/8] 計時器、冷卻限制與背景 Worker 分析..."

echo "  ⏱️ 遊戲迴圈與計時器 (setInterval / setTimeout / rAF)：" >> "$REPORT"
grep -rnE "(setInterval|setTimeout|requestAnimationFrame)" "$PRETTY_DIR/" \vert{} head -n 40 >> "$REPORT"

echo -e "\n  🧊 可能的冷卻時間 / 速率限制 / 時間戳記邏輯：" >> "$REPORT"
grep -rniE "(cooldown|rate|limit|throttle|debounce|Date\.now|performance\.now)" "$PRETTY_DIR/" \vert{} head -n 30 >> "$REPORT"

echo -e "\n  ⚙️ Web Worker 背景執行緒：" >> "$REPORT"
grep -rnC 3 -E "(new Worker|postMessage|URL\.createObjectURL)" "$PRETTY_DIR/" >> "$REPORT" \vert{}\vert{} echo "（無 Worker）" >> "$REPORT"

echo "  └─ 已記錄計時器、冷卻關鍵字與 Worker 用法"

# ==============================================================================
# 階段七：Canvas 渲染與使用者互動事件（點擊 / 拖曳 / 鍵盤）
# ==============================================================================
section "[6/8] Canvas 繪圖與輸入事件監聽分析..."

echo "  🎨 Canvas 畫布初始化：" >> "$REPORT"
grep -rnC 2 -E "(getContext|getBoundingClientRect|devicePixelRatio)" "$PRETTY_DIR/" \vert{} head -n 25 >> "$REPORT"

echo -e "\n  🖱️ 綁定的互動事件 (click / pointer / touch / key / wheel)：" >> "$REPORT"
grep -rnE "addEventListener\(['\"](click|mousedown|mouseup|mousemove|pointerdown|pointermove|touchstart|keydown|wheel)['\"]" "$PRETTY_DIR/" >> "$REPORT"

echo "  └─ 已記錄 Canvas 座標換算與事件監聽器"

# ==============================================================================
# 階段八：抽出所有函式名稱與 rules.js 結構概覽
# ==============================================================================
section "[7/8] 函式架構與 rules.js 內容概覽..."

echo "  📜 偵測到的具名函式 (function name)：" >> "$REPORT"
grep -rnE "^[[:space:]]*(async )?function [a-zA-Z0-9_]+\(" "$PRETTY_DIR/" >> "$REPORT"

# 如果有 rules.pretty.js，印出前 80 行方便直接看遊戲常數與規則
if [ -f "$PRETTY_DIR/rules.pretty.js" ]; then
  echo -e "\n  📖 rules.pretty.js 前 80 行預覽：" >> "$REPORT"
  head -n 80 "$PRETTY_DIR/rules.pretty.js" >> "$REPORT"
fi

echo "  └─ 已匯出函式清單與 rules.js 預覽"

# ==============================================================================
# 階段九：HTML 內嵌資源與關鍵 DOM ID 掃描
# ==============================================================================
section "[8/8] 掃描 index.html 中的 Canvas 與主要 DOM ID..."

if [ -f "$OUT_DIR/index.html" ]; then
  # 抓出所有 <canvas ...> 標籤
  echo "  🖼️ HTML 中的 Canvas 標籤：" >> "$REPORT"
  grep -ioE "<canvas[^>]*>" "$OUT_DIR/index.html" >> "$REPORT" || echo "（無）" >> "$REPORT"

  # 抓出所有元素的 id="..."，方便對照 JS 裡的 getElementById
  echo -e "\n  🏷️ HTML 中的所有元素 ID：" >> "$REPORT"
  grep -ioE 'id="[^"]+"' "$OUT_DIR/index.html" | sort -u >> "$REPORT"
fi

echo "=================================================="
echo "✅ 深度分析完成！"
echo "📂 格式化後的原始碼：$PRETTY_DIR/"
echo "📄 完整分析報告：    $REPORT"
echo "💡 建議用 VS Code 開啟報告，或執行：less $REPORT"
echo "=================================================="