#!/usr/bin/env bash
# 指定使用系統環境中的 bash 來執行此腳本

# ==============================================================================
# 階段一：環境初始化與網址清理
# ==============================================================================

# 定義目標網址。如果執行時沒有傳入參數 ($1)，就預設使用你提供的網址
RAW_URL="${1:-https://schoolwar.yunhaigames.com/?fbclid=IwY2xjawWXNI5leHRuA2FlbQIxMQBwZG9mA3NydGMGYXBwX2lkATAAAR-PZvkjrvXmNstQ8eDqJ7uExRHVsXIRwu5tcCBMlcVj26qokVDkPi-LLMXbyg_aem_GNOp1n_By4jgy2T4f8RbWw}"

# 使用參數展開移除 '?' 後面的所有追蹤參數 (例如 fbclid)，取得乾淨的基底網址
CLEAN_URL="${RAW_URL%%\?*}"

# 確保網址結尾移除多餘的斜線 '/'，方便後續拼接相對路徑
BASE_URL="${CLEAN_URL%/}"

# 利用 sed 提取協定與網域名稱 (例如 https://schoolwar.yunhaigames.com)
ORIGIN=$(echo "$BASE_URL" | sed -E 's|^(https?://[^/]+).*|\1|')

# 建立一個用來存放所有下載檔案與分析報告的資料夾
OUT_DIR="./web_analysis"
# -p 代表如果資料夾已存在不會報錯，並同時建立子資料夾 js 來放下載的腳本
mkdir -p "$OUT_DIR/js"

# 設定模擬真實瀏覽器的 User-Agent，避免被伺服器直接當成預設的 curl 爬蟲擋掉
UA="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

echo "=================================================="
echo "🎯 開始分析目標: $BASE_URL"
echo "📁 輸出目錄: $OUT_DIR"
echo "=================================================="

# ==============================================================================
# 階段二：HTTP 標頭與伺服器 / 防護偵測
# ==============================================================================
echo -e "\n[1/5] 正在偵測 HTTP 回應標頭 (Server / CDN / 安全機制)..."

# curl 參數說明：
# -s : 靜默模式 (不顯示進度條)
# -I : 只發送 HEAD 請求，抓取標頭 (Headers) 而不下載整個網頁
# -L : 如果遇到 301/302 轉址，自動跟隨到最終網址
# -A : 帶入上面設定的 User-Agent
# --max-time 15 : 最多等待 15 秒避免卡死
curl -sIL -A "$UA" --max-time 15 "$BASE_URL" > "$OUT_DIR/headers.txt"

# 從標頭中篩選出關鍵欄位 (-i 不分大小寫, -E 啟用擴充正規表達式)
# 觀察重點：
# - server / x-powered-by : 後端伺服器或框架 (如 nginx, cloudflare, express)
# - cf-ray / x-amz / x-cache : 是否經過 Cloudflare 或 AWS 等 CDN/WAF 防護
# - content-security-policy : 網站允許載入哪些外部網域的資源
# - set-cookie : 網站發放的 Session 或追蹤 Cookie
grep -iE "^(HTTP/|server:|x-powered-by:|cf-|x-amz|x-cache|content-security-policy:|set-cookie:|access-control-)" "$OUT_DIR/headers.txt" || echo "（未偵測到常見標頭）"

# ==============================================================================
# 階段三：下載前端 HTML 與技術棧偵測
# ==============================================================================
echo -e "\n[2/5] 正在下載前端主頁 HTML 並分析框架..."

# 下載完整 HTML 原始碼到 index.html
curl -sL -A "$UA" --max-time 15 "$BASE_URL" -o "$OUT_DIR/index.html"

# 計算 HTML 檔案大小 (位元組)，判斷是否為極小的 SPA 殼層 (如 React/Vue 空白頁)
HTML_SIZE=$(wc -c < "$OUT_DIR/index.html" | tr -d ' ')
echo "📄 index.html 大小: ${HTML_SIZE} bytes"

# 提取網頁標題 (<title>...</title>)
TITLE=$(grep -ioE "<title>[^<]+</title>" "$OUT_DIR/index.html" | head -n 1)
echo "🏷️ 網頁標題: ${TITLE:-未找到}"

# 偵測是否內嵌 iframe (許多網頁遊戲實際本體藏在 iframe 的另一個網址裡)
echo "🔍 檢查 iframe 內嵌框架:"
grep -ioE "<iframe[^>]+>" "$OUT_DIR/index.html" || echo "  └─ 無 iframe"

# 偵測常見前端框架、打包工具與遊戲引擎特徵
echo "🔍 偵測前端框架與遊戲引擎特徵:"
grep -ioE "(react|vue|next|nuxt|vite|webpack|phaser|pixi|three|unity|cocos|egret|laya|canvas|webgl|wasm)" "$OUT_DIR/index.html" \
  | tr '[:upper:]' '[:lower:]' | sort -u | sed 's/^/  └─ 命中關鍵字: /' || echo "  └─ HTML 層未直接暴露框架名稱"

# ==============================================================================
# 階段四：解析並批次下載前端 JavaScript 檔案
# ==============================================================================
echo -e "\n[3/5] 正在解析 HTML 中的 <script> 標籤並下載 JS..."

# 1. grep -Eo 找出所有帶有 src="..." 或 src='...' 的 <script> 標籤
# 2. sed -E 取出 src 裡面的網址路徑
# 3. sort -u 去除重複的網址
grep -Eo '<script[^>]+src=["'\''][^"'\'']+["'\'']' "$OUT_DIR/index.html" \
  | sed -E 's/.*src=["'\'']([^"'\'']+)["'\''].*/\1/' \
  | sort -u > "$OUT_DIR/js_urls.txt"

# 計算找到幾個 JS 檔案
JS_COUNT=$(wc -l < "$OUT_DIR/js_urls.txt" | tr -d ' ')
echo "📦 共發現 $JS_COUNT 個外部 JS 檔案"

# 逐行讀取 js_urls.txt 並下載每個 JS 檔
while IFS= read -r js_path; do
  # 若為空行則跳過
  [ -z "$js_path" ] && continue

  # 處理四種常見的網址路徑寫法，統一轉換成完整的下載網址
  case "$js_path" in
    http://*|https://*)
      # 已經是完整網址 (例如 https://cdn.example.com/app.js)
      FULL_JS_URL="$js_path"
      ;;
    //*)
      # 省略協定的網址 (例如 //cdn.example.com/app.js)，補上 https:
      FULL_JS_URL="https:$js_path"
      ;;
    /*)
      # 網站根目錄相對路徑 (例如 /assets/index.js)，拼接網域 ORIGIN
      FULL_JS_URL="${ORIGIN}${js_path}"
      ;;
    *)
      # 當前目錄相對路徑 (例如 js/game.js)，拼接 BASE_URL
      FULL_JS_URL="${BASE_URL}/${js_path}"
      ;;
  esac

  # 取得檔案名稱並去掉網址後面的版本號參數 (例如 app.js?v=123 -> app.js)
  FILE_NAME=$(basename "${FULL_JS_URL%%\?*}")
  # 避免檔名衝突或為空，若檔名不含 .js 則補上後綴
  [[ "$FILE_NAME" != *.js ]] && FILE_NAME="${FILE_NAME}.js"

  echo "  ⬇️ 下載中: $FULL_JS_URL"
  curl -sL -A "$UA" --max-time 15 "$FULL_JS_URL" -o "$OUT_DIR/js/$FILE_NAME"
done < "$OUT_DIR/js_urls.txt"

# ==============================================================================
# 階段五：靜態掃描 JS 與 HTML（API、即時通訊、防偵測與混淆檢查）
# ==============================================================================
echo -e "\n[4/5] 正在掃描下載的原始碼（API / WebSocket / 儲存機制 / 防偵測）..."

# 掃描目標設定為整個輸出目錄下的 HTML 與 JS 檔
# 1. 尋找可能的後端 API 網址或 WebSocket 連線 (wss:// 或 ws://)
echo "🌐 可能的 API / WebSocket 端點 (最多顯示前 20 筆):"
grep -rhoE "(https?|wss?)://[a-zA-Z0-9./?=_%:-]+" "$OUT_DIR/index.html" "$OUT_DIR/js/" 2>/dev/null \
  | sort -u | head -n 20 | sed 's/^/  └─ /'

# 2. 尋找常見網路請求語法與路徑 (fetch, axios, XMLHttpRequest, /api/, socket)
echo -e "\n📡 網路請求與即時通訊特徵:"
grep -rnoE "(fetch\(|axios|XMLHttpRequest|WebSocket|socket\.io|/api/[a-zA-Z0-9/_-]+)" "$OUT_DIR/js/" 2>/dev/null \
  | head -n 15 | sed 's/^/  └─ /' || echo "  └─ 未在靜態 JS 中直接發現"

# 3. 檢查瀏覽器端資料儲存方式 (常用來存 Token、存檔或設定)
echo -e "\n💾 本地端儲存機制 (Token / 存檔位置線索):"
grep -rnoE "(localStorage|sessionStorage|indexedDB|document\.cookie)" "$OUT_DIR/js/" 2>/dev/null \
  | head -n 15 | sed 's/^/  └─ /' || echo "  └─ 未發現"

# 4. 偵測反爬蟲、驗證碼、反除錯 (Anti-Debug) 與程式碼混淆特徵
echo -e "\n🛡️ 防護 / 驗證碼 / 反除錯特徵偵測:"
grep -rnioE "(recaptcha|turnstile|hcaptcha|cloudflare|webdriver|devtools|debugger|eval\(|atob\(|_0x[a-f0-9]{4})" "$OUT_DIR/index.html" "$OUT_DIR/js/" 2>/dev/null \
  | head -n 15 | sed 's/^/  └─ /' || echo "  └─ 未發現明顯反除錯或驗證碼關鍵字"

# ==============================================================================
# 階段六：完成提示與後續建議
# ==============================================================================
echo -e "\n[5/5] ✅ 分析完成！"
echo "所有檔案已儲存在 $OUT_DIR/："
echo "  - $OUT_DIR/headers.txt : 伺服器回應標頭"
echo "  - $OUT_DIR/index.html  : 網頁原始碼"
echo "  - $OUT_DIR/js_urls.txt : 外部 JS 清單"
echo "  - $OUT_DIR/js/         : 已下載的 JS 檔案"
echo ""
echo "💡 閱讀壓縮過的 JS (單行 minified) 小技巧："
echo "   可用 VS Code 開啟 $OUT_DIR/js/ 內的檔案，按下格式化快捷鍵 (Shift+Alt+F / Shift+Option+F) 展開排版。"