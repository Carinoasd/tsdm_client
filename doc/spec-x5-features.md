# tsdm_client Discuz! X5 修復版 — 功能規格：收藏、好友列表、紅包

分支：`feat/discuz-x5`。對象：天使动漫論壇（Discuz! X5）。本文記錄三個待做功能的論壇端協定、App 端行為與驗收方式，
協定內容皆於 2026-09-05 以測試帳號實際抓取驗證。文中的 `UID`、`TID`、`FAVID` 為佔位符。

優先順序（建議）：1 收藏 → 2 好友列表 → 3 紅包。

---

## 1. 收藏（Favorites）

### 1.1 論壇端協定

**收藏列表** `GET home.php?mod=space&do=favorite&type=thread[&page=N]`

- 容器 `ul#favorite_ul`，每筆 `li#fav_FAVID`：
  - 標題連結 `a[href*="mod=viewthread"]`（`tid` 在網址裡）；
  - 收藏時間 `span.xg1 span[title="YYYY-M-D HH:MM"]`；
  - 備註 `div.quote blockquote#quote_preview`（無備註則沒有這個節點）；
  - 刪除連結 `a[href*="spacecp&ac=favorite&op=delete&favid=FAVID"]`；
  - 勾選框 `input[name="favorite[]"]`，`value` 為 favid，`vid` 屬性為 tid。
- 分頁沿用 Discuz 的 `div.pg`（`a.nxt` 為下一頁）。

**加入收藏** 兩步：
1. `GET home.php?mod=spacecp&ac=favorite&type=thread&id=TID&infloat=yes&handlekey=k_favorite&inajax=1`
   回 XML 包住的表單（取 `formhash`、`referer`）。
2. `POST home.php?mod=spacecp&ac=favorite&type=thread&id=TID&infloat=yes&handlekey=k_favorite&inajax=1&spaceuid=0`
   表單：`favoritesubmit=true`、`referer`、`formhash`、`handlekey=k_favorite`、`description`（備註，可空）。
   - 成功：`succeedhandle_k_favorite('url', '信息收藏成功 ', {'id':'TID','favid':'FAVID'})`
   - 已收藏：`errorhandle_k_favorite('抱歉，您已收藏，请勿重复收藏', {...})` → App 視為已收藏（不當錯誤）。

**取消收藏** 兩步：
1. `GET home.php?mod=spacecp&ac=favorite&op=delete&favid=FAVID&type=thread&infloat=yes&handlekey=favdelete&inajax=1`
   取 `formhash`、`referer`。
2. 同網址 `POST`：`referer`、`deletesubmit=true`、`formhash`、`handlekey=favdelete`。
   成功回 `succeedhandle_favdelete(...)`。

### 1.2 App 端行為

- **收藏列表頁**：入口在個人頁／側欄「我的收藏」。列表卡片顯示標題、收藏時間、備註；點卡片進帖子；左滑或選單「取消收藏」（需確認）。
  下拉刷新、上拉載入下一頁；空列表顯示「還沒有收藏」。
- **帖子頁**：App bar 選單加入「收藏／取消收藏」。收藏時彈出可選的備註輸入框；成功後選單文字切換。
  「已收藏」的錯誤回應視為成功並提示「已在收藏中」。
- 需登入；未登入導向登入頁。
- 收藏狀態不在帖子頁 HTML 裡，App 以「加入時論壇回覆」與本機快取（tid → favid）判斷選單文字；快取以帳號區分。

### 1.3 驗收

- 去識別化 fixture：列表頁、加入對話框、成功／已收藏回應、刪除對話框（樣本已抓）。
- 回歸測試：列表解析（含無備註、分頁）、加入成功／重複、刪除表單參數。
- 測試帳號實測：加入、重複加入、取消各一次。

---

## 2. 好友列表（Friends）— 版面 A「卡片列」

### 2.1 論壇端協定

`GET home.php?mod=space&uid=UID&do=friend[&page=N]`（或 `username=NAME`），自己與別人共用。

- 容器 `ul.buddy`，每位好友 `li.bbda.cl`：
  - 頭像 `div.avt img`（懶載入，網址在 `data-src`；無頭像時為 `./data/avatar/noavatar.svg`）；
  - 用戶名 `h4 > a`（`href` 含 `uid`，`style="color:…"` 為用戶組顏色，可能沒有）；
  - `p.maxh`：`font` 為用戶組名稱（帶顏色）、`img` 為用戶組圖示、文字「积分数: N」；
  - `div.xg1`：互動選單（查看資料、去串個門、打個招呼、發送訊息）、關注TA。App 只用「發送訊息」的 `touid`。
- 每頁 24 人；超過一頁有 `div.pg`。
- 自己的頁面另有分頁籤（全部好友、當前在線的好友、在線成員、我的訪客、我的足跡、我的黑名單）與管理動作
  （加好友、查找、分組），第一版不做。
- 對方把好友列表設為隱私時，回「提示信息」頁；App 顯示該訊息。

### 2.2 App 端行為（版面 A）

- 每位好友一張卡片：44px 圓形頭像；用戶名（套用用戶組顏色）；第二行為「用戶組圖示＋用戶組名稱」標籤與「积分 N」；
  右側「訊息」圖示按鈕直接開與此人的聊天頁。點卡片其他區域進個人頁。
- App bar 標題「好友」，副標「<用戶名> · N 位好友」（N 取自個人頁的好友數）。
- 下拉刷新、上拉載入下一頁；空列表顯示「還沒有好友」。
- 網址分派：`home.php?mod=space&…&do=friend`（`uid=` 或 `username=`）改開此頁；個人頁的好友數按鈕（自己與別人）都走這裡，
  不再丟外部瀏覽器。
- 第一版不做：在線好友／訪客／足跡／黑名單分頁籤、加好友、刪好友、分組。

### 2.3 驗收

- 去識別化 fixture：有好友且有分頁的列表頁（公開頁面樣本已抓）、空列表、隱私提示頁。
- 回歸測試：卡片欄位解析（顏色、組圖示、積分、無頭像）、分頁、隱私訊息。
- 實測需要有好友的帳號：測試帳號目前皆無好友，可讓兩個測試帳號互加一次。

---

## 3. 紅包（hongbao 插件）

### 3.1 論壇端協定（`plugin.php?id=hongbao:`，皆回 JSON，需登入 cookie，不受帖子頁 `_dsign` 影響）

| 端點 | 方法／參數 | 回應 |
|---|---|---|
| `open&tid=TID` | GET | `{ok:true, tid, from, bless, haspw(0/1), cond, appoint, splitmode(1 拼手氣／2 均分), unit, state, is_sender, mine:{claimed, amount, best}}`；無紅包 `{ok:false, error:"這裡沒有紅包"}`；未登入 `{ok:false, need_login:1}` |
| `grab` | POST `tid`、`formhash`、`password`（口令包） | 成功 `{ok:true, amount, iscat, best}`；失敗 `{ok:false, state:"badpw"|"needreply"|"done", error}` |
| `record&tid=TID` | GET | `{ok:true, claimed, shares, unit, recs:[{username, time, amount, isbest}]}`；未開包 `{ok:false, error:"開包後才能看大家的手氣"}` |
| `daily` | POST `formhash` | `{ok:true, amount, unit, redirect}`；已領 `{ok:false, already:1, amount, error:"今天已經領過囉,明天再來"}`；無 formhash `{ok:false, error:"請求已過期,請重新整理頁面"}` |
| `withdraw` | POST `tid`、`formhash` | `{ok:true, refunded}`（發包人限定，App 第一版不做） |

`state` 值：`open`（可領）、`done`（已搶光）、`withdrawn`（已撤回）、`expired`（已過期）、`closed`（已關閉）。

**帖內入口**：1 樓 `div.pct > div.pcb > div.pcbs > div.hb-entry[data-tid]`，子節點 `.t1`（祝福語）、`.t2`（「均分紅包 · 剩 0/25 份 · 已被搶光」）、
`.claimed-mark`；後面跟一段 `<style>`。目前 App 的渲染器對此節點不顯示（`html_muncher.dart` 的 `hb-entry`）。

**每日紅包**：登入後每頁 footer 嵌入
`hongbaoDailyInit({"entry":2,"dateflag":"YYYYMMDD","from":"系統 每日紅包","bless":"…","unit":"天使币"})`；
當天領過就不再輸出。`entry` 為 2 時網頁顯示浮標，1 時自動彈窗。

`formhash` 取自帖子頁既有的回覆參數；首頁亦有（登出連結）。

### 3.2 App 端行為

- **帖內紅包卡片**：取代目前的隱藏。顯示祝福語與第二行狀態；點擊呼叫 `open`：
  - `state=open` 且未領 → 顯示「領取」，口令包顯示口令輸入框；
  - `mine.claimed` → 顯示「已領 N 天使币」（手氣最佳加標記）與「看手氣榜」；
  - 其他狀態 → 顯示對應文字（已搶光／已撤回／已過期／已關閉）與「看手氣榜」（`is_sender` 或已領時才會有資料）。
- **領取**：`grab`；成功顯示金額（`iscat` 為特殊動畫，App 用一般成功提示即可）；`needreply` → 開啟回覆框並提示「需先回帖」；
  `badpw` → 口令錯誤提示留在對話框；`done` → 切換為已搶光。
- **手氣榜**：`record` 列表（用戶名、時間、金額、手氣最佳標記），標題「已領取 claimed/shares 份」。
- **每日紅包**：首頁解析 footer 設定；有設定時在首頁顯示「今日紅包」入口（按鈕），點擊呼叫 `daily`，成功顯示金額後隱藏入口；
  `already` 亦隱藏。是否改為自動彈窗待決定（預設按鈕）。
- 未登入不顯示任何紅包入口。發紅包、撤回不在 App 內。

### 3.3 驗收

- 去識別化 fixture：帖內入口 HTML（已抓）、各端點 JSON 樣本（已抓 open／record／daily 三種）。
- 回歸測試：入口解析、狀態對應、`grab` 錯誤狀態、每日設定解析與「領過即消失」。
- 實測：需要一個可領的測試紅包（由管理員在測試帖 tid 1264975 發一個小額紅包，或給測試帳號一次發包權限）。

---

## 4. 共通規則

- 所有 fixture 去識別化：uid → 1000、用戶名 → Alice/Bob/Carol、formhash → XXXXXXXX、頭像路徑去除真實數字。
- 測試帳號資料只存在本機被 `.gitignore` 排除的檔案，不進 git、fixture、交付檔與文件。
- 每個功能：`dart analyze` 維持既有狀態（僅 Makefile.dart 一個 info）、`flutter test` 全綠、debug APK 交付並更新測試說明。
- 使用者已定案：好友列表採版面 A；帖子頁頂部下拉維持「重新載入回第 1 頁」不改；身分組 @ 不接手機。

---

## 5. 實作狀態（2026-09-06）

三個功能皆已實作於 `feat/discuz-x5`，以測試帳號實測通過；與上文規格的差異或補充如下。

### 5.1 收藏

- 程式：`lib/features/favorite/`（列表頁 `FavoritePage`、`FavoriteRepository`、`FavoriteBloc`）；帖子頁 App bar 選單新增
  「收藏／取消收藏」（`thread_favorite_action.dart`）；首頁頭像選單新增「收藏」入口；`home.php?mod=space&do=favorite`
  網址改在 App 內開啟。
- 實測發現：對「已收藏」的帖子再按收藏，論壇在**第一步取表單時**就直接回 `errorhandle_k_favorite('抱歉，您已收藏…')`，
  沒有表單；取消一個已不存在的收藏也是在取表單時回 `抱歉，您指定的收藏不存在`。App 對這兩種情況都直接解析對話框內容：
  前者視為已收藏（提示「已在收藏中」並掃描列表補上 favid），後者視為已取消。
- 收藏狀態快取為 App 執行期間的記憶體快取（uid → tid → favid），由列表頁與成功加入時填入；重新啟動 App 後，
  帖子頁選單會先顯示「收藏」，按下後若論壇回已收藏則自動補上狀態並改顯示「取消收藏」。未持久化到資料庫。

### 5.2 好友列表（版面 A）

- 程式：`lib/features/friend/`；網址 `home.php?mod=space&uid=…&do=friend`／`username=…`／不帶參數（自己）皆開此頁；
  個人頁好友數按鈕不再丟瀏覽器。
- 自己的頁面在沒有好友時會列出「在線成員」推薦（`li#friend_UID_li`，無 `bbda` class），App 只取 `li.bbda`，不會誤當好友。
- 隱私限制頁（`div.nfl h2.xs2` 的「抱歉！由于 … 的隐私设置，您不能访问当前内容」）直接顯示原文。
- 好友卡片右側「訊息」按鈕開聊天頁（帶 uid 與用戶名）；點卡片進個人頁。

### 5.3 紅包

- 程式：`lib/features/red_packet/`；帖內 `div.hb-entry` 改為紅包卡片（`RedPacketCard`），點擊開對話框呼叫 `open`，
  依狀態顯示領取按鈕（口令包有口令欄）／已領金額／看手氣榜；`grab` 的 `needreply`、`badpw`、`done` 各有提示。
- 帖內同時發現插件的彈窗骨架 `div#hb_mask`（含「開」「撤回 剩餘」「已存入你的帳戶」「看看大家的手氣 ›」「手 氣 爆 發 !」等文字）
  也在 1 樓 `div.pcbs` 內，先前會被當純文字渲染出來；現已一併隱藏。
- 每日紅包：首頁解析 footer 的 `hongbaoDailyInit({...})` 與登出連結中的 `formhash`，有設定時在首頁 App bar 顯示「今日紅包」
  按鈕（採規格預設的按鈕方案，非自動彈窗）；領取成功或「今天已經領過」後按鈕隱藏。
- `formhash` 錯誤或缺失時論壇回 Discuz! System Error 的 HTML 頁（非 JSON），App 視為一般失敗。
- 2026-09-06 以管理員發的測試紅包（tid 1265042，拼手氣 10 份）實測補充，皆已處理：
  - 可領的入口標記也帶著 `.claimed-mark`（`style="display:none"`，文字「點擊領取」），只有 `hb-entry` 上的 `claimed` class 才代表已領；
    `.t2` 為「拼手氣紅包 · 剩 10/10 份 · 點擊領取」。
  - 領取成功後 `open` 的 `state` 是 **`claimed`**（不是 `open`），`mine` 帶 `claimed/amount/best`；App 新增此狀態，顯示「已領取」。
  - 重複呼叫 `grab` 回 `{ok:true, amount, unit, iscat:false, best, already:true}`，App 依 `already` 顯示「已領取 N」而非「獲得 N」。
  - `record` 的 `time` 為短格式「9-6 03:45」，`isbest` 只標在手氣最佳者。

## 6. 第二輪測試回饋修正（2026-09-06，v20）

### 6.1 未讀紅點時有時無、讀完不消

測試者回報回覆私訊或通知後紅點不消、過一陣子又出現。追查後是同步與標記兩條路徑上的多個問題，已一併修正
（`lib/features/notification/bloc/notification_bloc.dart`、`auto_notification_cubit.dart`、`lib/widgets/card/notice_card_v2.dart`、
`lib/utils/html/html_muncher.dart`、聊天兩頁）：

- 標記已讀時若該項不在 bloc 狀態裡，通知直接放棄、私訊／公共訊息則丟出 RangeError，標記從未寫進資料庫。狀態在同步成功前
  是空的，而聊天頁隨時可從個人頁、好友卡開啟。現在標記一律寫入資料庫（紅點的真實來源），並在每次標記後從資料庫重算未讀數
  發佈到全域狀態；卡片自行 ±1 的暫時值只作即時回饋。
- 私訊、公共訊息重抓時直接用伺服器旗標覆寫（公共訊息甚至一律存成未讀），每逢重新列出最近三天（上次抓取超過三天）就把讀過的
  又變回未讀。現在三類都像通知一樣與本機已存副本對帳：私訊「時間相同且最後一句相同」時兩邊任一方已讀即已讀，較新或內容不同
  才視為新訊息；公共訊息已存者沿用本機旗標。
- 抓取範圍從「上次時間 +1 秒」起算，但論壇的通知時間只有到分：同一分鐘內稍後到達的訊息永遠不會被抓到，於是首頁表頭的未讀提示
  說有、列表卻沒有，紅點閃現又消失。現改為含頭尾（≥）且自動同步記錄的是開始「那一分鐘」；重抓到的舊副本經對帳不會重複，
  也只有真正新到的項目才觸發推播（自己的回覆永不觸發）。
- 卡片在開啟的頁面「彈回來之後」才記錄已讀，若那時卡片已不在畫面（列表刷新、已離開通知頁）標記就丟了；`onUrlLaunched` 也是
  等推入的頁面 pop 才回呼。兩者都改在導頁前記錄。
- 聊天記錄頁與私聊頁開啟即把該對話標為已讀，不管從哪裡進來。
- 同步失敗時發佈資料庫裡的未讀數，首頭表頭提示不會在失敗後殘留。

實測補充：X5 的私訊列表未讀標記確為 `dl#pmlist_UID` 內的 `div.newpm_avt`（`dl` 帶 `newpm` class），時間為 `span[title="2026-9-5 17:38"]`（到分）。
回歸測試 `test/regression/test_033_notification_read_state_test.dart`（對帳函式、標記寫入與重算、同步對帳）。

### 6.2 「檢索該用戶的帖子」搜不到東西

- 個人頁按鈕原本只帶 uid 開搜尋表單，且要自己按搜尋；論壇搜尋接受的是搜尋表單本身送出的作者名稱欄 `srchuname`，
  只給 `srchuid` 找不到東西。現在個人頁同時帶名稱與 uid，搜尋頁開啟即以作者搜尋（關鍵字可空）；作者欄改為「uid 或使用者名稱」
  （純數字視為 uid，其餘為名稱，兩者都送出），關鍵字有作者或版面時可空。查詢組裝抽成 `buildSearchQuery`，
  回歸測試 `test_034_search_author_test.dart`。
- 不採用「開啟該用戶的主題列表」：`home.php?mod=space&uid=U&do=thread&view=me&type=thread`（含 `&from=space`）在本論壇對其他人
  一律回「还没有相关的帖子」，即使對方有八百多篇主題。
- **未能實機驗證伺服器行為**：`search.php` 目前對本機回 Cloudflare 挑戰頁（HTTP 403，瀏覽器 UA 與 App 網路層皆同），
  `srchuname` 搭配空關鍵字的結果需由測試者確認。畫面已以無頭渲染確認（作者帶入、自動搜尋、無結果、收合表單三態）。

### 6.3 聊天送出後鍵盤不收起

- 聊天記錄頁與私聊頁在送出成功時先顯示 snackbar 再 `context.pop()` 關編輯器；測試者日誌顯示 snackbar 在 debug 版觸發 Flutter
  的 ScaffoldMessenger 斷言（某個 Scaffold 正在拆除），例外讓 `pop()` 沒執行，編輯器與鍵盤就留著。而且 sheet 已不在時再 pop
  會把整頁關掉（帖子頁先前同樣的問題）。現改為經 `ReplyBarController.closeEditor()` 關編輯器、取消焦點，最後才顯示 snackbar；
  `showSnackBar` 遇到該斷言改在下一幀重試而不是丟出。

### 6.4 本輪驗證

- `dart analyze`：只剩既有的 `Makefile.dart` document_ignores 提示；`flutter test`：220 通過／1 略過。
- 無頭渲染（手機尺寸 1080×2340@3，正體中文）：搜尋頁「從個人頁開啟自動搜尋出結果」「無結果」「收合表單」三態。
- 現場：以測試帳號抓取私訊列表確認 X5 未讀標記；聊天送出流程與紅點行為需實機回報。

## 7. 第三輪：郵件連結與自動簽到（2026-09-06，v21）

### 7.1 `[email=]` 變成 Cloudflare 保護頁

- 論壇在 Cloudflare 之後，頁面裡所有電子郵件都被「Email Address Obfuscation」改寫：`mailto:` 連結變成
  `/cdn-cgi/l/email-protection#HASH`，連結文字或內文中的地址變成 `<span class="__cf_email__" data-cfemail="HASH">[email&#160;protected]</span>`
  （純文字地址則是同樣屬性的 `<a>`）。App 點下去以瀏覧器開 Cloudflare 提示頁。三種寫法的實際樣本在
  `test/data/email_protection_post_x5.html`（2026-09-06 以測試帳號發在測試帖 tid 1264975，地址皆為 example.com）。
- 解法（`lib/utils/html/cloudflare_email.dart`）：與瀏覽器端腳本相同的 XOR 還原，`munchElement` 進場先把節點改回 `mailto:` 連結
  與可讀地址。解出的文字必須符合 email 格式才採用，否則原樣保留；由它產生的只有 `mailto:地址`，不帶任何參數。
- 點地址不直接跳出：先開底部面板顯示地址，提供「複製地址」「用郵件 App 開啟」（`showEmailBottomSheet`）；長按同樣開這個面板。
- 順手修正：連結訊息面板的「複製連結」原本會先開啟該連結再複製。
- 回歸測試 `test_035_cloudflare_email_test.dart`（真實 hash、任意 key 往返、畸形 hash、非地址內容一律拒絕、DOM 改寫、muncher 渲染）。

### 7.2 自動簽到「签了好几次才签完」

- 日誌顯示：11 個帳號分成每批 4 個同時簽到、批次之間不停，論壇對第一批 POST 回「您需要先登录才能继续本操作」，接著回 HTTP 429；
  失敗的帳號不會記「今天已簽」，下次啟動再跑又只過幾個。另外「您需要先登录」的 XML 回應 App 認不出，整段當錯誤訊息顯示。
- 修正（`auto_checkin_repository.dart`、`do_checkin.dart`、`parse_checkin.dart`）：帳號逐一簽到、之間停 2 秒；遇 429 等 30／60／60 秒
  重試同一帳號最多 3 次，伺服器給 `Retry-After` 且更長時照它（上限 5 分）；簽到頁若是登入表單（`form#lsform` 且無 `div#um`）
  直接判定登入過期、不送 POST；回應含「需要先登录」也判為登入過期。429 不再記成錯誤，訊息改為「論壇限制了請求頻率」。
- 回歸測試 `test_036_auto_checkin_throttle_test.dart`（逐一執行順序、429 重試、重試用盡、Retry-After、登入表單、需要先登录）。

### 7.3 本輪驗證

- `dart analyze` 只剩既有提示；`flutter test` 全數通過（見交付說明的數字）。
- 無頭渲染：含三種郵件寫法的帖子內容、郵件地址面板。
- 現場：測試帖新增一則含 `[email=]`、`[email]`、純文字地址的回覆並抓回頁面，確認 Cloudflare 改寫形式；簽到限流行為需實機（多帳號）回報。

---
(C) 2026 Carinoasd

## 8. v22（1.17.0+60）：折疊標籤、編輯器巢狀修正、帶密碼的帳號資料備份

### 8.1 折疊標籤 `[spoiler]`（測試者回報「折叠标签不行」）
- 論壇端：X5 **仍支援** `[spoiler=標題]…[/spoiler]`，但輸出的 HTML 改了 class 名：
  `div.spoiler > div.spoilerheader > input.spoilerbutton[value=標題]`＋提示文字「（點擊展開 / 收起）」、
  `div.spoilerbody > table > td > 內容`（舊論壇是 `spoiler_control` / `spoiler_btn` / `spoiler_content`）。
- App：`html_muncher.dart` 的 `_buildSpoiler` 只認舊 class，找不到就放棄，X5 上所有折疊都變平文字。改為兩代 selector 都接受，並把
  `table>td` 單格包裝剝掉再 munch，折疊卡只含內容。舊結構仍可用。
- fixture `test/data/spoiler_post_x5.html`：2026-09-06 用測試帳號在測試帖發的回覆（pid 洗成 1000），A 為正確巢狀、B 為編輯器上色後的錯誤巢狀，
  皆為論壇實際輸出。test_037 驗證兩者都成卡、舊結構仍成卡。

### 8.2 編輯器把折疊頭標記寫壞（測試者那帖真正的原因）
- 現象：論壇裡存的是兩個 `[/spoiler]`、沒有開頭標記；論壇對未配對的關閉標籤原樣輸出，App 與網頁都顯示黑字 `[/spoiler]`。
- 機制（往返探針證實）：編輯器把 `[spoiler]`/`[hide]`/`[free]` 當頭尾兩個標記，對含標記的範圍上色時匯出成
  `[color=#0cc][spoiler=X][/color]…[color=#0cc][/spoiler][/color]`（論壇容忍、仍會折疊）。但這段文字再進 `parseBBCodeTextToDelta`
  （編輯帖子、匯入 BBCode、從模板插入都走它）時，**被樣式標籤單獨包住的頭標記會被解析成尾標記**：`heads=0, tails=2`。
  純文字路徑（`initialText`、`setDocumentFromRawText`）不解析 BBCode，不受影響。
- 根因在上游子模組 `dart_bbcode_parser`／`flutter_bbcode_editor`，本分支不動子模組；改在 App 邊界修：
  `lib/utils/bbcode/spoiler_normalizer.dart` 的 `normalizeBlockMarkerNesting` 把「只包著一個頭或尾標記」的樣式標籤
  （color/size/font/backcolor/b/i/u/s，可多層、含空白、不分大小寫）剝掉，其他文字不動、可重複套用。
- 掛載點——進：`post_edit_page`（解析器與純文字兩支）、toolbar 匯入 BBCode、`insertBBCode`×2（模板插入）、`initialText`×3；
  出：`BBCodeEditorController.toForumBBCode()`（`lib/extensions/bbcode_editor_controller.dart`）取代 App 內全部 10 處 `toBBCode()`，
  送論壇、存模板、複製／匯出的 BBCode 都是乾淨巢狀。
- 已壞掉的帖子不會自己好：內容在伺服器端已是兩個 `[/spoiler]`，需重新編輯（開頭 `[spoiler=…]` 放在顏色標籤外）。

### 8.3 匯出資料可帶帳號登入資料（密碼加密）
- 需求：多帳號、多裝置的測試者以備份同步，v18 起備份一律去除憑證後每台都要重登。使用者決定採「安全密碼」方案並加密。
- 格式：仍是單一 SQLite 檔。有密碼時 `cookie` 表四欄（`cookie`/`password`/`question_id`/`answer`）與 `loginUid`/`loginUsername`/`loginEmail`
  設定照樣清空，另存進一張 **`backup_secrets`** 表（單列 `id=1`）：`version=1`、`kdf='pbkdf2-hmac-sha256'`、`iterations`、
  `salt`(16B)、`nonce`(12B)、`mac`(16B)、`ciphertext`。明文為 JSON `{version, accounts:[{uid, username, cookie, password,
  question_id, answer}], login_settings:{…}}`，只收有 cookie 或密碼的帳號。
- 加密：PBKDF2-HMAC-SHA256（預設 200,000 次，成本寫在檔內、匯入照檔內值）→ AES-256-GCM，AAD 固定 `tsdm_client.backup_secrets.v1`。
  套件 `cryptography` 2.9.0（純 Dart）。密碼不存、不寫檔、不進日誌；salt/nonce 每次隨機。
- 匯出（`BackupRepository.exportSanitized(file, secretsPassword:)`）：`VACUUM INTO` 快照 → 讀憑證 → 清空 → 寫加密表 → `VACUUM`。
  即時資料庫不動。檔名 `tsdm_client_data_<ts>_accounts.db`。
- 匯入：`validate` → 若檔內有表則 `unlockSecrets(file, password:)`（唯讀、只解密；密碼錯拋 `BackupSecretsPasswordException`，
  **在關閉資料庫或搬動任何檔案之前**，可重試或略過；版本/演算法不認得 → `unsupported`）→ `replaceDatabase(…, secrets:)`
  在匯入副本清空後套回憑證與登入設定，**一律 `DROP TABLE backup_secrets`**（即時資料庫永遠沒有這張表）→ `VACUUM` → 換檔 → 驗證。
- UI：匯出對話框（開關「包含帳號登入資料」＋密碼、確認密碼，至少 8 字元）；匯入時偵測到表跳「還原帳號登入資料」對話框
  （可略過、密碼錯顯示錯誤重試）；成功訊息區分有無還原帳號。i18n en/zh-CN/zh-TW。
- v22.1（1.17.1+61）裝置回報修正：解鎖對話框在檔案選擇器關閉的瞬間被外圍觸控關掉→靜默略過帳號資料；匯出對話框鍵盤彈出時溢出 20px。
  兩個對話框改為 `barrierDismissible: false`＋`PopScope(canPop: false)`（只能按按鈕）、`AlertDialog(scrollable: true)`；PBKDF2 以 `Isolate.run` 離開 UI isolate。test_039。
- 限制：安全性取決於密碼強度（離線暴力只受 KDF 成本限制）；純 Dart PBKDF2 200k 在手機約 1 秒；不同裝置的 App 版本須都認得 `version=1`。
- 測試 test_038（KDF 1,000 次以加速）：檔內無明文 token／密碼、表與參數正確、密碼對可解、錯拒絕、新版本報 unsupported、
  匯入還原＋表已刪、不解鎖則全部登出＋表已刪。

### 8.4 v21 測試回饋（兩位）
- 全過：email 連結三種形式、面板／複製／開郵件 App；帖內連結、回覆、評分、收藏、私訊。第二位另回報折疊標籤（→ 8.1/8.2），email 已可。
- 通知條目要點「查看」才跳轉：上游原本行為，使用者決定不改。
- 待測：多帳號簽到集中一次跑、網頁登出後「登入已過期」提示（兩位都略過）；紅包未標記。

## 9. v22.2（1.17.2+63）：順暢度

測試者回報「不是加載慢、是幀數低、畫面不流暢」。兩層原因：

### 9.1 建置模式（最主要）
交付的一直是 debug build（JIT、assert、除錯服務、右上角 DEBUG 標）。release build 是 AOT 原生機器碼，差距通常 3–5 倍。
本機 `flutter build apk --release` 在沒有 `key.properties` 時會直接失敗（不會退回 debug 簽章，見 release-signing-proposal §1），
預覽版的做法是臨時放一個指向 `~/.android/debug.keystore` 的 `key.properties`（建完刪除），出「release 模式＋測試簽章」的 APK，
測試者可覆蓋安裝直接比較。注意 `--split-per-abi` 會覆寫 `app-release.apk`（變成 arm64 那份），universal 要單獨建、先複製。
release 版大小：universal 60MB／arm64 30MB（debug 142MB／106MB）。

### 9.2 程式碼（靜態掃描找到、與量測無關的確定問題）
- **HTML 每次 build 重新解析**：`PostCard._buildPostBody`、`NoticeCardV2`（三種卡）、`ChatMessageCard` 都在 `build()` 裡
  `parseHtmlDocument`＋`munchElement`；PostCard 又是 `AutomaticKeepAlive`，頁面任何重建（紅點、回覆列、鍵盤）都讓所有存活樓層重解析。
  新增 `lib/widgets/munched_html.dart` `MunchedHtml`：解析結果快取在 State，只在 html／主題／字級／語言變動時重做
  （`didChangeDependencies` 讀 `Theme.of`、`MediaQuery.textScalerOf`、`Localizations.maybeLocaleOf` 註冊依賴）。
  `MunchOptions` 的 callback 取第一次 build 的，callback 內必須透過 State 讀即時狀態（通知卡 `_onUrlLaunched` 是這樣寫的）。
  主題切換動畫期間每幀 ThemeData 都不同 → 每幀重做一次，與原本行為相同（不劣化）。
- **樓層列表** `post_list.dart` 每項包 `RepaintBoundary`：捲動時移動圖層而不是重繪每張卡。
- **圖片解碼尺寸**：`CachedImage` 用 `ResizeImage.resizeIfNeeded(decodeWidthFor(...))` 把解碼寬度限制在
  min(要求寬, maxWidth, 螢幕寬)×dpr（`allowUpscaling` 預設 false）；`CachedImageProvider.loadImage` 走 `decode` callback 所以生效。
  看圖器 `image_detail_page` 直接用 `PhotoView(CachedImageProvider)`，不受影響（縮放需要全解析度）；`boundDecodeToDisplay` 可關。
- 不動：`_holdTimer`（100ms×最多 20 次、有 cancel）；通知 cubit 的 1 秒 timer 只比時間。
- test_040：父層重建保留同一份 spans；html／主題／字級變動則重做；`decodeWidthFor` 邊界。
- **基準（2026-09-06，`flutter test` 於 WSL2 桌機 CPU、JIT、無 GPU；30 個樓層、每層平均 6.5KB 真實 X5 HTML、去掉 `<img>`）**：
  頁面重建一次的 UI thread 成本——改前 9.2 ms（JIT 冷 14.1 ms），改後 1.5 ms（冷 2.0 ms），**約 6–7 倍**；首次建置 22 ms → 16 ms。
  換算：中階手機單核約慢桌機 3–6 倍，改前一次重建約 30–80 ms＝掉 2–5 幀（60Hz 每幀 16.7 ms），改後 5–12 ms 在預算內。
  此基準不含圖片與 PostCard 外框成本，也量不到真機 fps；真機數據需測試者比較或 `--profile`＋DevTools。

### 9.3 還沒做、要量測才知道
若 release 預覽版仍不順，請測試者說明**哪個頁面、什麼操作**（捲樓層？首頁？通知？開圖？），再用 `--profile` build＋DevTools timeline 找；
可考慮在偵錯選項加「效能疊層」開關讓測試者截圖幀時間。

## 10. v22.3（1.17.3+64）：自己的好友列表、加好友

### 10.1 自己的好友列表顯示為空（測試者 52 位好友卻「还没有好友」）
- 同一個 `home.php?mod=space&uid=U&do=friend` 有兩種版面，**由「誰在看」決定，跟 `view=me` 參數無關**（自己的 uid 不帶 `view=me` 也是自己版面）：
  - 看別人：`p.tbmu` 總數 ＋ `ul.buddy > li.bbda`（`h4 > a` 名字、`p.maxh` 群組名＋圖示＋積分、`div.pg` 分頁）。
  - 看自己：`ul.buddy > li#friend_UID_li`，`h4` 第一個連結是「热度」（`spacecp&ac=friend&op=changenum`），名字連結在後；群組**圖示**在 `h4`、`p.maxh` 空；
    有「管理」選單（`op=changegroup`／`op=editnote`／`op=ignore` 刪除）；`p.tbmu` 有總數。
  - 自己且**沒有好友**：同樣的 `li#friend_UID_li` 形狀列出「在线成员」推薦（`h2.mtw`），每項帶「加为好友」（`ac=friend&op=add`）連結——不是好友。
- 舊解析器只認 `li.bbda`，且 `h4 > a` 會抓到「热度」。改為：走訪所有 `ul.buddy`，收 `li.bbda` 與「`friend_*_li` 且沒有加好友連結」的項目；名字取 `h4 a` 中 href 含 `mod=space&`＋`uid=` 且不含 `spacecp` 者；群組圖示 `p.maxh img ?? h4 img`。
- fixture `friend_list_own_x5.html`：2026-09-06 用測試帳號 A（1000）看自己、好友 B（1001）——為此先由 A 送請求、B 登入同意。test_041；原 test_024 全部照過。

### 10.2 加好友（測試者要求）
- 協定（皆 `inajax=1`，回 XML 包 CDATA）：
  - GET `home.php?mod=spacecp&ac=friend&op=add&uid=U&handlekey=addfriendhk_U` → 表單：`formhash`、`referer`、`addsubmit=true`、`handlekey`、`note`（附言，「最多 10 个字」）、
    `select[name=gid]`（0 其他／1 通过本站认识（預選）／2 通过活动认识／3 通过朋友认识／4 亲人／5 同事／6 同学／7 不认识）。
    已是好友／請求待驗證／加自己時**GET 就直接回** `errorhandle_addfriendhk_U('你们已成为好友'｜'正在等待验证'｜'抱歉，您不能加自己为好友')`。
  - POST 同網址（不帶 handlekey 也可）：成功回 `succeedhandle_addfriendhk_U('url', '好友请求已发送，请等待对方验证', {})`＋`showDialog(..., 'notice')`。
  - 對方同意：`op=add&uid=請求者&handlekey=afrfriendhk_自己` 的表單用 **`add2submit=true`**＋`gid`（radio），成功 `succeedhandle_afrfriendhk_*('…', '您已和X成为好友')`。
    待驗證清單在 `home.php?mod=spacecp&ac=friend&op=request`（批准全部 `op=addconfirm&key=`）。**App 這版只做「送出請求」**，同意流程 fixture 已存（`friend_accept_*_x5.xml`），之後可做。
- App：個人頁（看別人）動作列加「加好友」→ 先 GET 表單（被拒就直接以 snackbar 顯示論壇訊息）→ 對話框（附言 ≤10 字、分組下拉、預選論壇給的）→ POST → snackbar 顯示論壇回覆。
  `FriendRepository.fetchAddFriendForm／addFriend`、`parse_add_friend.dart`、`add_friend_dialog.dart`。i18n `friendPage.addFriend`。
- fixture 皆去識別化（uid 1000/1001、Alice/Bob、example.com、XXXXXXXX）。

## 11. v1.18.0（1.18.0+65）：官方發布——套件名、簽章、檢查更新

- **套件名** `com.tsdm.tsdm_client`（iOS `com.tsdm.tsdmClient`）。上游 `kzs.th000.tsdm_client` 由原作者金鑰簽章，拿不到金鑰就無法就地升級，因此改名讓新舊版並存，使用者以 v22 的加密備份搬帳號。Android `namespace`／Kotlin 套件路徑與 MethodChannel 名稱維持 `kzs.th000.tsdm_client`：它們只是程式內部識別，改了沒有好處。
- **簽章**：論壇官方金鑰（見 doc/release-signing-proposal.md 頂部）。debug 金鑰的測試版（v20–v22.3）與本版套件名不同，測試者需先匯出、裝新版、匯入、再移除測試版。
- **檢查更新**：上游 `UpdateCubit` 讀的是原作者論壇帖（`ptid=1233425&pid=75311834`）裡的 JSON，官方版無法維護那篇帖子。改為讀取本倉庫 `version.json`（`upgradeVersionInfoUrl`），格式與 `LatestVersionInfo` 相同；`scripts/write_version_json.dart` 從 pubspec 與 CHANGELOG 對應版本段產生，`test_042` 保證檔案與 pubspec 一致。解析函式 `parseLatestVersionInfo` 接受字串／已解碼 Map／位元組，其他一律 `FormatException`，被 Cloudflare 擋下回傳 HTML 時只會顯示「檢查失敗」而不會崩潰。
- **更新頁**：F-Droid 提示改為說明正式版來源；「公告帖」連結原本沿用上游 tid=628244，2026-09-26 改為論壇官方公告帖 tid=1265238。


## 12. 收藏版塊（GitHub #1、#2，2026-09-09）

### 12.1 論壇端協定（測試帳號實抓，fixture 已去識別化：uid 1000／Alice／XXXXXXXX）
- **首頁收藏面板** `forum.php`：有收藏版塊的會員多出**第一個**分區 `div.bm.bmw.flg.cl`（class 多一個 `flg`、有雙空格，既有選擇器 `div.bm.bmw.cl` 照樣命中），
  標題 `div.bm_h > h2 > a[href="home.php?mod=space&do=favorite&type=forum"]`「我收藏的版块」（一般分區的 h2 連到 `forum.php?gid=N`、bm_h 另有 `span.y` 分区版主），
  內容 `div#category_0.bm_c > table.fl_tb`，每個收藏版塊一列展開式 `tr`（與一般分區相同），尾端一個空的 `tr.fl_row`。沒有收藏時整個面板不存在。
  fixture：`forum_index_x5.html`／`forum_index_nofav_x5.html`。
- **列表** `GET home.php?mod=space&do=favorite&type=forum`：與帖子列表同形，`ul#favorite_ul > li#fav_FAVID`，標題連結 `a[href*="mod=forumdisplay"]`，
  勾選框 `vid` 為 fid，時間 `span.xg1 span[title]`；沒有備註就沒有 `div.quote`。空列表：`p.emp`「您还没有添加任何收藏」、沒有 `ul#favorite_ul`（不是需登入）。
- **加入／取消**與帖子完全同一條路徑，只差 `type=forum`：`GET …ac=favorite&type=forum&id=FID&infloat=yes&handlekey=K&inajax=1` 取表單，
  `POST …&spaceuid=0`（`favoritesubmit`、`referer`、`formhash`、`handlekey`、`description`）；刪除 `op=delete&favid=FAVID`（`type` 可省，App 仍送）。
  **handlekey 由客戶端決定、伺服器原樣回音**：網頁用 `favoriteforum`／`a_delete_FAVID`，回 `succeedhandle_favoriteforum(...)`／`errorhandle_favoriteforum('抱歉，您已收藏…')`；
  App 沿用 `k_favorite`／`favdelete`。解析器改為只認 `succeedhandle_<任意>(`／`errorhandle_<任意>(`。已收藏時同樣在 GET 那步就回錯誤、沒有表單。

### 12.2 App 端行為
- **#1 首頁分區不更新／刷新報錯**：`ForumHomeRepository` 多了 `documentStream`（BehaviorSubject）＋`dispose`，每次抓到 `forum.php` 都廣播；
  `TopicsBloc` 訂閱它（首頁在登入／切換帳號後強制刷新的文件直接重新解析，不多發請求）、訂閱 `AuthenticationRepository.status`
  （登出→靜默重抓訪客首頁；使用者變更但 5 秒內沒有新文件→自己補抓一次）、訂閱 `FavoriteRepository.forumFavoritesChanged`（收藏／取消版塊後靜默重抓）。
  靜默刷新不切到 loading、失敗時保留原分區。`TopicsBloc` 只信任頁首使用者節點（`div#um strong.vwmy a`，與登入解析共用 `parseLoggedUserFromDocument`）等於目前使用者的文件：
  切換帳號／登出後快取與 stream 重播仍是上一個帳號的頁面時，不顯示、不灌收藏快取，改強制重抓一次；每次登入狀態轉換（`TopicsBloc`、`HomepageBloc` 皆）都會 `invalidate()` 共用快取。
  版塊頁「已在收藏中」但列表查到紀錄、或取消時列表已無紀錄，這兩種只改本機已知狀態的結果也經 `FavoriteRepository.notifyForumFavoritesChanged()` 觸發分區頁靜默重抓。
  `TopicsPage` 在分區數改變時重建 `TabController`（釋放舊的、保存的分頁索引夾到範圍內、改用 `TickerProviderStateMixin`），
  原本 `??=` 固定長度導致「Controller's length property (N) does not match the number of tabs (N+1)」；順帶去掉 dispose 裡的重複釋放。收藏面板沿用論壇自己的標題「我收藏的版块」，不另作置頂或改名。
- **#2 收藏版塊**：`FavoriteType {thread, forum}`；模型 `FavoriteItem`（sealed）→ `FavoriteThread`／`FavoriteForum`；`FavoriteRepository`
  `addForumFavorite`／`removeFavorite(type:)`／`findForumFavid`／`fetchListPageOf(type)`，快取改為 type → uid → id → favid（版塊可為 null＝「知道已收藏但不知 favid」），
  `seedForumFavorites` 由分區頁的收藏面板灌入（整組取代、保留已知 favid）。版塊頁 App bar 選單「收藏本版／取消收藏本版」（備註對話框標題改可設定；取消時沒有 favid 就先掃列表補上）。
  收藏頁分成「帖子／版块」兩個分頁（各自一個 `FavoriteBloc(type:)`），路由 `/favorite?type=forum`，`home.php?mod=space&do=favorite&type=forum` 連結直接開版塊分頁。
- 測試：test_043（面板解析、TopicsBloc 三種觸發、TopicsPage 2→3→2 個分頁無例外且索引夾住；把 `_syncTabController` 退回舊行為可重現原錯誤）、
  test_044（版塊列表／空列表／對話框／任意 handlekey、GET→POST 參數、已收藏不 POST、刪除、findForumFavid、seed、網址辨識）。test_023 原樣全過。

- 1.19.1：分區頁解析後記錄分區名、收藏版塊 fid 與「頁面裡是否有收藏面板連結」（`forum index parsed:` 一行），單看日誌即可分辨「論壇沒渲染」與「解析失手」。登入者辨識加上「默认毛坯」風格的 `div.block_name` 名字連結，並以每頁都有的 `discuz_uid` 腳本變數作 uid 後備（`parseLoggedUidFromDocument`）。「我收藏的版块」分頁第一次出現時自動選取它（原本沿用先前的分頁索引，新分頁可能在可捲動分頁列的畫面外）；TabBarView 以控制器為 key 重建，避免舊頁面位置把新控制器的索引拖回去。

- **1.19.2 真因**：Discuz `forum_index.php` 有 `if($_G['uid'] && empty($_G['cookie']['nofavfid']))`：某 session 第一次列首頁時帳號沒有收藏版塊，伺服器種 `<prefix>_nofavfid=1`（一年），之後該 session 一律不輸出「我收藏的版块」；只有在同一 session 收藏才會清掉。App 的 session 在網頁收藏後因此永遠看不到面板，重新登入（新 session）才正常——測試帳號實測重現。修法：`_DropServerFlagCookies` 攔截器在 CookieManager 之前把 `Set-Cookie` 的 `*_nofavfid` 丟掉；`stripServerFlagCookies` 在 CookieProvider 載入／寫入時清掉舊資料裡的旗標（test_058）。

## 13. 自動簽到提示列、各帳號今日簽到狀態、刪除帳號（GitHub #4、#9、#6，2026-09-09）

### 13.1 論壇端事實
- 沒有新協定。簽到協定見 §7.2；「今天是否已簽到」App 端只用本機資料判定：`Cookie.lastCheckin`（每帳號一欄，簽到成功或論壇回「已經簽到」時寫入），不向論壇探測（每帳號一個請求且會 429，決定不做）。
- 登出：`GET home.php?mod=spacecp` 若已不見登入者節點（`div#um p strong.vwmy a`／`div#inner_stat > strong > a`）＝論壇端 session 已失效，沒有東西可登出。

### 13.2 App 端行為
- **#4 提示列兩行**：Flutter `SnackBar` 在「動作＋關閉鈕」寬度超過提示列 25%（`actionOverflowThreshold`）時把動作移到第二行；「查看详情」＋關閉鈕在 360dp 手機約 27%，於是變兩行。改為不放關閉鈕（下滑、點動作、4 秒逾時都能關），`showSnackBar` 新增 `actionOverflowThreshold` 透傳、App 層傳 0.6。test_045 在 320×640、字級 1.5 驗證單行且無關閉鈕。`RootSingleton` 裡的重複監聽器是死碼，未動。
- **#9 各帳號簽到狀態**：`isCheckedInToday(last, now:)`（`lib/features/checkin/utils/checkin_day.dart`）＝裝置本地同一日曆日；`AutoCheckinBloc` 的略過判定改用同一函式（原本 `now.day > last.day` 逐欄比較）。
  `StorageProvider.allUsersWithTimeStream()`（drift `watchAll`，`updateLastCheckinTime` 後會重發）；管理帳號頁每列副標題：uid、圖示＋「今日已簽到／今日未簽到」，
  若本次啟動的自動簽到對該帳號失敗（且不是「已經簽到」）再多一行 `CheckinResult.message`（例如登入已失效、429）；「在线」chip 仍在 trailing。
  `AutoCheckinRepository._updateSuccess` 原本建了 `VoidTask` 沒 `run()`，寫入實際上沒發生；現在每個帳號成功（或「已經簽到」）後由 repository 當下寫入，bloc 收尾不再整批重寫（整批結束時間跨日會把早簽到的帳號標成隔天已簽到）。
  限制：本機日曆日與論壇 UTC+8 換日可能差幾小時；備份還原或從未在本機簽到的帳號 `lastCheckin` 為 null，顯示「未簽到」直到第一次簽到。
- **#6 刪除帳號**：
  - 管理帳號頁新增 `ManageAccountBloc`（`selecting`、`selectedUids`、`status idle/deleting/deleted/failed`、`deletedCount`）：長按帳號或 App bar「選擇」進入選取模式，點按切換、App bar 顯示數量、全選、刪除；關閉鈕／返回鍵離開選取模式（`PopScope`）。
    刪除前 `showQuestionDialog(dangerous)`，訊息說明只刪本機登入記錄、不向論壇登出；包含目前帳號時加註「本機將退出登入狀態」。完成後 snackbar 顯示刪除數量並離開選取模式。
  - 非目前帳號：`StorageProvider.deleteCookiesByUids`（先清 `_cookieCache`、一個 transaction，stream 只發一次）；目前帳號：`AuthenticationRepository.forgetCurrentUser()`（清 CookieProvider、刪列、`_markUnauthenticated`，不連網）。
    「目前帳號」取 `AuthenticationRepository.effectiveCurrentUid`（`currentUser` → 全域 `CookieProvider.userLoginInfo.uid` → settings `loginUid`），離線啟動或 session 已過期、`currentUser` 仍為 null 時，在線 chip 與刪除路徑仍把它當目前帳號；刪除中忽略返回鍵的清除選取，選取快照在第一個 await 之前取得。
  - 單帳號對話框：原「清除登录记录」改名為「刪除帳號」（i18n `switchAccount.dialog.deleteAccount`），加確認與 snackbar；目前帳號多一個「從本機移除」（`forgetCurrentUser`），與連網「退出登入」並列。
  - `logout()`：論壇回訪客頁（有 `form#lsform`、無 `div#um`，與簽到／通知同一規則）時也清 CookieProvider、刪列再 `_markUnauthenticated`（原本只標記、列留著，帳號卡在「在线」無法刪除）；其他認不出的 200 頁（維護頁、攔截頁）只 `_markUnauthenticated`、列保留；改走可注入的 `currentUserClientFactory`（預設仍是 `NetClientProvider.build(userLoginInfo:)`），離線可測。
  - 復活防護：`CookieProvider` 記住自己是否由 `loadCookieFromStorage` 或 `CookieProvider.build()` 載入（`_mirrorsStoredRow`）；是的話 `_syncCookie` 在 `getCookieByUidSync(uid) == null`（列已被刪）時不再 upsert，避免自動簽到進行中收到 Set-Cookie 把剛刪的帳號寫回。`updateUserInfo`（登入取得身分）與 `clearUserInfoAndCookie` 會重設旗標，登入建列不受影響。
- 測試：test_045（#4）、test_046（同日判定邊界、stream 重發、repository 立即寫入、bloc＋頁面顯示已簽到／未簽到／失敗原因）、test_047（批次刪除、`forgetCurrentUser`、訪客頁 `logout()` 刪列、Set-Cookie 不復活但登入仍建列、頁面長按→計數→刪除→確認→列消失、全選／關閉／返回）。

## 14. 通知權限與電池最佳化（GitHub #13、#3，2026-09-09）

### 14.1 平台端事實（Android，不涉及論壇協定）
- `targetSdk 36`：Android 13+ 的 `POST_NOTIFICATIONS` 是執行期權限，未取得前 `NotificationManager.notify` 是**無聲的 no-op**——flutter_local_notifications 的 `show()` 不檢查、不拋錯、不記 log。連續拒絕兩次後系統不再彈框（permanently denied），只能到 App 設定頁手動開。
- 原本只在 `main.dart` 開機時、且當時 `autoSyncNoticeSeconds > 0` 才呼叫一次 `requestNotificationsPermission()`，結果丟棄不記；在設定頁把自動同步從「從不」改成有值時不會再問。App 內沒有任何地方顯示或重讀權限狀態。
- 「忽略電池最佳化」對話框（`Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`）：permission_handler 只在 merged manifest 含 `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` 時才會啟動，否則直接回 `denied`。此權限 Google Play 列為受限，App 走 GitHub release 不受影響。
- 背景模型：自動同步是 UI isolate 裡的 `Timer.periodic`，返回鍵只 `moveTaskToBack`，沒有 WorkManager／AlarmManager／前景服務。Android 12+ 的 cached-app freezer（16 更積極）與各廠牌省電管理會在離開前景後不久凍結進程，計時器就停了；忽略電池最佳化只解除 Doze／App Standby 一類限制，**不阻止凍結、也不等於廠牌的自啟動／背景限制開關**。不承諾背景推播可靠。

### 14.2 讀 log 時的判定
- `fetched notification since …: notice=N pm=N bm=N`（`NotificationRepository`）數的是 since 視窗（最多 3 天）內的**全部**項目，不是新項目；有這行只證明抓取跑了。
- 推播要 `freshNotifications(fetched, stored)` 非空才會走到 `NotificationInfoRepository.updateAutoSyncInfo`，那裡才有 `update auto sync info: NotificationAutoSyncInfo… notice=… pm=… bm=…`——**這行才代表嘗試推播**；沒有它＝沒有新東西，屬設計行為（§6.1）。
- 新增兩行：開機 `boot notification permission granted=true/false/null`（null＝平台 plugin 未解析）；每次推播前 `push local notification enabled=true/false: NotificationAutoSyncInfoXxx`（`areNotificationsEnabled()`），`show()` 例外改由 `talker.handle` 記錄。有 `update auto sync info` 又有 `enabled=false`＝被權限／系統擋下。

### 14.3 App 端行為
- Manifest 明寫 `POST_NOTIFICATIONS`（原本只靠 plugin manifest 合併）與 `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`（#3 的前提）。
- `AndroidPermissionCubit`（`lib/features/settings/bloc/`）：state `{notification, ignoreBattery}`（`PermissionStatus?`，null＝尚未讀）；`refresh()`、`requestNotification({openSettingsWhenPermanentlyDenied})`（永久拒絕→`openAppSettings()`，否則 `Permission.notification.request()`；request 回 denied 且 `shouldShowRequestRationale` 為 false＝系統沒彈也不會再彈框——Android < 13、兩次都在開機提示拒絕、系統設定關掉通知——此後一律視為永久拒絕，state 直接發 `permanentlyDenied` 並在 refresh 時維持，直到讀到 granted；`isClosed` 後不再 emit）、`requestIgnoreBattery()`（`Permission.ignoreBatteryOptimizations.request()`）。`enabled` 預設 `isAndroid`，非 Android 全部 no-op；透過 `AndroidPermissionGateway` 注入假的 permission_handler 以便在 Linux 測試（`permission_handler_platform_interface` 是間接依賴，`depend_on_referenced_packages: error` 禁止直接 import）。
- 設定頁持有該 cubit（`BlocProvider.value`），`initState` 讀一次，`WidgetsBindingObserver` 在 `resumed` 時重讀，從系統對話框／App 設定頁回來列即更新。
- 行為區「自動同步訊息」之後（Android 才顯示）兩列 `AndroidPermissionTiles`：「通知權限」trailing 已允許／未允許／已永久拒絕（永久拒絕時先 `showQuestionDialog` 說明再跳 App 設定頁；未允許時先 request，若 cubit 因此翻成永久拒絕，同一輪點按接著出說明框再跳設定頁）；「忽略電池最佳化」trailing 已忽略／未忽略，副標題明說只在 App 留在背景時有幫助、廠牌開關另計、不保證背景推播。
- 設定頁把自動同步設為 >0 時同時 `requestNotification(openSettingsWhenPermanentlyDenied: false)`：會彈系統框就彈，永久拒絕只記 log 不跳頁（旁邊那列會顯示狀態）。
- Debug 區新增「發送測試通知」（Android）：以合成的 `NotificationAutoSyncInfoNotice` 呼叫 `showLocalNotification`，用來分辨「系統擋掉」與「沒有新訊息」。
- `showLocalNotification` 移到 `lib/features/local_notice/show.dart`（App 層與 Debug 鈕共用）；`home_page.dart` 裡從未被呼叫的複本刪除。
- 通知 channel 換成 `newNoticeChannelV2`（`Importance.high`／`Priority.high`，`buildLocalNotificationDetails` 純函式組出 `NotificationDetails`，小圖示照舊用 `initialize` 給的）：測試者的華為機 `notify()` 成功卻看不到任何東西，而原 channel `newNoticeChannel` 是以預設 importance 建立、Android 不允許程式碼事後調高，只能換 id。舊 id 保留為 `legacyLocalNoticeChannelId`，開機 `flnp.initialize` 之後（Android）呼叫 `deleteNotificationChannel` 刪掉，try/catch 記 log 不擋開機；每次推播前多記 `id=0 channel=newNoticeChannelV2`。
- 冷啟動（GitHub #14 後半）：App 沒在跑時點通知，`onDidReceiveNotificationResponse` 不會被叫，開機改讀 `getNotificationAppLaunchDetails()`，`didNotificationLaunchApp` 且 payload 為 `openNotification` 時先存進 `stream.dart` 的 pending 槽，`HomePage` 第一幀後（`addPostFrameCallback`）用與 stream 事件相同的處理函式（同樣需已登入）消費一次，落到 `/notice`；取走即清空，頁面重建不會再推第二次。
- 測試：test_053（channel 常數不同、`NotificationDetails` 用新 id 與 high importance／priority）、test_054（pending payload 只被處理一次、handler 丟例外也清空）。
- 點通知只到首頁（GitHub #14，1.21.1 日誌）：`RootPage` 從不送 `RootLocationEventLeave`，位置堆疊只增不減，離開過 `/notice` 之後 `isIn(notice)` 永遠為真，回到首頁點通知被記成 `do not push to notice page already in it`（日誌 18:56:33、19:04:20 兩次）。修法兩層：`RootPage.dispose` 補送 Leave（shell 三頁除外，cubit 對非頂端路徑刪最後一筆，1.21.1 已含）；`HomePage` 的判斷改問 router（`tap.dart` 的 `routerTopLocation` 取 `currentConfiguration.lastOrNull?.matchedLocation`，會走進 shell、`pushNamed` 的頁回自己、對話框不算頁），`decideLocalNoticeTap` 純函式決定 needLogin／alreadyOnNoticePage／openNoticePage。診斷：`onLocalNotificationOpened` 記 `local notification tapped: id type payload listened`（沒這行＝點擊沒到 Dart）、`App` 記 `app lifecycle: resumed/paused/…`、resumed 時記 `auto sync notification in shade: true/false`（`getActiveNotifications`）、handler 記 `notification tap: action top location`；原本三句 `push to notice page`／`do not push…`／`refuse to push…` 保留。日誌裡另有幾次「resume 之後 1 秒內手動進 /notice、沒有任何 handler 行」的情況無法分辨是沒點還是系統沒送 intent；新日誌能縮小範圍但不能完全判定：有 `local notification tapped`＝點擊到了 App；沒有這行且 `in shade: true`＝沒點；沒有這行且 `in shade: false`＝使用者清掉了通知或點擊沒送到，兩者日誌分不出，要靠回報者描述操作。測試：test_073（決策函式、callback 進 stream、真 GoRouter：shell 分支／pushNamed／pop 回首頁／對話框之下）。
- 測試：test_048（manifest 含兩個權限字串；cubit refresh／denied→request／permanentlyDenied→openAppSettings／不跳頁模式／denied+rationale=false→permanentlyDenied+openAppSettings 且 refresh 後維持／首次真拒絕 rationale=true 不跳頁／plugin 自己回 permanentlyDenied 不再多跳／close 後 refresh 不 emit／battery request／disabled no-op；兩列 tile 顯示已允許／未允許／已永久拒絕／已忽略／未忽略、點按觸發 request、永久拒絕先出對話框取消不跳、確定才 openAppSettings）。

## 15. 編輯器打 `@` 彈出提醒選單、選單列自己的好友（GitHub #8，2026-09-09）

### 15.1 論壇端事實
- 官方 `@` 名單：`GET misc.php?mod=getatuser&inajax=1` → `<root><![CDATA[Alice,Bob]]></root>`，只有名字、逗號分隔（§既有 `parseAtUserList`）。測試帳號（梦幻组，「允许 @ 的人数」＝0）拿到**空名單**，而測試者有 52 位好友——名單是否被身分組設定閘住無法離線驗證，所以 App **不依賴它**。
- 自己的好友：`home.php?mod=space&uid=SELF&do=friend`（§10.1 的自己版面），24 位一頁、`div.pg > a.nxt` 下一頁；有 uid／頭像／群組；隱私或要求登入時是 `div.nfl h2.xs2`／`div#messagelogin`。
- 送出格式不變：編輯器 chip `[@]name[/@]` → 發帖前 `toOfficialMentions` → 官方 `@name `（§既有）；身分組 allowat＝0 的帳號送出去仍是純文字、對方不會收到通知，App 無法改變。
- 沒有做：站上的 `plugin.php?id=atgroup` 身分組 @（使用者定案不接手機）。

### 15.2 App 端行為
- `MentionRepository`（`lib/features/editor/repository/`）：同時抓自己的好友列表（`FriendRepository.listUrl(uid: selfUid)`，最多跟 5 頁、依 uid 去重；第 1 頁隱私／登入提示 → `friendsMessage`，後面某頁失敗保留已抓到的）與 getatuser；`loadCandidates({selfUid, force})` 回 `{friends: List<Friend>, others: List<String>（不在好友裡的名字，不分大小寫）, friendsMessage}`，**一邊失敗不算整體失敗**，兩邊都失敗（或未登入且 getatuser 失敗）才 Left。未登入（`selfUid == null`）只抓 getatuser。結果依 uid 快取在實例內，只有兩邊都成功才快取；`mention_picker.dart` 持有一個全 App 共用實例，所以重開選單不重抓，選單的重新整理鈕 `force: true`。getatuser 名單是每個帳號各自的（未登入為空），實例另記它是為哪個 uid 抓的，換帳號／登出後再開一律重抓，不會把上一個帳號的名單拿給下一個看；cubit `load()` 等待期間表被關掉就不再 emit。
- `UserMentionCubit` 改為本地篩選：`load({force})`、`setKeyword()`；state `{recommendStatus, friends, others, keyword, friendsMessage}` ＋ `visibleFriends／visibleOthers／hasExactMatch`；換關鍵字不碰網路。舊的 `searchUserByName／randomFriend／formHash` 全刪（`EditorRepository.searchUserByName` 保留給 repository 內部與 test_022）。
- 選單 `showMentionPicker`（`mention_picker.dart`）：`showCustomBottomSheet` 底部表，取代舊的 `CustomAlertDialog`；搜尋欄（150 ms debounce，Enter 直接用輸入的字）、「好友」區（頭像＋名字＋群組，右側開個人頁；載入中／失敗／`friendsUnavailable(message)`／`noFriends`／`noMatch`）、「其他 @ 名單」區、以及關鍵字沒有**完全相同**的候選時的「提醒 “關鍵字”」列（任何使用者名稱都還能打）。`showUsernamePickerDialog` 變成薄轉呼叫，工具列 `@` 鈕與點既有 chip（帶原名字進搜尋欄）都走同一張表；舊對話框刪除。
- 打 `@` 觸發 `MentionTrigger`（`lib/features/editor/utils/mention_trigger.dart`）：flutter_quill 的 `characterShortcutEvents` 只吃實體鍵盤，所以改監聽 controller（`addListener`，換整份文件也還活著）。文件長度**恰好 +1** 才排 250 ms 計時；只改選取範圍不動計時器、長度變其他數字取消。到時再檢查：可編輯、編輯器有焦點、游標收合且前一字是 `@`、`@` 在文首或前面是空白（`a@b` 不觸發、貼上不觸發、250 ms 內接著打字不打斷）。選到名字：`replaceText(at, 1, '')` 刪掉 `@` 再 `insertMention(name)`（`BBCodeEditorControllerForum.insertMention`＝直接把 `bbcodeUserMention` embed 寫進 delta（同工具列 `@` 鈕，不經 BBCode 解析器，所以 `[TSDM]Alice`、`a]b`、`x[y` 這類名字也完整成一個 chip；`toOfficialMentions` 的正則同樣允許名字帶方括號）＋游標移到 chip 後）；取消保留 `@`。`RichEditor` 改成 StatefulWidget，有 focusNode 且非唯讀就掛 trigger，表關掉後 `requestFocus()` 把鍵盤叫回來；三個編輯器（回覆列、發帖／編輯、快速回覆範本）都自動得到。沒有設定開關（先不做）。
- i18n `bbcodeEditor.userMention.{filterHint, others, useTyped(name), friendsUnavailable(message)}`。
- 測試 test_049：repository 合併（自己版面 fixture、翻頁去重、getatuser 500 仍有好友且不快取、好友列表 500 仍有名單、隱私 fixture → message、未登入只抓 getatuser、雙失敗才 Left）；cubit 篩選不碰網路；MentionTrigger 在真 controller 上（文首／空白後觸發一次且 offset 正確、`a@b`／多字元／無焦點不觸發、取消保留 `@`、debounce 內續打不打斷、`toForumBBCode()=='hi [@]Alice[/@]'`、`toOfficialMentions`→`'hi @Alice '`、換文件後仍有效）；底部表 widget 測試（Bob 在好友區、點了回 'Bob'、關鍵字 zz 出「提醒 “zz”」、`showMentionPicker` 無登入也能開）。手機 IME 實機行為無法在此驗證。

## 16. 一鍵同步所有帳號的通知（GitHub #10，2026-09-09）

### 16.1 論壇端事實
- 沒有新協定。三個頁面與 §6.1 相同：`home.php?mod=space&do=notice`（`div.nts > dl[id^=notice_]`，未讀＝`dd.ntc_body` 粗體）、`do=pm&filter=privatepm`（`dl[id^=pmlist_]`，未讀＝`div.newpm_avt`）、`do=pm&filter=announcepm`（`dl[id^=gpmlist_]`）；三頁的解析都不看目前帳號，用別的帳號的 cookie 抓回來就是該帳號的資料。
- 列出一次就消耗論壇端的「新」標記（§6.1）：一鍵同步後其他帳號在網頁上也不再顯示「新」，只有 App 內的副本記得。
- 登入過期：通知頁是登入表單（`form#lsform` 且無 `div#um`）→ 該帳號判定需要重新登入（與 §7.2 簽到相同規則）。
- 429：每帳號三個 GET 同時發、帳號之間停 2 秒（比照 §7.2）；通知頁的限流門檻沒有實測數據。伺服器給 `Retry-After` 就等它（上限 60 秒）重試一次，沒給或重試仍 429 → 該帳號回報「限制了請求頻率」，下一個帳號照跑。

### 16.2 App 端行為
- `NotificationRepository.fetchNotificationWith(client, {timestamp})`：把原本 `fetchNotificationV2` 的抓取邏輯抽出來、不碰 status 串流；`fetchNotificationV2` 改為呼叫它，串流事件順序不變（Loading → Failure／Success）。
- `persistFetchedNotification(storage, uid, fetched)`（`notification_bloc.dart` 頂層函式）：原 `NotificationBloc._onNoticeInfoFetched` 的「讀舊副本→`freshNotifications`→三類對帳→`saveNotification`」抽成共用，回傳 `{fresh, reconciled, unread}`；bloc 與一鍵同步走同一段，存法完全一致（test_033 不動）。`countUnreadNotification` 為從資料庫重算未讀的共用函式。
- `NotificationSyncAllRepository`：每個帳號用 `ServiceKeys.empty` 的 `CookieProvider` `loadCookieFromStorage` ＋ `NetClientProvider.buildNoCookie(cookie:)` 建自己的 client（不碰全域 cookie、不切帳號）；逐一執行、間隔 2 秒；進度走 `BehaviorSubject`（同 `AutoCheckinRepository`）；結果 `Success{newNotice,newPm,newBm,unread×3}`／`NotAuthorized`／`RateLimited`／`Failed(message)`；`lastFetchNotice` 寫「開始那一分鐘」（同自動同步）；抓完發現該帳號已從本機刪除則不寫入（並靠 `CookieProvider` 的「已刪除不回寫」守門）。
- `NotificationSyncAllCubit`（`app.dart` 頂層，離開頁面不中斷）：`start()` 防重入；先用切換帳號同一套 `pause('sync all accounts')` 握手暫停自動同步（最多等 10×300 ms，仍佔用就照跑並記 warning）；帳號清單＝`getAllUsers()` 過濾 uid>0 且有名字，**含目前帳號**，全部走 per-uid 路徑；跑完只為「當下」的目前帳號從資料庫重算未讀並 `NotificationInfoRepository.updateInfo`（不用 `applyServerHint`、不發其他帳號的數字），再送 `NotificationReloadFromStorageRequested` 讓 `NotificationBloc` 從資料庫重建列表（不再打網路；bloc 正在 loading 則跳過）；`resume` 自動同步；`Finished`。其他帳號的新訊息**不**發本機推播（推播固定開目前帳號的通知頁）。執行途中拋出例外（資料庫錯誤等）也以 `Finished`（到當時為止的結果）收尾並釋放鎖，按鈕不會永久停用；單一帳號的 cookie 載入／寫入失敗記為 `Failed(message)`，批次照跑下一個。`AutoNotificationCubit` 的暫停鎖是「理由集合」：登入（`'login'`，表單的 resume 也改用同一理由）、切換帳號、全帳號同步各自持有，最後一個 `resume` 才重啟計時，`start()`／`stop()` 清空；`NotificationBloc` 的 `NotificationRecordFetchTimeRequested` 只在比已存的 `lastFetchNotice` 晚時才寫，從資料庫重載或標記已讀時重發的舊 `latestTime` 不會把開始分鐘往回推。
- 進入點：管理帳號頁 app bar 的同步鈕（切換中／刪除中／已在跑／沒有帳號時停用）與通知頁右上選單「同步所有帳號」，兩者都啟動 cubit 並推入進度頁 `ScreenPaths.notificationSyncAll`（`/notice/syncAll`，`NotificationSyncAllPage`，複製 `AutoCheckinPage`：進行中／等待中／完成卡，成功卡文字「新提醒 N，新私訊 M，新公用訊息 K；未讀 a/b/c」）。完成時全域 snackbar「所有帳號的通知同步已完成」＋「查看詳情」（已在進度頁則不帶按鈕）。
- 沒有做：自動排程、設定鍵（issue 只要求按鈕）。
- i18n：`manageAccountPage.syncAll.title`、`noticePage.syncAllPage.*`、`globalStatePage.syncAllFinished`。
- 測試 test_050：Alice（全域 CookieProvider）＋ Bob、Carol（只在資料庫）三帳號、腳本化 adapter 分頁面佇列——嚴格 Alice→Bob→Carol 各 3 個 GET、每帳號的請求帶自己的 `Ystv_2132_auth`、Bob 的通知／私訊／公用訊息以伺服器未讀旗標落在 uid 2000、`lastFetchNotice` 已寫、Carol（登入表單）→ NotAuthorized、全域 cookie 仍是 Alice；對帳一致（預存已讀副本再抓仍已讀，`new` 不計）；429 無 Retry-After → RateLimited 且下一帳號照跑；429 帶 Retry-After 1 秒 → 等 1 秒重試一次成功；cubit 只發佈一筆＝Alice 的資料庫重算（Bob 的 1/1/1 不混入）、無目前帳號不發佈、執行中再 start 忽略；`fetchNotificationV2` 串流仍 Loading→Success／Failure；bloc `NotificationReloadFromStorageRequested` 不打網路；儲存 Bob 時拋例外 → Bob `Failed`、Alice 照抓；`getAllUsers` 拋例外 → Preparing→Finished（空）且自動同步恢復、可再 start；全帳號同步暫停中切換帳號 pause／resume 不重啟計時，sync-all resume 後才 Ticking；同一理由 pause 兩次 resume 一次即恢復；`NotificationRecordFetchTimeRequested` 較早的時間不覆寫、較晚的才寫。真實的 `pmlist_`／`gpmlist_` 列表頁 fixture 仍缺，測試用依選擇器合成的最小 HTML。

## 17. 首頁改顯示論壇導讀首頁的四個模組（GitHub #12，2026-09-09）

### 17.1 論壇端事實
- `forum.php?mod=guide&view=index`（訪客也看得到）依序列四個模組：最新热门（`view=hot`）、最新精华（`view=digest`）、最新回复（`view=new`）、最新发表（`view=newthread`）；頁首導覽 `ul#thread_types > li > a` 另有 抢沙发（`view=sofa`）與 我的帖子（`view=my`）。
- 每個模組是 `div.bm.bmw`：`div.bm_h` 內 `<a href="forum.php?mod=guide&view=hot" class="y xi2">更多 »</a>` ＋ `<h2>最新热门</h2>`；內容 `div.bm_c > div.xl.xl2.cl` **直接**放 `<li>`（沒有 `<ul>`，偶數列 `li.xl2_r`）。每列：`<em>`（模組不同：hot＝`<span class="xi1">N人参与</span>`、new＝時間或 `<span title="2026-9-9 20:25">7&nbsp;秒前</span>`、newthread＝空白）、`<i>· <a href="forum.php?mod=viewthread&tid=TID&extra=" [style="font-weight: bold;color: #EE1B2E;"]>標題</a></i>`、`<span class="xg1"><a href="forum.php?mod=forumdisplay&fid=FID">版塊</a></span>`。
- 抓到的頁面每個模組 30 列（不是 10）；最新精华目前沒有帖子：`div.xl` 內只有 `<p class="emp">暂时还没有帖子</p>`，完整頁 `view=digest` 也是 0 列（`tbody.bw0_all > tr > th > p.emp`）。
- 完整頁 `view=hot`（47 列，`div.pg > a.nxt` 分頁 `view=hot&page=2`）與 `view=new` 的列都是 §（既有）`tbody#normalthread_TID` 格式，`LatestThread.fromTBody` 直接可用；hot 的標題後多一個 `<span class="xi1">N人参与</span>`，解析器忽略。`view=sofa` 沒有抓樣本（假設同格式）。

### 17.2 App 端行為
- `guideIndexUrl`、`guideUrl(view)`（`constants/url.dart`）；模型 `GuideModule{title, view, moreUrl, items, emptyMessage}`、`GuideItem{tid, title, url, fid, forumName, extra, highlighted}`（`features/homepage/models/guide_index.dart`）；解析 `parseGuideIndex(document)`（`features/homepage/utils/parse_guide_index.dart`）依頁面順序回傳，缺標題或 更多 連結的區塊跳過，訪客登入頁／無關頁面回 `[]`；`extra` 收斂空白（含 nbsp），空則 null；`highlighted`＝標題 `<a>` 帶 `style`。
- `GuideIndexRepository.fetchGuideIndex()`（AsyncEither）＋ `GuideIndexCubit`（loading → success／failure；失敗保留舊模組）；`GuideSection` 取代原 `LatestReplySection`（已刪除；`latestReplyUrl` 改為 `guideUrl('new')`），跟原本一樣自己持有 cubit，首頁下拉更新時整段重建＝一起重抓。
- 版面：論壇狀態卡之下先一列 chip（每個模組一顆＋固定的 抢沙发，對應頁首導覽），再每個模組一張卡：標題＋「更多」（`ScreenPaths.latestThread`，帶 `url`＝模組的 更多 連結、`title`＝模組名）、最多 10 列（頁面給 30）；每列標題（有 style 的用 error 色＋粗體）、版塊小標籤（可點進版塊）、右側 `extra`；點列開帖子（`ScreenPaths.threadV1`，`tid`＋`appBarTitle`）；空模組顯示頁面自己的 `p.emp` 文字（沒有則 i18n `homepage.guide.empty`）；載入失敗顯示重試列（chip 列仍在）。已回覆標記（#21）沿用 `isThreadReplied`。
- `LatestThreadPage` 新增可選 `title`（路由 query `title`）與空清單提示（`latestThreadPage.empty`）；`view=hot|digest|sofa` 走同一頁。
- i18n：`homepage.guide.{more, sofa, failed, empty}`、`latestThreadPage.empty`；移除 `homepage.latestReplySection.*`。
- 測試 test_064（解析：四模組順序／view／更多 url、30/0/30/30 列、第一列 hot 內容、缺模組容錯、空頁；repository＋cubit 用假 adapter；widget：模組卡、更多、chip、點列到 threadV1、點更多／chip 到 latestThread、失敗重試列）、test_065（`fromTBody` 解析 hot 47 列、digest 0 列 bloc 仍 success、分頁 url、repository 接受五種 view、`LatestThreadPage` 標題與空提示）。

## 18. 瀏覽紀錄依帳號篩選（GitHub #19，2026-09-10）

### 18.1 範圍
- 使用者定案：加帳號篩選、保留「全部帳號」、重新整理時維持篩選。首版由 Codex 建立（PR #39），本輪接續完善，不另外拆帳號分頁。

### 18.2 App 端行為
- `ThreadVisitHistoryPage`：篩選在已載入的紀錄上做（`state.history.where(uid)`），不走 `ThreadVisitHistoryFetchByUserRequested`，所以下拉刷新／重試後選擇不變；帳號清單從紀錄本身取（`putIfAbsent(uid, username)`，最近瀏覽的帳號在前），已從 App 移除的帳號仍可選；選中的帳號在刷新後紀錄全沒了也留在清單裡（記住 `_selectedUsername`），並顯示 `emptyForAccount`。
- 觸發器是 `ActionChip`（漏斗圖示＋目前選擇），點下去用 `GlobalKey<PopupMenuButtonState<int>>.showButtonMenu()` 開同一個 `PopupMenuButton`（漣漪維持 chip 形狀、選單可捲動）；「全部帳號」用哨兵值 `-1`（`PopupMenuItem` 值為 null 時 `onSelected` 不會被叫）。選單用 `CheckedPopupMenuItem`：名字一行＋ `UID n` 小字，選中的打勾；chip 上只在名字與其他帳號重複時才附 UID（`accountWithUid`），名字超過 220 邏輯像素省略。
- 空狀態：沒有任何紀錄顯示 `empty`，篩選後沒有紀錄顯示 `emptyForAccount`；都放在 `ListView` 裡，下拉刷新仍可用。
- i18n `threadVisitHistoryPage.{filterAccount, allAccounts, accountUid, accountWithUid, empty, emptyForAccount}`。
- 測試 test_072：選單列每個帳號一次＋UID、打勾跟著選擇、同名帳號 chip 帶 UID、不同名不帶；刷新保留篩選並顯示新紀錄；選中帳號的紀錄刪光後仍選中、顯示空提示、選單仍列該帳號；完全沒有紀錄時只有「全部帳號」一項。

## 19. 帖子置中失效（GitHub #47，2026-09-10）

### 19.1 論壇端事實

- Discuz! X5 把 `[align=center]…[/align]` 輸出成 `<div align="center">…</div>`（`right`／`left` 同理），與 X3 相同；樣本為回報者影片中的活動帖第 1 樓（tid 1263228），
  標題、圖片、副標各是一個 `<div align="center">`，其後的活動規則沒有對齊標籤。去識別化樣本：`test/data/post_div_align_x5.html`（圖片網址改成 example.com）。
- 編輯頁走 BBCode（編輯器自己處理 `[align]`），所以回報者看到「編輯介面正常、帖子頁不置中」。

### 19.2 App 端行為

- `html_muncher.dart`：原本只有 `<p align>` 會包成滿寬的 `Text.rich(textAlign: …)`，`<div align>` 走一般的 div 處理、`<center>` 只是往下解析。
  現在三者共用 `_munchAligned`：對齊值來自 `align` 屬性（`_blockAlign`），內容包在一個滿寬的 `Text.rich` 裡，區塊結束後還原原本的對齊，
  後續正文不受影響；div 的特殊 class（`blockcode`、`locked`、`modact`…）照舊由各自的 builder 處理，再套對齊。
- 沒有處理 `style="text-align: …"`：論壇目前不輸出這種寫法，樣本裡也沒有。

### 19.3 驗收

- `test/regression/test_074_post_div_align_test.dart`：真實樣本的標題與副標被置中、規則段落維持靠左；`div`／`p`／`center` 三種標籤與巢狀內容都對齊，
  對齊不外漏到後面的正文。拿掉修正後第一個測試會失敗。
- 實機：回報者開 tid 1263228 或任何用了置中的舊帖確認。

## 20. 「權限不足的連結跳到瀏覽器」（GitHub #46，2026-09-10）

### 20.1 影片與實抓對照出的真正觸發點

- 影片：第二個帳號在「通知 → 私人消息」列表裡點了「分享帖子 … https://www.tsdm39.com/forum.php?mod=viewthread&tid=1263647」的文字，
  App 同時開了交談記錄頁並跳到瀏覽器，瀏覽器落在論壇首頁。第一個帳號是在交談記錄頁裡點連結，正常開帖子頁。
- 用測試帳號互發同格式的私訊實抓：私人消息列表（`home.php?mod=space&do=pm&filter=privatepm`）的摘要裡，網址的 `&` 被論壇去掉，
  變成 `forum.php?mod=viewthreadtid=1264975`；交談記錄頁（`subop=view`）的訊息是完整的純文字網址（`&amp;`）。
  fixture：`pm_list_bare_url_x5.html`、`chat_history_bare_url_x5.html`（uid→1000/1001、Alice/Bob、formhash→XXXXXXXX）。
- App 端：`PersonalMessageCardV2` 用 `MunchedHtml` 顯示摘要，muncher 會把純文字網址做成可點連結（#24）；殘缺網址 `parseUrlToRoute()` 認不出，
  `dispatchAsUrl` 走「不支援的網址開瀏覽器」的後備。手機上連結用的是 `LongPressGestureRecognizer`，一般點擊不會搶走卡片的點擊，所以卡片與連結同時觸發。
- 和權限無關：同一個帳號從交談記錄頁點完整連結會正常開帖子頁。

### 20.2 論壇端的權限回應（實抓，去識別化）

| 情境 | fixture | 論壇回應 | App |
| --- | --- | --- | --- |
| 訪客開需要閱讀權限的帖 | `thread_readperm_guest_x5.html` | `#messagetext.alert_info`「抱歉，本帖要求阅读权限高于 130 才能浏览」＋ `#messagelogin` | `needLogin` → `NeedLoginPage` |
| 會員開限制版塊裡的帖 | `thread_restricted_board_member_x5.html` | `#messagetext.alert_error`「本版块只有特定用户可以访问」 | `ErrorCard` 顯示論壇原句 |
| `redirect&goto=findpost` 指到不存在的帖 | `thread_findpost_missing_x5.html` | `alert_error`「抱歉，指定的主题不存在或已被删除或正在被审核」 | 同上 |
| 會員開限制版塊 | `forum_restricted_board_member_x5.html` | `alert_error`「本版块只有特定用户可以访问」 | 版塊頁 `ErrorCard` |

帖子與版塊連結都是 App 內路由，這些回應本來就不會開瀏覽器；`viewthread&tid=` 指到不存在的 tid 時，論壇會回一個標題為空、內容不相干的帖子頁（站方行為），App 不特別處理。

### 20.3 App 端行為

- `MunchOptions.renderUrl = false` 現在也不把純文字網址做成連結（原本只擋 `<a>`）。
- 私人消息與公共消息列表卡片的摘要改用 `renderUrl: false`：摘要只顯示文字，點卡片進交談記錄／詳情，那裡的完整連結照常在 App 內開。
- 沒有攔截其他連結：無法辨識的網址（論壇工具、外站）仍照原本方式開瀏覽器。

### 20.4 驗收

- `test_075`：列表摘要確實沒有 `&`、殘缺網址不是 App 路由；預設 muncher 會把它做成連結並開瀏覽器（用 url_launcher 的方法通道 mock 記錄）；
  卡片改後沒有可點的 span，點網址文字進交談記錄、瀏覽器沒有被叫。
- `test_076`：四個權限／不存在頁的解析結果與 `ErrorCard` 顯示論壇原句；帖子與版塊連結是 App 內路由。
- 實機：回報者用原本的兩個帳號重做影片裡的操作；順便確認有權限的帳號從列表點卡片進交談記錄後點連結能開帖。
## 21. 視窗尺寸變化後畫面沿用舊尺寸（GitHub #28，2026-09-10）

### 21.1 回報內容與影片判讀

- 平板（華為 M6 高能版／MatePad mini，鴻蒙 2＝Android 10、鴻蒙 7 的卓易通＝Android 16）：小窗切全螢幕後，畫面以左上角為起點沿用小窗尺寸，其餘留白；
  小窗裡回覆（鍵盤出入）後畫面下方留白。手機（鴻蒙 4.2＝Android 12）影片：橫豎切換後有約 3 秒仍顯示舊方向的排版（旋轉後的舊畫面、其餘黑色），之後才正常。
- 兩張平板截圖裡「沿用舊尺寸的內容」是**舊尺寸的排版**（窄版面），不是新排版被裁切：Flutter 端當時的排版尺寸就是舊的，或畫面停在最後一張成功送出的幀。
- 1.21.0 小窗回覆截圖：內容是回覆**之後**才進入的首頁，卻只佔視窗上半，下方是視窗背景（白）——Flutter 端在鍵盤收起後仍以縮小後的高度排版，
  且 Flutter 的 surface 也只有那麼大（否則留白會是 Scaffold 底色）。
- 回報者說自 r0 某版開始；上游 1.11.0（2025-07-26）起在 Android 啟用 Impeller（`c339d1f6`），是時間上最接近的渲染層變更，但沒有證據直接指向它。

### 21.2 已排除／已驗證

- AOSP 14 模擬器（docker `budtmo/docker-android`，arm64 轉譯裝 PR 測試包）：橫豎切換、freeform 視窗全螢幕↔小窗（`am task resize`）排版都正確。
  模擬器的 Impeller 走 GLES 後端，不能代表華為 Vulkan 驅動；華為小窗的視窗管理也不是 AOSP freeform。
- Flutter 3.41.2 嵌入層讀碼：`FlutterView.onSizeChanged` → `sendViewportMetricsToFlutter`（未 attach 時丟棄）；`onStop` 把 view 設 GONE、`onStart` 還原；
  `SurfaceView.surfaceChanged` → `FlutterRenderer.surfaceChanged`；framework `handleMetricsChanged` → `scheduleForcedFrame`。標準流程沒有漏洞，
  問題只可能出在 OEM 視窗管理沒有重新排版 view、engine 端 metrics 被丟、或渲染層（swapchain）沒跟上尺寸。
- Codex 先前的 viewport／鍵盤 inset widget 測試通過：framework 收到新尺寸就會重排。

### 21.3 根因（模擬器重現＋嵌入層原始碼）

- 用 §21.4 的診斷 debug 包在 AOSP 14 模擬器跑「新程序 → 旋轉兩次 → 進 freeform 小窗 → 縮小 → 放大到全螢幕」，8 輪有 2 輪放大後畫面停在舊尺寸（左上角、其餘白色，
  與回報者的平板截圖一樣）。開 verbose 嵌入層日誌後，失敗那一步只有一行差別：
  `FlutterView: Size changed ... FlutterView was 880 x 1200, it is now 1440 x 3040` 之後緊接 `Resize was in response to the engine resizing the view. Not sending viewport metrics.`
  ——FlutterView 把真實的視窗縮放當成引擎自己要求的縮放，跳過送 metrics；Dart 端因此停在 880x1200，SurfaceView 也被引擎先前的縮放要求釘在舊尺寸（沒有 `surfaceChanged`）。
- 這個旗標（`shouldSendViewportMetrics`）只會被 content sizing 的 `FlutterUiResizeListener.resizeEngineView` 設起來。Flutter **3.41.1** 的 `FlutterView.attachToFlutterEngine`
  無條件註冊這個監聽器（content sizing 預設關閉也註冊），引擎每次 `maybeResizeSurfaceView` 都會把旗標設為 false；Activity 裡的 FlutterView 是 MATCH_PARENT，
  引擎要求的縮放不會改變它的尺寸，旗標就一直留到下一次真實縮放，然後把那次吞掉。之後有沒有 inset 更新（狀態列、鍵盤）決定會不會補送，所以時有時無；
  華為小窗切換若沒有 inset 變化就一直停在舊尺寸。
- Flutter 3.41.2 起修正：`[CP-stable] Ensure resize listener is not added if content sizing is not turned on`（flutter/flutter#182320，2026-02-17）；3.41.3–3.41.5 都是 hotfix。
  時間線也吻合：content sizing 於 2025-12-08 進主線、隨 3.41.0 發布；上游 1.14.0（2026-02-14）升到 3.41.0、1.15.0 升到 3.41.1，就是回報者說「r0 某版之後」的時間。
- 修法：CI 與 `.fvmrc` 改用 Flutter 3.41.5（3.41 系列最後一個 hotfix，含上述修正）。App 程式碼不需要改；診斷日誌保留，供實機確認。

### 21.4 這一輪同時加入的診斷（保留）

- Android（`MainActivity.kt`）經 `kzs.th000.tsdm_client/windowChannel` 送到 Dart 記錄：`configurationChanged`／`multiWindowModeChanged`／`pictureInPictureModeChanged`
  （螢幕 dp、方向、密度）、`flutterViewLayout`（FlutterView 排版尺寸、visibility）、`surfaceCreated`／`surfaceChanged`／`surfaceDestroyed`（繪圖表面尺寸），
  每筆都附視窗 decor 尺寸、display 尺寸與是否多視窗。
- Dart（`lib/utils/window_events.dart`、`app.dart`）：`didChangeMetrics` 時記 `view metrics`（physical、dpr、logical、鍵盤高度、padding），下一幀後再記一行
  `frame painted`；回前景時再記一次。鍵盤動畫只記出現／消失，不記每一步（`ViewMetricsLogGate`）。
- 讀 log 的判法（尺寸變化後）：
  1. 沒有 `configurationChanged`／`flutterViewLayout`、`view metrics` 也沒變 → 系統沒把新尺寸給 App（OEM 視窗管理）。
  2. 有 `flutterViewLayout` 新尺寸但沒有 `view metrics` 新尺寸 → engine 端沒把 metrics 送進 framework。
  3. `view metrics` 與 `frame painted` 都是新尺寸、畫面卻仍是舊的 → framework 已重排並出幀，卡在渲染／合成層（Impeller、驅動、SurfaceFlinger）；
     下一步試 `io.flutter.embedding.android.ImpellerBackend=opengles`（或關 Impeller）的對照包。
  4. `surfaceChanged` 尺寸與 `flutterViewLayout` 不一致 → SurfaceView 沒跟上，考慮 TextureView 模式（`getRenderMode`）。

### 21.5 驗收

- `test_077`：事件格式化、metrics 行、記錄閘門（鍵盤出現／消失才記）。
- 模擬器（AOSP 14，docker，arm64 轉譯）：3.41.1 建的 debug 包跑 8 輪「旋轉→小窗→縮小→放大」失敗 2 輪；換 3.41.5 重建後同樣迴圈 8 輪全部正常，verbose 嵌入層日誌裡沒有再出現 `Resize was in response to the engine resizing the view`（3.41.1 那輪 8 個日誌有 4 個出現、共 9 次）。
- 實機：回報者裝 3.41.5 建的測試包重做平板的小窗／全螢幕／回覆與手機的橫豎切換；若仍出現，匯出日誌依 §21.4 判法看是哪一層。

### 21.6 第二輪：手機旋轉過場露黑（2026-09-10 下午）

**回報**：PR #51（Flutter 3.41.5）之後，鴻蒙 2 平板沒再出現；鴻蒙 4.2 手機旋轉**完成後**排版正確，但**過場**異常，豎轉橫最明顯；同一支手機上另一個 Flutter App（Kazumi）的旋轉沒有問題。
附新影片（外拍，60 fps）與日誌 `log_1789017760605.txt`。

**日誌**：四次旋轉都是 `configurationChanged` → 新尺寸的 `view metrics`（+25～40 ms）→ `surfaceChanged`／`flutterViewLayout` → `frame painted`（+35～55 ms），沒有再出現尺寸被吞掉；
`frame painted` 只代表 framework 出了一幀，不代表畫面已經顯示。

**影片逐格**（30 fps 取樣）：顯示方向切換後，系統的旋轉動畫把舊畫面截圖轉過去，截圖底下露出的是**黑色**（約 4～5 格，130～170 ms），之後才換成新方向的排版。
黑色不是視窗背景（`NormalTheme` 的 `windowBackground` 是 `?android:colorBackground`，淺色主題下是白的），而是 SurfaceView 的黑色背景層——新尺寸的第一個 buffer 還沒送出時露出來的東西。

**目前的繪圖設定**（master）：Impeller 預設開啟、後端由引擎依裝置選（Vulkan，不支援時 GLES）；`FlutterActivity` 預設 opaque → SurfaceView 繪圖；
`hardwareAccelerated=true`；`configChanges` 含 orientation／screenSize（不重建 Activity）；`NormalTheme` 淺色背景；core-splashscreen。manifest 沒有任何 Impeller／content sizing 旗標。

**對照 App（Kazumi，`Predidit/Kazumi` main）**：manifest 明確 `io.flutter.embedding.android.EnableImpeller=false`（Skia），其餘（theme、configChanges、adjustResize、hardwareAccelerated、SurfaceView）與本 App 相同；Flutter 3.47.2。
兩個 App 在同一支手機上的差異裡，與旋轉過場有關的只有繪圖後端。

**對照包（PR #52，只改一個變因）**：manifest 加 `EnableImpeller=false`，其他完全不動（Flutter 3.41.5 仍支援這個 opt-out：`FlutterLoader` 會加 `--enable-impeller=false`，Android shell 仍有 `android_surface_gl_skia`）。
模擬器確認：logcat 出現引擎的 opt-out 訊息、旋轉／freeform 縮放正常。請回報者在同一支鴻蒙 4.2 手機、同一個頁面、同樣的豎轉橫做對照。

**判讀**：
- 過場乾淨 → 變因是繪圖後端。下一步再做第二個單變因包 `ImpellerBackend=opengles`（保留 Impeller 只換 GPU API）決定正式修法：GLES 也乾淨就用 GLES，否則先用 Skia（Kazumi 的做法；Skia 在 Android 上是即將移除的 opt-out，之後要跟著 Flutter 版本重新評估）。
- 仍露黑 → 與繪圖後端無關，下一個單變因是 SurfaceView → TextureView（`getRenderMode`），再不行就是系統的旋轉動畫本身（同機其他非 Flutter App 對照）。


## 22. 版塊帖子列表的作者頭像（2026-09-10）

**需求**：版塊頁「置頂／帖子」列表裡，作者名字旁的圓圈顯示該作者的論壇頭像；維持原本的圓形大小與版面，沒有有效頭像或載入失敗時保留文字圓圈。

### 22.1 論壇端事實（實抓驗證）

- **列表本身沒有頭像**。`forum.php?mod=forumdisplay&fid=16` 的 49 個 `tbody` 裡，`div#threadlist` 一張 `<img>` 都沒有；作者資訊只有
  `<td class="by"><cite><a href="home.php?mod=space&uid=UID">名字</a></cite>`。所以頭像網址只能由 UID 生成，論壇自己也是這樣做的。
- **論壇自己的規則**：`static/js/common.js` 的 `loadAvatar()`——UID 補零到 9 位，切成 3／2／2 三層目錄，檔名是最後兩位，
  `size` 預設 `middle`，網址前綴取自 `DEFAULTAVATAR`（`./data/avatar/noavatar.svg` → `./data/avatar/`），載入失敗時 `onerror` 換成預設頭像。
  也就是 `data/avatar/${uid[0:3]}/${uid[3:5]}/${uid[5:7]}/${uid[7:]}_avatar_${size}.jpg`。
- **與帖子頁一致**：帖子頁對「上傳過頭像」的用戶輸出的正是同一個網址（實測一位有上傳頭像的作者，樓層的 `data-src` 是
  `./data/avatar/…_avatar_middle.jpg`，經 `prependHost()` 後與本次生成的字串完全相同），所以列表與帖子頁共用同一筆頭像快取，不會重抓。
- **三種尺寸**：`small` 48×48（約 2 KB）、`middle` 140×140（約 20 KB）、`big` 200×200。選 `middle`：與帖子頁同一份快取，且列表圓圈為 40 dp，
  高密度螢幕上要到 120 px。
- **頭像外鏈**：TSDM 的頭像可以填外部網址（`home.php?mod=spacecp&ac=avatar`，欄位 `headedit`）。這種用戶論壇端沒有檔案，生成的網址回 404；
  論壇自己的頁面同樣會 404 再由 JS 換成預設頭像。實測事務所版第 1 頁（含置頂）45 位不重複作者：20 位有上傳頭像（載入成功，共 749 KiB）、25 位回 404（抽驗其中 8 位，一半是外鏈頭像、一半根本沒設）。
- 沒有批次查頭像的端點；要拿到外鏈頭像只能逐位開個人頁，一頁列表會多出數十個請求，因此不做。

### 22.2 App 端行為

- `avatarUrlOfUid()`（`lib/constants/url.dart`）依上述規則生成網址，UID 不是正整數（匿名、已註銷、只有 `username=` 的連結）時回 null。
- `NormalThread.fromTBody` 把它填進作者的 `avatarUrl`；置頂帖走 `StickThread.fromTBody` → 同一份解析，所以兩個分頁一致。
  卡片本身沒有改動：`HeroUserAvatar` 照舊拿 `author.avatarUrl`，載入、快取與失敗時的文字圓圈都是既有機制，點擊行為不變。
- `ImageCacheProvider.getOrMakeCache`：使用者頭像抓取失敗時，改用該使用者名下已快取的頭像（`UserAvatar` 表以 username 為主鍵，
  本來就是「一旦快取過，全 App 都能用」的設計）再退回文字圓圈。網路仍然先試，快取只在抓不到時補位，所以換過頭像的用戶不會被舊圖卡住；
  外鏈頭像的用戶只要 App 在別處看過，列表也顯示得出來。
- 回退成功時把「這個網址在伺服器上沒有檔案」記在記憶體裡（`_avatarWithoutFile`，網址 → 使用者名稱），之後同一個網址直接用該使用者已快取的頭像，不再問伺服器。
  **這一段是必要的**：頭像送達時元件會 `evict()` 自己的圖片再載入一次，沒有這個記錄的話每次重新載入都會再打一次 404，卡片一進一出就無限重複
  （審查時用「移除卡片再顯示」的測試量到同一個網址被請求 6 次）。記錄只存在記憶體：重開 App 會再試一次，而且每次都解析成當下快取的頭像，
  不會把使用者換過的新頭像擋在舊圖後面；清除圖片快取時一併清掉；`force` 重新下載不受影響。
- 結果：每位作者最多一次圖片請求，之後走快取；沒有頭像的作者在一次執行期間只會得到一次 404（1.2 KB 的錯誤頁），與瀏覽器開同一個版塊的行為相同。

### 22.3 未改動

- 搜尋結果（`SearchedThread`，X5 版面有 uid）、最新回覆（`LatestThread`，只有 `username=` 連結）、我的帖子（`MyThread`，同樣沒有 uid）維持原狀。
- 沒有改頭像圓圈的大小、版面與點擊行為。

### 22.4 驗收

- `test/regression/test_078_thread_card_author_avatar_test.dart`：網址生成規則與無效 UID 的守衛；去識別化樣本
  `test/data/forum_thread_list_authors_x5.html` 解析後兩位有 UID 的作者拿到對應網址、匿名那列沒有頭像（不會借用別人的）；
  卡片把網址交給頭像元件、每位作者只請求一次、沒有頭像的作者留著文字圓圈、沒有 UID 的作者完全不發請求；
  已快取的外鏈頭像在生成網址 404 後仍然顯示；**卡片移除再顯示三輪，沒有檔案的那個網址仍然只被請求一次**（拿掉記錄後這條會失敗，量到 6 次），
  完全沒有頭像的作者同樣只請求一次（那條路徑不會 evict，靠 Flutter 的圖片快取）。
- 桌面實測：Linux 建置跑起來後開版塊列表確認頭像、捲動與快取。

## 23. 一般投票帖（GitHub #41，2026-09-14，PR #63）

### 23.1 論壇端事實（測試帳號實抓，fixture 去識別化：uid 1000、formhash XXXXXXXX）

- 帖子頁第一樓的 `form#poll`：`method="post"`，`action="forum.php?mod=misc&action=votepoll&fid=…&tid=…&pollsubmit=yes&quickforward=yes"`。
  選項在 `td.pvt`，輸入欄位 `input[name="pollanswers[]"]`，單選是 `radio`、多選是 `checkbox`；`.pinf` 是摘要（「多选投票: ( 最多可选 2 项 ), 共有 N 人参与投票」），
  `.ptmr` 是截止／剩餘時間；表格最後一列是提交按鈕 `#pollsubmit` 與說明（「投票后结果可见」「公开投票」）。
- 已投票的頁面：每個選項下多一列 `.pbg` 結果條與百分比／票數，最後一列是「您已经投过票，谢谢您的参与」，另有 `pollshare_box`（複製投票結果的 BBCode，App 忽略）。
- 訪客頁 `form#poll` 仍在，但提交鈕與說明不同：未登入一律視為需登入，登入後沒有權限才是「沒有投票權限」。
- 表單提交後論壇用 `quickforward` 轉址回帖子頁。POST 的回應不能當成功依據：桌面的 dart:io 不跟 302，Android 轉接器會跟到帖子頁，而帖子頁又可能是防採集驗證頁。
- fixtures：`poll_multiple_x5.html`（多選、未投）、`poll_voted_x5.html`（已投、含結果）、`poll_guest_x5.html`。

### 23.2 App 端行為

- `parseForumPoll`（`lib/features/poll/models/forum_poll.dart`）只接受符合上述結構的表單：action 必須是 https 同源、路徑 `/forum.php`、`mod=misc&action=votepoll`、tid 是整數、
  query 只允許 `mod／action／fid／tid／pollsubmit／quickforward`、`method=post`、有 formhash、選項 id 都是整數且數量與輸入欄位一致、有 `#pollsubmit`；其餘一律 `unsupported`，卡片只給瀏覽器入口。
  可選上限：單選＝1，多選取自摘要「最多可选 N 项」，抓不到就是 unsupported。
- `PollCubit`／`PollRepository`：卡片自己用 `forum.php?mod=redirect&goto=findpost&pid=` 再 GET 一次帖子頁，並核對頁面 `discuz_uid` 與目前帳號；formhash 只留在記憶體。
  提交只送一次 POST（`pollanswers[0..n]` 索引形式、字串 Map，Android 的 Kotlin 轉接器與桌面 Dio 都能編碼），POST 回應不看，之後一定再 GET 一次以論壇狀態為準；
  GET 失敗顯示「未能確認」並只提供讀取重試；切換帳號立即清空選項、結果與表單，舊請求丟棄。
- 卡片（`lib/widgets/card/poll_card.dart`）：單選 `RadioGroup`、多選 `CheckboxListTile`，到上限後其他選項變灰；提交鈕只在選了合法選項時可按；已投／已結束／需登入／無權限／不支援各一句話；保留「在瀏覽器開啟」。兩套帖子閱讀頁共用同一個卡片。
- 防採集攔截器（`antitheft_interceptor.dart`）從這一輪起只重送 GET／HEAD，表單 POST 收到驗證頁不再複製重送。9/15 追補（PR #67）：這種情況改成拒絕並帶 `AntitheftChallengedRequestException`，
  呼叫端走自己的錯誤提示，不再拿到驗證頁的 HTML。

### 23.3 驗收

- `test_083`：真實 fixture 的上限、隱藏結果與公開投票說明；已投頁只顯示論壇給的結果；訪客與無權限的區分；封閉／不支援表單 fail closed；單選替換；Android 字串 Map 與桌面表單編碼；
  重複提交只發一個 POST；POST 收到驗證頁不重送、由後續 GET 決定是否確認（GET → POST → GET → GET）；逾時 POST 不重試；刷新失敗只給 GET 重試；帳號切換丟棄舊回應；session 失效回登入狀態；
  widget 測試驗上限提示與提交鈕狀態。`test_086`（PR #67）：GET 重送一次、POST 拒絕且只發一個請求、拒絕後同主題 GET 仍能解驗證。
- Windows 實機（Codex）：上限、取消選取、提交鈕狀態。**Android 尚未實機操作**；整合分支的 Android 測試包（run 34893411443）不含 `955adf00` 的重送修正，發版前要從 master 重建。

## 24. 活動總覽（GitHub #42，2026-09-14，PR #62）

### 24.1 論壇端事實

- 論壇首頁 `forum.php` 的「活动专区」分區說明（`p.xg2`）裡是活動連結。真實 HTML 在 `p.xg2` 裡又巢狀了一個 `<p>`，HTML parser 會提前關閉外層 `<p>`，
  所以連結散落在 `.xg2` 之後的兄弟節點，直到下一個一般 `<p>`（「子版块:」「版主:」）為止。2026-09-15 實抓有 17 個活動連結。
- fixture：`activities_home_x5.html`（去識別化：版主與最新回覆的帳號名改成 Alice…Ivan，PR #66）。

### 24.2 App 端行為

- `parseForumActivities`：找 `h2 a` 文字是「活动专区／活動專區」的區塊，從 `p.xg2` 起沿兄弟節點收集 `a[href]`，排除子版塊、版主與最新回覆；
  只接受 http(s)、有 host、沒有 userinfo 的網址；保留論壇順序，不推定活動是否仍有效、不猜截止日。
- `ActivitiesPage`（首頁右上角行事曆圖示）：用 `ForumHomeRepository.fetchHomePage(force: true)` 重新抓首頁；帖子／版塊連結走 App 內路由，其他交給外部瀏覽器；
  有載入、空列表、重試與下拉重新整理；繁中／簡中／英文。

### 24.3 驗收

- `test_082`：真實 fixture 17 條與順序、排除版主與子版塊、共用的首頁文件不被改動；合成 HTML 的不安全網址被排除；空文件；頁面的載入／空狀態／重試次數。
- Windows 實機（Codex）：清單、點開活動帖、返回、重新整理。Android 尚未實機操作。

## 25. 勳章中心（GitHub #43，2026-09-14，PR #64）

### 25.1 論壇端事實（測試帳號實抓，去識別化）

- 目錄頁 `plugin.php?id=dsu_medalCenter:memcp`：分類在 `h3.tbmu a`（`typeid=`），分頁在 `.pg`（`a.prev`／`a.nxt`，`strong` 是目前頁）；
  勳章列表 `ul.mdl > li.pns`，圖片 `img#mc_medal<ID>`，名稱 `p.mtn`，取得方式在 `span`；每枚勳章另有獨立的 hover 詳情節點 `#mc_medal<ID>_menu`，
  內含 `.title`、`.desc` 與有效期、勳章價格（可多種積分、「并且」條件）、申請條件；帳號不符資格時有 `.dsu_medal_unmet`；空分類是 `.emp`；沒有權限時是 `#messagetext`。
- fixtures：`medal_catalog_x5.html`、`medal_page2_x5.html`、`medal_category2_x5.html`、`medal_guest_x5.html`。

### 25.2 App 端行為

- `medalCatalogUrl` 只放行同源 `plugin.php?id=dsu_medalCenter:memcp` 加 `typeid`／`page`（正整數）的網址；apply、購買、管理等動作網址一律拒絕，瀏覽器按鈕只開目前的目錄頁。
- `parseMedalCatalog` 不執行 script，直接解析列表與 hover 詳情；價格或取得方式缺少就顯示「未提供」，不視為免費。圖片沿用 `CachedImage` 與失敗占位。
- `MedalCenterCubit`：只有 GET；generation＋uid 雙重檢查丟棄舊回應；伺服器回的 uid 與目前帳號不符顯示失敗；登入帳號卻拿到訪客頁 → 「登入已失效」入口。
- 入口：個人資料頁的「勳章中心」列。9/15 追補（PR #68）：只在自己的個人頁顯示，與「我的成就」一致。

### 25.3 驗收

- `test_084` 9 案：真實分類／分頁、管理員頒發／人工審核／積分購買、多種價格與有效期、未知欄位、安全導航、帳號切換、session 失效、手機寬度的失敗重試與圖片失敗。
- Windows 實機（Codex）：入口、圖片、切換分類、展開有效期與條件、下一頁保留分類並回到頂端。Android 尚未實機操作。

## 26. 成就查閱（GitHub #44，2026-09-14，PR #65；#44 保持開啟）

### 26.1 論壇端事實

- `plugin.php?id=tsdmtitle:achi`：登入後 `#ct .bm_h h2` 是「成就列表」，`.bm_c` 只有 `p.emp`「暂无成就」；分類列只有「全部」；訪客回「尚未登录」。
  三個授權測試帳號結果相同（2026-09-15），詳見 `doc/achievements-observations.md`。
- fixtures：`achievements_empty_x5.html`、`achievements_guest_x5.html`；測試裡的非空資料是合成內容，只驗證唯讀回退。

### 26.2 App 端行為

- `parseAchievementPage`：找到「成就列表」區塊才算辨識成功；`.emp` 是「暂无成就／暫無成就」且沒有其他內容 → 空狀態；其他文字內容以純文字保留
  （`achievementText`：略過 script、隱藏節點與表單控制項，`<progress>` 保留 value／max，連結與按鈕只當文字）；找不到區塊時顯示 `#messagetext` 的訊息。不推算百分比、不猜完成狀態。
- `AchievementsCubit`：固定網址、只有 GET；未登入直接顯示需登入；回應的 uid 與目前帳號不符顯示失敗；切換帳號立即清空並丟棄舊請求。
- 入口：自己的個人資料頁右上角獎杯圖示；獎勵領取保留瀏覽器。

### 26.3 驗收

- `test_085` 9 案：真實空頁與訪客回應、缺少進度、唯讀內容、登入失效、身分不符、A→B→A 切換、舊回應覆蓋防護、手機寬度重試。
- Windows 實機（Codex）：入口與真實的「暫無成就」。結構化的完成狀態與篩選要等論壇有資料再驗，所以 #44 不關。

## 27. Windows 系統匣圖示與右鍵選單（GitHub #59 → PR #61，2026-09-14）

### 27.1 來源與平台事實

- 原始實作來自 Qing-Novel 的 PR #59（37 個提交），Codex 以 PR #61 接手補穩定性修正後合併。依賴 `tray_manager ^0.5.3`：它的 Linux 外掛以 pkg-config 連結 libayatana-appindicator3，
  所以 Linux 版多了執行期依賴 `libayatana-appindicator3-1`（README 已註明，PR #66）；macOS 外掛只是編進去，不使用。
- Windows 的 `TrackPopupMenu` 規則：選單擁有者視窗要先在前景，點外面才會收起；選單結束後要送一個 `WM_NULL`，下一次選單才不會一開就消失。
  tray_manager 只做了前者（`popUpContextMenu(bringAppToFront: true)`，擁有者是 runner 的頂層 HWND），後者在 runner `flutter_window.cpp` 的 `WM_EXITMENULOOP` 補上。

### 27.2 App 端行為

- `TrayHelper`（`lib/utils/tray_helper.dart`，只在 Windows 初始化，失敗只記日誌不影響啟動）：圖示從 assets 複製到暫存目錄；
  選單是目前帳號（不可點）、歷史、收藏、管理帳戶、結束程式；文字跟著 UI 語言（`App.build` 注入翻譯）與登入帳號更新。
- 左鍵：還原並聚焦視窗。選單選頁面：先還原聚焦再 `pushNamed`；根 Navigator 有對話框（`PopupRouteObserver`）時只喚回視窗，不跳頁也不退出；還原途中出現對話框也會再檢查。
  9/15 追補（PR #68）：目前最上層已經是該頁時不再疊一層。
- 結束程式：先移除托盤圖示，再走既有 `exitApp()`（關閉資料庫後 `exit(0)`）；退出中再點一律忽略。標題列的 X 仍是直接退出（`SetQuitOnClose(true)`），不縮到托盤。

### 27.3 驗收

- `test_080`（13 案）：初始化失敗的清理與重試、並行初始化、翻譯與帳號更新、選單更新錯誤隔離、右鍵帶 bringAppToFront、左鍵還原順序、dispose、對話框遮罩、
  還原途中出現對話框、退出順序與競態、同頁不疊層。`test_081`（5 案）：`PopupRouteObserver` 的 push／pop／remove／replace。
- 維護者以 PR #61 的 Windows 測試包實機操作沒有問題後合併。

## 28. Windows 訊息提醒與通知彈窗（PR #70 → 接手 PR，2026-09-15）

### 28.1 來源與平台事實

- 原始實作來自 Qing-Novel 的 PR #70（15 個提交，Win10／Win11 實測：視窗顯示與最小化時自動抓取、手動抓取都會彈窗＋提示音，點通知可跳到訊息中心）。
  維護者審查後接手：補啟動保護、拿掉會印訊息內文的日誌、還原與功能無關的 `AutoNotificationCubit` 改動（時間界線問題另開 #71）。
- 通知走 `flutter_local_notifications` 的 Windows 實作（`flutter_local_notifications_windows`）。未打包成 MSIX 的桌面程式要在 `initialize` 提供 `appUserModelId`
  與固定的 `guid`（外掛以此在 HKCU 註冊通知啟動器；guid 一旦發布不能再改），toast 才不會被系統丟掉；`iconPath` 要是絕對路徑，沿用托盤複製到暫存目錄的
  `tsdm_tray.ico`。提示音只能用系統預設音（`WindowsNotificationSound`，目前 `im`）：自訂 mp3／wav 需要 MSIX 的 `ms-appx://`。

### 28.2 App 端行為

- `main.dart`：Windows 才初始化，整段包在 `try … on Object` 裡，失敗只寫日誌不影響啟動（與托盤相同；`rootBundle.load` 丟的是 FlutterError，`on Exception` 接不到）。
  `appName` 用目前語言的 App 名稱，與視窗標題一致。
- `show.dart`：`showLocalNotification` 在 Android 與 Windows 都會發；Windows 帶 `WindowsNotificationDetails(audio: preset im)`。日誌只記 id／channel／enabled 與資料型別，
  **不記標題與內文**（匯出日誌會貼到 issue）。
- `callback.dart`：點擊通知先同步把 payload 送進 `localNoticeStream`（既有 #14 邏輯），桌面再依序 `restore`（僅最小化時）／`show`／`focus` 把視窗叫回來；
  視窗操作失敗只寫日誌，不影響跳頁。
- `NotificationInfoRepository.updateAutoSyncInfo` 的平台閘門放行 Windows。Linux／macOS 仍不發通知。

### 28.3 驗收

- `test_053`：通知細節含 Windows 預設提示音。`test_073`：桌面點擊通知會還原／顯示／聚焦視窗且 payload 先送出；視窗操作失敗時 payload 仍送出、不丟例外。
- Windows 實機：Qing-Novel 已測 PR #70 版本；接手版本待維護者用 Test build 再確認一次彈窗、提示音、最小化時點擊還原。

## 29. 自動抓取通知的時間界線改用論壇時鐘（GitHub #71，2026-09-15）

### 29.1 事實

- 通知、私訊、公共訊息的時間由論壇的時鐘蓋章，精度到分鐘；抓取用含下界（`timestamp` 秒）。原本三處都用**裝置時鐘**推進界線：
  `AutoNotificationCubit` 與一鍵同步寫「抓取開始的整分鐘」，`NotificationBloc` 寫最新訊息時間（只往前）。
- 裝置時鐘快於論壇時，「抓取開始的整分鐘」會超前論壇時間，之後論壇在這段差距內蓋章的訊息小於界線，下一輪含下界的抓取不會回傳，訊息就漏了。
  桌面電腦時鐘不同步比手機常見，Windows 版有通知後風險變高。
- 論壇每個回應都帶 HTTP `Date` 標頭（論壇時鐘）。

### 29.2 App 端行為

- `lib/features/notification/utils/fetch_bound.dart`：`serverTimeOf(headers)` 解析 `Date`（壞掉或缺少回 null）；`nextFetchBound(startedAt, serverTime)`
  有論壇時間時＝論壇時間換成本地時區、截到整分鐘、**再減一分鐘**（`Date` 是頁面產生完才寫的，頁面產生期間蓋章的訊息可能還在前一分鐘；多抓的副本照舊由
  `freshNotifications` 對照儲存過濾），沒有時＝原本的裝置開始整分鐘。
- `NotificationRepository.fetchNotificationWith` 回 `(info, serverTime)`，`serverTime` 取三個頁面回應裡最早的 `Date`；`fetchNotificationV2` 回 `serverTime`。
  `AutoNotificationCubit` 與一鍵同步都改用 `nextFetchBound`。cubit 的寫入刻意**不做「只往前」**：裝置時鐘曾經快過而存下未來的界線時，只有依論壇時鐘寫回才能自我修復。
- `NotificationBloc` 記最新訊息時間的邏輯不變。

### 29.3 驗收

- `test_087`：純函式（論壇時間優先於超前的裝置時鐘、UTC 標頭換本地時區、缺標頭退回裝置時間、`Date` 解析與壞值、取最早）；repository 回三頁中最早的 `Date`、
  沒有標頭時為 null；cubit 一輪自動抓取後儲存的界線＝論壇時鐘減一分鐘（裝置快 5 分鐘的情境）、沒有標頭時＝裝置開始分鐘；一鍵同步同規則。
- 實機：把系統時鐘調快數分鐘，另一帳號發私訊，下一輪自動抓取要有通知。

## 30. Android 內部版本號（versionCode）規則（PR #70 回報，2026-09-15）

- `android/app/build.gradle`：分包 apk 的 versionCode ＝ pubspec 版本號 ×10 ＋ ABI 碼（x86_64 1、armeabi-v7a 2、arm64-v8a 3，上游為 F-Droid 政策所加）；
  universal apk 原本沒有套用，只有原始號碼（1.24.0 是 74），從 1.23.0 的 arm64 分包（733）換裝 universal 會被 Android 當成降版。
- 改法：universal（沒有 ABI filter 的輸出）＝ ×10 ＋ 9，永遠高於同一版的分包，下一版的分包（×10＋2／3）又高於它，所以從哪種包升級到哪種包都是升版。
  同一版內從 universal 換回分包仍是降版，這是刻意的（沒有理由這樣換）。
- Release 頁的 `tsdm_client-universal.apk` 改由 release workflow 的 Android job 產生並上傳（`app-release.apk`），不再本機手工建；1.24.0 的 universal 已用 `--build-number 749` 重建替換。
- App 內「偵測最新版本」比的是 pubspec 的號碼（`version.json` 的 `versionCode` 對 `appVersion` 的 `+N`），與 apk 實際的 versionCode 無關，不受此規則影響。
- 驗收：本機 `flutter build apk --release` 三個輸出的 versionCode 分別為 ×10＋9、×10＋3、×10＋2；下一次發版 Release 頁自動出現 universal apk。

## 31. 編輯剛發出的樓層後帖子頁不刷新、私訊送出後不顯示（GitHub #76，2026-09-16）

### 31.1 回報與日誌判讀

- 回報者在官方水樓回帖後立刻編輯那則回帖，儲存後帖子頁沒有刷新（PR #35 的功能）；同一份日誌裡稍後另一帖的編輯有刷新。
- 日誌對照：兩次編輯都是「POST → 約 1 秒後鍵盤收起 → 離開 /editPost」，即編輯頁都是成功後自動返回；但第一次返回後**沒有**任何 `build client`／`save thread visit history`，
  第二次返回時緊接著就有。也沒有 `failed to post edited post data`，所以不是上傳失敗，而是返回後的 `ThreadJumpPageRequested` 根本沒送出。

### 31.2 根因

- `PostList` 用 `KeyedSubtree(key: _initialPostKey)` 只包住 `initialPostID` 那一張卡片（給 scroll hold 找 render object 用）；回帖後 `_ThreadPageState` 把 `_scrollToPidOnReload`
  設成新樓層的 pid 再重載，所以**剛發出的那一樓**帶著這個 key；下一幀 `_scrollToPidOnReload` 就被清成 null（`addPostFrameCallback`）。
- 之後帖子頁任何一次重建（編輯頁彈出鍵盤造成的 MediaQuery 變化就夠了）都會讓那一樓失去 key。對 Flutter 來說加／減 `KeyedSubtree` 是結構變化，該樓的 element 被丟掉重建，
  原本開啟編輯頁的那個 `_PostCardState` 已經 unmounted。
- `PostCard` 的編輯流程在 `await pushNamed` 之後檢查 `context.mounted` 才 `context.read<ThreadBloc>().add(ThreadJumpPageRequested)`：mounted 為 false 就靜靜略過。
  只有「回帖後立刻編輯那則回帖」（或從通知進來的目標樓層）會踩到，因為只有這些卡片帶 key，符合回報者「編輯發過的帖子」的描述。

### 31.3 App 端行為

- `post_card.dart`：開啟編輯頁**之前**先取好 `ThreadBloc`、`onEdited` 與樓層頁碼；返回 `true` 後只要 bloc 沒關閉就送 `ThreadJumpPageRequested`，不再依賴卡片自己的 context。
  帖子頁已經離開（bloc 已關）時不送，並各記一行 debug 日誌（`post X edited, reload page N`／`... thread page gone, skip reload`），日後日誌可直接看到。
- `post_list.dart` 補註解說明 key 切換會重建卡片，卡片內跨 async gap 的流程不能依賴自己的 context。
- 私訊（回報者順帶要求）：對話頁送出成功後重新抓對話並滾到最新一則；聊天記錄頁送出成功後重載最新一頁，`ChatHistoryBloc` 對 `page == null` 改成取代列表而不是追加（否則同一批訊息會重複）。
  兩頁在重載期間保留現有訊息，不再閃整頁轉圈。
- 對話頁 `ChatBloc` 只有一種抓取，以最後一次請求為準（generation 計數）：先發出但較慢回來的舊刷新不會把舊內容蓋回去、讓剛送出的訊息消失（PR #81 審查時發現）。
- 聊天記錄頁 `ChatHistoryBloc` 有「刷新最新頁」與「載入舊頁」兩種，不能共用最新勝出：改成事件**排隊依序處理**（`asyncExpand` 的 sequential transformer，沒有新依賴），刷新期間要求的舊頁會等刷新套用後才發出請求並追加。
  審查時重現過：送出後刷新中又向上載入舊頁，刷新被當成過期丟掉，剛送出的訊息看不到。

### 31.4 驗收

- `test_1540` 新增「編輯期間卡片被重新 key 仍會重載該頁」（拿掉修正會失敗：沒有任何事件），原「帖子頁已離開」案改成真的關閉 bloc，仍不重載且無例外。
- `test_089`：對話頁送出後再抓一次對話且新訊息出現在畫面上；送出前扣住一個較慢的刷新、送出後放行，新訊息仍在（拿掉 generation 守衛會失敗）；聊天記錄頁刷新扣住時要求載入舊頁，舊頁的請求要等刷新回來才發出、最後列表＝含新訊息的最新頁＋舊頁（併行處理會失敗）；`ChatHistoryBloc` 重載最新一頁時取代列表。
- 實機：回帖後立刻編輯該樓、儲存，帖子頁應刷新並停在該樓；私訊送出後應立刻看到自己的訊息。

## 32. 兩台裝置同一帳號時提醒紅點互相消掉（GitHub #79，2026-09-16）

### 32.1 論壇端事實與日誌判讀

- Discuz! X5 的提醒只有一個「新」標記，渲染成 `dd.ntc_body` 的粗體樣式；提醒頁**被列出一次**就被論壇清掉（`notice_v2.dart` 的註解與 test_016 樣本）。
  App 每分鐘的自動抓取就是一次列出，所以兩台裝置登入同一帳號時，誰先抓到，論壇就把那則提醒標成已讀，另一台第一次看到時已是已讀。
- 回報者的兩份日誌：Windows 13:08:32 抓到 22 則（server hint notice=2），Android 13:08:49 才抓到同一批的 2 則新提醒，論壇已渲染成已讀 → Android 存成已讀、沒有紅點；
  反過來也一樣。這與有沒有點進提醒頁無關，背景抓取就會發生。
- 私訊不受影響：論壇對私訊是「打開對話才算讀過」（`newpm` 留在列表上），本來就跨裝置一致。公共訊息 App 一直當首次出現＝未讀。

### 32.2 App 端行為

- `reconcileNoticeReadState` 多一個 `since`（這次抓取用的含下界，秒；裝置沒有存過界線時為 null）：
  - 本機**第一次出現**且 `timestamp >= since` 的提醒 → 一律未讀（對這台裝置是新的，論壇的標記不可信）。
  - `since == null`（裝置第一次抓取，回三天內歷史）→ 照論壇標記，避免全新安裝把歷史全部變未讀。
  - 已存過的副本 → 維持原本規則（保留本機標記；論壇副本較新才重新變未讀）。
- 界線由 `NotificationInfoStateSuccess.since` 帶進 `NotificationBloc`，一鍵同步走同一個 `persistFetchedNotification(since:)`。
- 這與推播的 `freshNotifications`（首次出現＝新訊息）終於一致：之前 Windows 一邊彈「22 則新提醒」一邊把其中 20 則存成已讀。
- **代價**：手機整天在背景抓、電腦晚上才開時，電腦會把這段時間的提醒全部顯示成未讀，即使手機上都看過；提醒頁有「全部標為已讀」可一次清掉。
  這是「各裝置各自記」的必然結果，論壇沒有任何介面能告訴 App「在另一台看過了」。若之後有人偏好跟隨論壇，可再加設定。
- 首頁標頭的 unread hint（`applyServerHint`）只會往上加，不會把本機的未讀壓成 0，不用改。

### 32.3 驗收

- `test_016`：原「首次出現照論壇標記」改為「沒有界線時照論壇標記」，新增有界線時首次出現＝未讀、已存副本不受界線影響。
- `test_088`：同一儲存體先做第一次抓取（無界線：粗體的未讀、非粗體的已讀），存界線後第二次抓取拿到論壇渲染成已讀的新提醒 → 存成未讀、舊副本標記不變、徽章計數 2。
- 實機：兩台裝置同帳號，A 先抓到再進提醒頁，B 之後抓取仍要看到紅點；B 查看後只有 B 消掉。

## 33. Android 後台訊息接收（PR #80 → 接手 PR，2026-09-16）

### 33.1 來源與平台事實

- 原始實作來自 Qing-Novel 的 PR #80（第三版，30 個提交，Win/Android 實機測過）。審查發現：前景推播被改成分鐘級時間戳去重（同一分鐘第二則不推）、登入 cookie 明文複製到
  SharedPreferences、背景 isolate 重寫一套抓取（裸 HttpClient、寫死 UA、不解 `_dsign`、不走 proxy）、整檔關 lint、無測試。維護者接手：保留其提交，衝突處以 master 為準，
  再以下列設計重做。
- `flutter_background_service`：前景服務（specialUse 型別，Android 15 對 dataSync 有每日 6 小時上限，specialUse 沒有）跑一個獨立的 Flutter isolate，沒有 Activity。
  App 的 Kotlin HTTP client 掛在 `MainActivity.configureFlutterEngine` 的 method channel 上，背景 isolate 拿不到，所以背景一律用 dart:io 的 `IOHttpClientAdapter`
  （`SettingsRepository.buildDefaultDio(nativeHttp: false)`）。
- 外掛的 boot receiver 依 `autoStartOnBoot` 決定開機是否啟動服務；開關開＝true、關＝false（切換時重新 `configure`）。

### 33.2 App 端行為

- 設定 `enableBackgroundMessageService<bool>`（預設 false，存在資料庫的 settings 表）。設定頁「行為」多一個開關；寫入走 `SettingsRepository.setValue`（先落庫再啟服務，
  服務啟動時讀的就是新值）。開關與自動同步間隔的變更都經 `BackgroundSyncController.applySettings`（App 層唯一實例，`main.dart` 註冊進 getIt，開機啟動與設定頁都用它；
  審查 #83 第四輪：每個設定頁自己 new 一個控制器，離開再進來就丟了佇列、最後請求與「停止未確認」三個狀態，跨頁關→開競態照舊）→ `apply`：該跑（開關開且間隔＞0）→ `configure(autoStartOnBoot: true)`、沒在跑就啟動、再
  `invoke('settingsChanged')`；不該跑 → 停止並 `configure(autoStartOnBoot: false)`。結果是 `BackgroundSyncApplyResult`（running／stopped／failed／superseded）：`failed`（該跑卻起不來，含外掛呼叫丟例外）
  → `applySettings` 回滾開關為 false（開機啟動失敗也回滾），設定頁只負責提示，畫面不會顯示一個不存在的服務。審查（#83）指出的兩點就在這裡：間隔從「從不」改回定時要真的重啟已自停的服務；啟動例外也要回滾。
- 請求排隊、只有最後一個算數（審查 #83 第二輪）：停止與啟動都要輪詢外掛直到服務真的消失／真的起來，中間一個請求進來會看到「還在跑」。快速關再開時，「開」的請求看到服務仍在
  （其實正在停），只送了 `settingsChanged` 就回報成功，接著停止完成——開關開著、服務卻停了。`apply` 現在等前一個請求做完才做；輪到自己時已有更新的請求就跳過，
  做完時已有更新的請求則結果作廢，兩種都回 `superseded`，設定頁對它不回滾也不提示，由最後一個請求把服務帶到設定顯示的狀態。`stopBackgroundSyncService` 改回傳是否真的停了，沒停記 warning。
- 停止逾時要記住（審查 #83 第三輪）：停止等了 5 秒外掛仍回報在跑（或停止呼叫丟例外）→ 結果是 `stopping` 不是 `stopped`，控制器記 `_stopPending`。之後的「開」不能相信「還在跑」——
  那可能是正在消失的舊實例，通知它重讀只會回報成功、服務接著消失——所以先再要求停止並等到真的消失才啟動；仍停不掉 → `failed`（設定頁回滾開關並提示），不對垂死的實例送任何事件。
- 背景 isolate（`lib/features/background_sync/background_sync_service.dart`）：自己開同一個 sqlite（`connection/native.dart` 加 `PRAGMA busy_timeout = 5000`，兩個 isolate 同時寫時等鎖
  而不是丟 "database is locked"）、建 `StorageProvider`／`SettingsRepository`／`NotificationSyncAllRepository`，每一輪 `backgroundSyncTick`：
  1. 從資料庫讀開關、間隔、`loginUid`、`locale`（每輪重讀，isolate 之間沒有記憶體同步）。關 → 服務自停；間隔 0 → 服務自停；未登入 → 不抓。
     然後 `refreshBackgroundNetworkSettings`（審查 #83 第四輪）：isolate 自己的 `SettingsRepository.init()` 重讀全部設定（服務啟動時的快照在 App 改代理或重啟後就過期），
     `netClientUseProxy && useDetectedProxyWhenStartup` 時再叫 `ProxyProvider.updateProxy()` 向平台要系統代理（原本只 `registerSingleton(ProxyProvider())` 沒 update，
     `buildDefaultDio` 讀到空字串就不設 `findProxy`，背景直連）。讀不到（平台呼叫丟例外）→ 這輪不抓（`Skipped`），寧可不抓也不繞過使用者選的代理。
  2. `storage.refreshCookieCache()`（App 端登入／登出／切帳號後 cookie 快取才會跟上）。抓取回來後「帳號是否還在」改讀資料庫（`hasCookieOfUid`）而不是快取：
     抓取途中在 App 端移除帳號，服務的快取不會知道，讀資料庫才擋得住把已移除帳號的訊息存回去並推播（審查 #83 第 3 點）。
  3. `syncAll(accounts: [目前帳號])`：與「一鍵同步所有帳號」同一條路徑——同樣的 client（cookie、防採集、proxy、UA）、同樣的存庫與已讀調和、同樣的 `fresh` 判定。
  4. 抓回來後再讀一次設定（審查 #83 第四輪）：開關已關 → `Disabled`（服務自停）；`loginUid` 變了（抓取途中切帳號，舊帳號還在裝置上、`hasCookieOfUid` 擋不到）
     或間隔改成從不 → `Stale`：列已照「同步所有帳號」的規則存給那個帳號，但不推播、不發 `synced`——推播只有 `openNotification` 一種 payload，點開是目前帳號的訊息中心，
     舊帳號的私訊推出去就是導錯帳號。entry 端另外在推播前檢查 `stopping`：App 已要求停止就只存不推。
  5. 結果 `NotificationSyncResultSuccess.latest`（由共用的 `autoSyncInfoOf(fresh)` 算出，`NotificationBloc` 也改用它）不為 null 才推播；用 `showLocalNotificationWith`
     （同一個 channel、同一個 payload，點擊沿用既有的 #14 路由邏輯）。之後 `invoke('synced', {uid, 未讀數})`。
- 前景／背景並行寫入（審查 #83 第四輪，改在共用的 `persistFetchedNotification`）：
  - `StorageProvider.exclusively`：drift 的 `transaction` 是 deferred `BEGIN`，讀完才拿寫鎖，兩個連線可以都讀到舊副本、各自判 fresh、後寫的蓋掉先寫的新列。
    現在交易第一句是一個不改任何列的 `UPDATE notice … WHERE 0`，在讀之前就搶到 RESERVED 鎖；另一條連線的第一句立刻 "database is locked"，重試（50 ms × 最多 100 次）
    直到贏家 commit 後才讀，讀到的就是贏家寫的。`busy_timeout` 管不到這個情況（已持有讀鎖的 deferred 交易升級寫鎖時 sqlite 為避免死鎖直接回 BUSY），所以要自己重試；
    isolate 連線回來的是 `DriftRemoteException`，`isDatabaseBusy` 會拆開看 `SqliteException` 5／6。
  - 過期副本：先發出、後回來的回應帶的是較舊的列。`dropStaleCopies` 把 timestamp 小於已存列的提醒／對話整個丟掉（不寫、不算 fresh，也不讓它的已讀旗標蓋掉調和結果）；
    `freshNotifications` 對話的規則改成「更新的分鐘 → 新；同一分鐘、不同最後一句 → 新；更舊的分鐘 → 不是」。DAO 的 notice／personalMessage upsert 再加一道
    `WHERE old.timestamp <= new.timestamp`，不管誰寫、什麼順序，舊列都蓋不掉新列。廣播訊息主鍵含 timestamp、內容不變，不需要。
  - 去重保證：同一份資料庫下，先 commit 的那次同步推播，後到的同步讀到已存副本、`fresh` 為空不推；先發後到的舊回應不推也不寫。仍然不保證的是兩邊在「都沒有已存副本」時
    同時抓到同一則（各自 commit 前互相看不到）——會各推一次，通知 id 相同畫面只留一條，內容是同一則。
- `BackgroundSyncBridgeCubit`（`app.dart`，只在 Android 註冊）：收到 `synced` 且 uid 是目前帳號 → 更新未讀徽章、`NotificationReloadFromStorageRequested` 重載提醒頁。
- 文字：常駐通知標題／內容與推播內容都走 slang（isolate 內依設定 `setLocaleRaw`／`useDeviceLocale`），不再有硬編碼的三語字串表。
- 日誌：isolate 自己的 `RedactingTalker` 寫到 `log/tsdm_client_bg_<日期>.log`，匯出日誌會一起帶出；uid 一律 `obscured(4)`。
- 未做：離線佇列、與前景 `AutoNotificationCubit` 的互斥（前景在時兩邊都會抓，代價是多一次請求）。

### 33.3 驗收

- `test_090`：開關預設關且一輪就回 `Disabled`；間隔 0／未登入不抓；新提醒存庫並只宣告一次、同一分鐘第二則仍是新的（審查第 1 點的回歸）；私訊優先且前景同一份儲存體再抓一次沒有 fresh；
  session 過期不推；服務啟動後才登入的帳號經 `refreshCookieCache` 抓得到；抓取途中經另一個 provider 移除帳號 → 結果 NotAuthorized、不存列、不推；
  抓取途中切帳號 → `Stale`、列存給舊帳號、不推；途中改從不 → `Stale`；途中關開關 → `Disabled`；`refreshBackgroundNetworkSettings` 重讀另一個 provider 寫的代理設定、
  只在跟隨系統代理時叫 `updateProxy`、用本機假代理伺服器證明手填代理真的走代理、關掉後直連；代理讀不到 → `Skipped` 且沒有請求。
  共用控制器：工具列開設定→關（停止逾時）→離開→再開→開 → 新頁透過 getIt 拿到同一個控制器、先確認停止再啟動、開關保持開；早先頁面延後失敗的啟動不回滾後來頁面寫的設定；
  開機路徑啟動失敗也回滾。並行寫入：先發後到的舊副本不算 fresh、不寫（含另一個 provider）；同分鐘不同最後一句是新的並取代；舊的未讀副本不把 App 內已讀的對話／提醒變回未讀；
  DAO 直接寫舊列也被擋；兩條檔案連線 → 第二個同步等第一個 commit 才讀、讀到的是新列。
  `BackgroundSyncController`：從不→定時會重啟已停的服務、運行中只通知重讀、關閉會停並關開機自啟、啟動失敗或丟例外回 `failed`；停止進行中再開 → 「開」等停止完成後真的啟動、服務最後在跑（審查第二輪的重現）；
  連續三次變更只有最後一個執行並回報、中間的「開」從未啟動；啟動進行中被「關」追上 → 啟動失敗不回報（不回滾）、由「關」收尾；停止逾時 → `stopping` 且下一個「開」先再停、等真的消失才 `start`
  （審查第三輪的重現）；舊實例一直不消失 → `failed`、不 `start` 不 `notify`；停止呼叫丟例外 → 仍 pending、下一個「開」照樣先確認；`localNotificationBodyOf` 與 widget 版一致；`autoSyncInfoOf` 優先序與截斷；bridge 只理目前帳號並更新徽章、重載。
- 本機 Android debug 包建置（manifest 合併：specialUse、exported=false）。實機：開開關 → 常駐通知出現 → 退到後台或清掉 App → 另一帳號發私訊 → 到間隔時間收到系統通知 → 點開進訊息中心。


## 34. 圖片模式版塊在 App 裡看不到帖子（論壇回報：原创绘图区，2026-09-22）

### 34.1 回報與論壇端事實

- 論壇 1.18.0 發布帖有人回報「App 裡面看不了原创绘图区的帖子」。原创绘图区是 fid=73。
- 這一版在論壇後台開了 Discuz 的圖片模式（`picstyle`）。用測試帳號登入後實測（2026-09-22，只讀）：
  - 預設請求：`table#threadlisttableid` 是**空的**，帖子改成縮圖牆 `ul#waterfall > li`（封面、標題、喜歡／回覆數、作者），沒有發帖時間、查看數、分類。
    第 1 頁 50 張＝本版置頂 4 篇＋一般帖 46 篇：本版置頂排在最前面但**沒有置頂標記**；全局置頂、分類置頂不在牆上。
  - 帶 `&forumdefstyle=yes`（網頁上「图片模式」按鈕）：論壇種 `forumdefstyle` cookie（一年），回一般帖子表格，第 1 頁一般帖 46 篇＋置頂 16 篇（全局 10、分類 2、本版 4），App 既有解析器全部讀得到。
- Discuz 原始碼 `source/module/forum/forum_forumdisplay.php`：`forumdefstyle` 只在 `$_G['forum']['picstyle']` 為真時處理，沒開圖片模式的版塊完全忽略這個參數。
  圖片模式下（沒有該 cookie）把每頁數量換成縮圖數，並把 `stickycount`／`showsticky` 歸零：不另外抓全局／分類置頂；本版置頂（`displayorder` > 0）仍在主查詢裡，照 `displayorder DESC` 排在最前面；另外略過沒封面的跨版帖。

### 34.2 根因

- `forum_page_parser.dart` 只讀 `tbody[id^="normalthread_"]`，縮圖牆沒有任何 tbody → 0 篇。
- 這一版有子版塊（美术部 fid=163），`normalThreadList` 空但 `subredditList` 不空，權限檢查被跳過，畫面只顯示「没有帖子」，沒有任何錯誤提示。
- 不只原创绘图区：任何開了圖片模式的版塊都一樣。

### 34.3 App 端行為

- `ForumRepository._formatForumUrl` 每次請求版塊都帶 `forumdefstyle=yes`（分頁、所有篩選都帶），直接要一般表格；不依賴 cookie 是否存下來。
- 「複製連結」與「在瀏覽器開啟」用的 `ForumPage.forumUrl` 不加這個參數，不改變使用者瀏覽器裡的顯示方式。
- 解析器不解析縮圖牆：資訊太少（沒有時間、查看數），本版置頂也分不出來。改成遇到「沒有帖子行但有縮圖牆」時記一條 warning 日誌
  （`forum <fid> is in picture mode, N threads on the thumbnail wall are not parsed`），以後論壇若不再理會這個參數，日誌能直接看出原因。

### 34.4 驗收

- `test_097`（樣本的 id、名字、時間、數字都是編的，兩份樣本彼此一致：縮圖牆第一張 1000001 是本版置頂，全局置頂 1000004 只在表格裡）：
  - 圖片模式樣本 `forum_picture_mode_x5.html` 解析為 0 篇、不判成無權限、記下一條 warning（拿掉解析器的 warning 會失敗）。
  - `forumdefstyle=yes` 樣本 `forum_picture_mode_defstyle_x5.html` 解析出置頂 2 篇（全局、本版）、一般 2 篇，作者 uid、分類、回覆／查看數正確、不記 warning（對照組，修正前也通過）。
  - `ForumRepository.fetchForum` 的兩個請求測試：假伺服器照論壇行為，只有帶 `forumdefstyle=yes` 才回表格、否則回縮圖牆。
    第 1 頁要拿到 2 篇且沒有 warning；第 1 頁與第 3 頁＋全部篩選的網址參數完全比對。拿掉 `forumdefstyle=yes` 時兩個都會失敗（網址比對；放寬網址比對時解析斷言也會失敗）。
- 線上實測（測試帳號，只讀，臨時腳本已刪）：fid=73 第 1 頁 46＋16 置頂、第 2 頁 50 篇且與第 1 頁無重複、分類篩選 28 篇全屬該分類、子版塊 fid=163 正常；一般版塊 fid=4 帶與不帶參數帖子完全相同；全程沒有 picture mode warning。
- 實機：進原创绘图区看得到帖子列表與置頂、能往下載入下一頁、能點進帖子。

## 35. 評分頁：失敗原因、通知作者開關、提示遮住送出鈕（論壇回報：連續評分，2026-09-22）

### 35.1 回報與調查結論

- 論壇回報「App 不能像之前那樣連續評分，評一次刷新一次」，回報者要用多個小號給好友評分。
  回報者之後補充：要給同一樓 100 天然／腹黑時分兩次、每次 50；電腦版評完一次可以馬上再評，App 要「刷新一次」才能再評。
- 調查（多代理 widget 探針）：評分流程從上游至今沒改過，App 也從來沒有「連續評分」功能；評分成功後只是關掉評分頁回到帖子，帖子頁不重新載入、捲動位置不變；切換帳號也不會重載已開啟的帖子頁。
  回報者感覺到的「刷新」最可能是換小號要離開帖子再重開（首頁會整頁重抓），或是評分被論壇拒絕時評分頁轉圈重新載入。
- 線上實測（2026-09-22，兩個測試帳號、維護者的測試帖）：同一帳號對同一樓連續評三次 +1 天然、間隔 3 秒，全部成功，今日剩餘 40 → 39 → 38 → 37。
  TSDM 允許重複評分同一帖，協定上不需要任何刷新。App 流程裡擋住「馬上再評」的是評分成功提示蓋住下一個評分頁的送出鈕（35.3 最後一項），不是論壇。
- 不做專為多帳號批量評分的功能（以某帳號評分、一鍵全帳號評分）：用小號給好友刷糖多半違反論壇規則，App 不應成為刷分工具。只修下面三個對所有人都成立的問題。
- 帖子頁右上選單 →「設定」→ 帳號區「管理帳戶」（簡體介面「管理账户」）可以不離開帖子切換帳號，切完返回帖子不會重載。

### 35.2 論壇端事實（X5 原始碼 `source/app/forum/child/misc/rate.php`、`source/function/function_message.php` 與線上實抓）

- 評分視窗（GET，`inajax`）：`<root><![CDATA[...]]></root>` 裡是 `form#rateform`，分數列 `table.dt` 每列 `score<N>`、評分區間、今日剩餘；「通知作者」是 `input#sendreasonpm` checkbox，平常不勾選。
  用戶組 `reasonpm` 為 2 或 3 時，範本輸出 `checked="checked" disabled="disabled"`，伺服器一律通知作者。
- 評分視窗階段就會擋下的情況（已評過同一帖 `thread_rate_duplicate`、不能評自己、超過評分時限……）：`showmessage` 的 `msgtype` 2，訊息放在 `div.alert_error`，App 原本就會顯示並關閉評分頁。
- 送出（POST）被拒：`msgtype` 3，回應是「原因＋`errorhandle_rate('原因', {...})`」，例如實抓的「抱歉，您的天使币不足，无法评分」（`thread_rate_range_self_invalid`，扣分前就擋下，沒有實際評分）；
  其他還有「抱歉，24 小时评分数超过限制」（`thread_rate_ctrl`）、「请输入正确的分值」（`thread_rate_range_invalid`）、表單驗證串不符（`submit_invalid`，formhash 約每 10^7 秒換一次）。訊息裡的 `'` 會跳脫成 `\'`。
- 送出成功：`showmessage('thread_rate_succeed', dreferer())` → `succeedhandle_rate('轉址', '感谢您的参与，现在将转入评分前页面', {})`，已用實際評分驗證。
- 通知作者：`!empty($_GET['sendreasonpm'])` 就通知。網頁版不勾選時不送這個欄位；App 原本關掉時送 `sendreasonpm=off`，也算非空，所以一樣通知。

### 35.3 App 端行為

- `RateStatus.rateFailed`（新）：送出後被論壇拒絕或請求失敗。表單與已填內容留在原處，把論壇原因（`RateFailedException.reason`，沒有原因時用各語系的 `failedToRate`）顯示在送出鈕上方，不跳通用提示、不換成轉圈。
  同時在背景重抓一次評分視窗，只換掉 `info`（新的 formhash、今日剩餘），表單和原因不動；重抓失敗就忽略。每次送出都有序號，較早一次送出的重抓晚回來時直接丟掉，不會蓋掉較新的評分視窗。再送一次時清掉舊原因。
  `RateStatus.failed` 只用在評分視窗載入失敗，行為不變（跳提示，然後重抓或關頁）。
- `sendreasonpm=on` 只在開關開啟時送出；關閉時不送這個欄位。開關預設仍為開啟，維持修正前「一律通知」的結果；這點和網頁版預設不勾不同。
- `RateWindowInfo.noticeAuthorForced`：`input[name="sendreasonpm"]` 帶 `disabled` 時為真。開關固定開啟、不能切換，副標題顯示「论坛设置为总是通知作者」（三語），送出時帶 `on`。
- `RateRepository` 的 `errorhandle_rate` 正規式改成接受 `\'` 跳脫並還原，原因裡有引號時不再被截斷。
- 「评分成功」提示由評分頁自己顯示，並記下它正顯示在哪個 ScaffoldMessenger 上（`onVisible` 設定、`closed` 清掉）。下一個評分頁開啟後的第一個畫格，只有它還在時才收掉；登入過期、簽到完成這類帶按鈕的其他提示不動。
  它排在別的提示後面時，要等輪到顯示才會觸發 `onVisible`：這時若已有別的評分頁開著（評分成功的那一頁關閉前先把自己移出名單），就在顯示當下收掉。
  之前「评分成功」預設停 4 秒，而且會跟著全域 ScaffoldMessenger 顯示在下一個評分頁上，剛好蓋住送出鈕，約 2.75 秒按不到。
- zh-TW 的 `ratePostPage.failedToRate` 改成繁體「評分失敗」（原本是簡體，現在會常駐顯示在頁面上）。

### 35.4 驗收

- `test_098`（評分視窗與被拒回應是 2026-09-22 用測試帳號實抓，formhash 已遮蔽；成功回應依 X5 原始碼組成，和之後實際評分的回應逐位元組相同；評分視窗被拒的回應依 `msgtype` 2 範本組成）：
  - 解析 X5 評分視窗：分數列、formhash、`noticeAuthorForced`（一般為假，checkbox 帶 disabled 時為真）。拿掉解析會失敗。
  - `RateRepository.rate`：實抓的被拒回應帶出論壇原因；`\'` 跳脫的原因完整還原；成功回應為成功。改回舊正規式會失敗。
  - 評分頁被拒：原因顯示在頁面上、表單與已填分數保留、沒有轉圈、沒有通用失敗提示；評分視窗在背景重抓，下一次送出用新的 formhash；成功後關頁並顯示成功提示。改回舊 bloc 行為或拿掉背景重抓都會失敗。
  - 請求失敗（接在一次被拒之後）：顯示通用原因、上一次的論壇原因消失、表單保留、沒有提示。改成保留舊原因會失敗。
  - 評分視窗被拒（重複評分）：跳出論壇訊息並關頁，沒有送出。
  - 通知作者：開啟時 POST 帶 `sendreasonpm=on`，關閉後 POST 不帶這個欄位。改回送 `off` 會失敗。
  - 論壇強制通知：開關為開、不能切換、顯示說明，POST 帶 `on`。
  - 連續評分：成功後立刻開下一個評分頁，畫面上沒有提示，可直接送出。拿掉開頁收提示會失敗。
  - 帶按鈕的其他提示在評分頁開啟後仍在。改成不分來源一律收掉會失敗。
  - 成功提示排在別的提示後面：別的提示逾時後，成功提示不出現在已開啟的下一個評分頁上，送出鈕點得到。拿掉 `onVisible` 裡的收掉會失敗。
  - 連續兩次被拒、第一次的重抓最後才回來：第三次送出用第二次重抓的 formhash。拿掉序號檢查會失敗。
- 實機：用積分不足或超過 24 小時上限的分數評分，看到論壇原因且表單保留；關掉通知作者評分後對方不應收到通知；連評兩個樓層時送出鈕不被遮住。

## 36. 屏蔽用戶（本機靜默）與論壇提醒屏蔽規則（GitHub #96，2026-09-22）

本節是摘要與驗收；每條規則的細節（識別子、失敗處理、帳號切換、名單讀不到時怎麼辦）見 `doc/user_blocking.md`。

### 36.1 需求

- #96（「希望增加本地屏蔽功能」）：遇到不想往來的人，不想跟他吵、只想不再聯繫；網站上線了屏蔽功能，希望 App 也有。
  補充需求：屏蔽用戶與論壇提醒的「屏蔽」兩種都要；屏蔽要讓對方不知道，以單方面屏蔽為主。
- 所以做成兩個互不相干的功能，介面上分開：**A. App 本機靜默屏蔽用戶**（不用論壇黑名單）、**B. 論壇提醒屏蔽規則**（寫進論壇帳號）。
  管理頁「屏蔽管理」（`/userBlock`，自己的資料頁選單、通知頁右上角）分成「已屏蔽用戶（本機）」與「屏蔽提醒（論壇）」兩區，文字各自說明存在哪裡、對誰生效。
- 不宣稱對方在任何情況下都猜不到。App 能保證的是：本機屏蔽的名單只存在本機、屏蔽與解除不送任何請求、不通知對方、不改變論壇上的互動權限。

### 36.2 論壇端事實

來源：Discuz! X5 原始碼（本機 X5.0 測試站；程式路徑相對於 `source/app/home/child/`，另有註明者除外）與 `test/data` 裡去識別的 TSDM 頁面。TSDM 的外掛與後台設定可能和原始碼不同。

- 論壇黑名單（TSDM 好友頁有「我的黑名单」分頁，`friend_list_empty_x5.html`；`spacecp/friend.php` 的 `op=blacklist`）：加入前先 `friend_delete` 解除好友；
  之後對方加你好友、發私訊（`spacecp/pm.php`）、打招呼、評論、表態都會被 `isblacklist` 擋下並看到 `is_blacklist` 訊息。對方看得出來，互動權限也變了，不符合需求，所以 A 完全不呼叫它。
- 提醒屏蔽連結：提醒頁每則提醒的 `dt` 裡有 `home.php?mod=spacecp&ac=common&op=ignore&authorid=<uid>&type=<type>&handlekey=noticeignore`
  （範本 `template/default/home/space_notice.php`；TSDM 的 `notice_read_x5.html`、`notice_unread_x5.html`、`notice_friend_request_x5.html` 都有）。系統提醒的 `authorid` 是 0。
- 加入規則（`spacecp/common.php` 的 `op=ignore`）：POST `ignoresubmit` 與 `authorid`（該人，或 0＝所有人），論壇把 `type|authorid` 加進隱私設定的 `filter_note`。
- 規則在提醒**產生時**比對（`source/class/helper/helper_notification.php`：`type|0` 或 `type|來源 uid` 在 `filter_note` 裡就不建立提醒）：只影響之後的提醒，已有的提醒不刪除、不改已讀；
  規則存在論壇帳號上，網頁版與其他裝置一樣生效。這不是黑名單，對方不會收到任何東西。
- 列出與移除（`spacecp/privacy.php`）：篩選頁 `ac=privacy&op=filter` 列出勾選中的 `filter_note`；送出 `privacy2submit` 會用送出的勾選**整組取代** `filter_note`、`filter_icon`、`filter_gid`。
  移除一條規則時如果沒有把其他勾選照送，其他設定會一起被清掉。
- 隱私設定頁與屏蔽表單的版面是依 Discuz 原始碼組成的測試頁，不是從 TSDM 線上錄下來的；開發時讀公開頁面曾遇到 Cloudflare 的 403。

### 36.3 App 端行為

A. 本機靜默屏蔽

- 入口：他人資料頁右上角「屏蔽此用戶（本機）」／「解除屏蔽」；提醒卡 ⋮ 選單（該提醒帶來源資料，且作者不是系統、也不是自己）。一律以 uid 判斷，不看名字；不能屏蔽自己，未登入不能用。
- 儲存：settings 表 `userBlockList.<擁有者 uid>`，每個帳號一份，不加新資料表。背景服務與「同步所有帳號」用被同步那個帳號的名單。
  不同步到論壇、網頁版或其他裝置；它在 App 的資料庫裡，所以「匯出資料」的備份會帶著它（匯入是整個資料庫取代）。
  讀不到的名單不當成空的（之後的屏蔽不會把原名單蓋掉），讀取期間與失敗時先扣住有作者的內容，並自動重讀、提供重試。
- 屏蔽與解除不送任何請求：不加論壇黑名單、不刪好友、不拒私訊，對方不會收到通知（帖子頁為確認作者可能多讀一次第 1 頁，見下）。
- 隱藏：版塊主題列表、搜尋結果、導讀的完整列表頁、首頁置頂（列表長度與分頁不變，整頁被隱藏也會載入下一頁）；直接開帖只顯示提示與返回／解除屏蔽；
  回覆變成保留樓層號的佔位（只有「解除屏蔽」，沒有「顯示一次」）；同一頁帶論壇 findpost 連結、且被引用樓層的作者已被屏蔽的引用；
  提醒（只看提醒自己屏蔽連結裡的作者，系統 0 不隱藏），以及它的推播、未讀數、提醒頁與提醒搜尋。解除後重新出現。
- 帖子頁在名單非空、作者還不知道時先扣住（不顯示標題、樓層、回覆列，不寫瀏覽紀錄），作者依序從第 1 樓、列表留下的 `ThreadAuthorCache`、一次正序第 1 頁請求取得。
  論壇拒絕的頁面（需登入、無權限、主題已刪）與首樓沒有用戶連結（匿名、遊客）的帖子不扣住；屏蔽前就已顯示的帖子在查作者期間與查詢失敗時留在畫面上，確定作者被屏蔽才換成提示。
- 私訊不隱藏，只靜音：不推播、不計入角標（前景、背景服務、同步所有帳號都一樣）；照常接收、照常儲存、留在私訊列表可手動開啟；不改任何已讀狀態。
- 首頁標頭的提醒總數與私訊旗標沒有作者資訊，名單非空或未知時不採用，以免把隱藏的提醒或靜音的對話帶回角標。
- 不過濾（沒有作者 uid，也不用名字猜）：首頁導讀四個模組的列；收藏、瀏覽紀錄、我的帖子的列（打開後由帖子頁處理）；更新前存下的提醒；引用其他頁樓層的內容。管理頁上方的說明寫明這些限制。

B. 論壇提醒屏蔽規則

- 入口只有「通知 → 提醒 → 單則提醒 ⋮ → 屏蔽此類提醒（論壇）…」，因為 type 與作者要從那則提醒自己的屏蔽連結拿；私訊沒有這個入口。
  選「此人的這類提醒」或「所有人的這類提醒」（系統提醒只有後者），提醒類型顯示成文字（未知類型顯示論壇代號）。
  v14 以前存下的提醒沒有來源資料（同步只抓上次之後的提醒，不會補），選單只有一行停用的說明。管理頁只列出與恢復已有規則，並寫明新增入口在哪裡。
- 新增：確認後先讀隱私頁核對登入身分；規則已存在就回報「已有這條規則」、不送出；再讀屏蔽表單、核對欄位（要有 `ignoresubmit`，作者選項正好是該人與 0），送出一次，最後重讀隱私頁確認。送出期間顯示進度，第二條規則會被拒絕（`busy`）。
- 移除：重新讀完整的篩選表單，只拿掉那一條，其他勾選的 `filter_note`／`filter_icon`／`filter_gid` 照送，送出後確認被移除的不在、其他的都還在。
- 寫入一律用字串 map 送出（Android 的 Kotlin client 只收 `Map<String, String>`）；以 301／302／303 回應的寫入照常重讀確認。
  只送往 `https://www.tsdm39.com/home.php`；頁面不合預期就不寫入；不自動重試、不自動寫入。
  失敗原因分開顯示：網路、登入過期、帳號已切換、Cloudflare 攔截、論壇拒絕、頁面不符、規則已不存在、已送出但無法確認。
- 新增或移除的過程中切換帳號，選擇與結果不會套到另一個帳號。

### 36.4 資料庫、版本與升級限制

- 資料庫 schema 13 → 14：`notice` 加兩個可空欄位 `ignore_type`、`author_id`（`from13To14`，`drift_schema_v14.json`）。舊列保持 null，不從正文的連結猜作者。
  欄位已存在就跳過：更新後背景服務的 isolate 可能和 App 同時開檔、同時跑這一步。
- **schema 14 只能是這個遷移**：之後任何 schema 變更從 15 開始。
- 給測試者的 Android 預覽版 1.27.1-blocking.1+80、1.27.1-blocking.3+82（分包 versionCode 80x、82x；1.27.1-blocking.2+81 建置過但沒有公開）已經是 schema 14。之後覆蓋安裝在它們上面的正式版：
  - build number 必須**大於**最後一個已發布預覽版（目前是 82，所以至少 83）。不能只是相等：versionCode 是 build number × 10 加 ABI 碼（arm64 3、armeabi 2、universal 9），同號的正式版會低於那個預覽版的 universal apk。Android 拒絕較低的 versionCode，退回只能解除安裝，會失去所有本機帳號、cookie 與屏蔽名單；
  - 必須含本功能的 schema 14：schema 13 的 App 打不開 14 的資料庫檔（drift 不降級），啟動就停，背景服務也一樣。
- 預覽版由「Test build」workflow 手動觸發（`build_android`、`build_name`、`build_number`，版號在產生程式碼前寫進 `pubspec.yaml`）；放進 draft release 前人工核對簽章與版本。
  每個新預覽版的 build number 要大於所有已發布的預覽版（下一個是 83）；發布後把它加進上面的預覽清單，正式版的下限跟著調高。
  步驟見 `doc/user_blocking.md` C 節。

### 36.5 驗收

- `test_002`：13 → 14 遷移；另一條連線已加好欄位時重跑不失敗；舊提醒保留、來源欄位為 null。
- `test_091`：屏蔽不需要網路；自己、訪客、無效 uid 被拒；各帳號名單獨立、並行屏蔽都保留、重開資料庫還在、讀不懂的項目原樣寫回；引用只信論壇 findpost 連結；
  提醒只看屏蔽連結裡的作者，被隱藏的不算新也不算未讀、解除後重新計入；名單讀不到時扣住有來源的提醒。
- `test_092`：提醒來源解析；列出規則；移除時其他欄位全部保留；寫入是字串 map；轉址回應照常確認；同名欄位不同值拒絕；表單是別的作者、別的類型或別的帳號時不寫入；論壇明確拒絕不報成成功；送出後的連線錯誤是「無法確認」且不重試；
  系統提醒只能對所有人；帶背景腳本的正常頁不被當成 Cloudflare 攔截。
- `test_093`、`test_094`：讀取失敗不覆蓋名單、`watch` 不漏掉讀取期間的屏蔽、同名用戶與不同帳號互不影響；重複的相同儲存鈕可用、系統提醒作者 0、表單 action 不能指到非預設 port。
- `test_095`：確認框開著時切換帳號兩邊都不變；管理頁跟著目前帳號；靜音的私訊卡；提醒搜尋；整頁主題被隱藏仍保留分頁；直接開帖的扣住、查詢失敗重試、匿名首樓、權限頁、已顯示的帖子；回覆佔位。
- `test_096`：同步後的角標、`fresh`、解除後重算、帳號分開、首頁標頭提示的守門（`noticeHintAllowed`、`applyServerHint`）。
- `test_099`：名單列裡有非字串元素時是「讀不到」而不是例外；切帳號時通知頁不停在載入中；引用遮蔽的結果隨樓層保留。
- `test_100`：Cloudflare 以 403／503 回應的攔截頁；從提醒新增規則時提醒列表重載也照常完成、顯示進度與結果；已有規則不報成已更新；類型名稱；名單讀不到時的提示、自動重讀與停止；管理頁；三語 key 與佔位符一致。
- `test_101`：在實際的首頁與通知頁上：沒有屏蔽時標頭提示照舊提高角標，有屏蔽或名單讀不到時不採用；通知頁的計數不含隱藏的提醒與靜音的對話；刪除靜音的對話不會扣掉其他對話的角標。
- `test_102`：版塊列、搜尋結果、首頁置頂只依作者連結的 uid；提醒選單的各個分支與動作；帖子頁的瀏覽紀錄、同頁引用替換、名單讀不到時的扣住與重試。
- `test_103`：被屏蔽的回覆保留樓層號、不建內容，按佔位上的「解除屏蔽」後內容回來。
- `test_090`：背景服務一輪抓到被屏蔽對象的私訊，不推播也不計數。
- 自動測試的論壇頁面都是依原始碼組成或去識別的樣本，沒有對 TSDM 線上送出規則寫入。實機要確認：
  - Android 從提醒 ⋮ 新增一條規則、在管理頁恢復，網頁版的隱私設定跟著改變；
  - 小號被屏蔽後發私訊：前景、背景服務、同步所有帳號都不推播、角標不增加，對話仍在列表可開啟；解除後計數恢復；
  - 新舊提醒的 ⋮ 選單內容；A 帳號屏蔽後切到 B 帳號名單是空的、切回 A 名單還在；
  - 從預覽版覆蓋安裝後資料保留；開著背景服務覆蓋安裝後立刻開 App 能正常啟動。

## 37. 勳章中心適配重製版勳章插件（GitHub #112，2026-09-25）

- 現象：App 勳章中心每個分類都顯示「此分类暂无勋章」，分頁卻顯示可以翻頁。回報：GitHub #112（@stylezzy）。
- 根因：論壇把 dsu_medalCenter 插件重新製作（3.x）。清單項從 `li.pns` 改為 `li#dsumc_mN`，App 的解析器一枚都選不到；
  分類列與 `.pg` 分頁仍是舊選擇器可解析的形狀，所以頁面其餘部分看起來正常。
- 重製版協定（以線上實測與插件原始碼確認）：
  - 取得方式代碼：0 管理员颁发（無操作）、1 自主申请、2 人工审核、5 积分购买、6 签到领取。
  - 1／5／6 在清單項內是 POST 表單：`plugin.php?id=dsu_medalCenter:memcp&action=claim`，隱藏欄位
    `formhash`、`dsumcsubmit=1`、`medalid`、`method`、`credit`、`typeid`；不符資格時按鈕帶 `disabled`，
    原因在按鈕 `title`；購買表單的 `data-confirm` 帶論壇原文的確認句（含價格）。
  - 2（人工审核）是 `a.pn` 連到 `action=apply&medalid=N` 的申請頁：符合資格時頁內有同款 claim 表單
    （`method=2`）加 `reason` 文字欄（上限 200 字）；不符合、已擁有、審核中時只有 `p.emp` 說明、沒有表單。
  - 狀態行：`p.unmet` 未達條件、`p.mine` 已經拥有、`p.wait` 申请审核中（取代舊版 `.dsu_medal_unmet`）。
  - 懸浮詳情 `#mc_medalN_menu` 開頭多了名稱＋`span.xg1`「ID N」的標題行；空分類是 `p.emp` 直接出現、
    整個 `ul.mdl` 不渲染。
  - 送出後回應是標準 showmessage 整頁：成功 `#messagetext.alert_right`、拒絕 `.alert_error`，訊息段落內
    夾著自動跳轉 script。
- App 側修法（`lib/features/medal_center/`）：
  - 解析器同時認得新舊兩種清單項與狀態行；詳情行略過標題／ID 重複行；空分類視為「論壇說沒有」而不是
    「不支援的版面」，並顯示論壇原文。
  - 動作改為帶表單資料的模型：claim 表單經 `medalClaimForm` 驗證（同源、`/plugin.php`、只允許
    `id`+`action=claim` 兩個查詢參數、必須帶 formhash），被竄改的頁面不會把帶登入態的 POST 導去別處；
    隱藏欄位原樣轉送、不設白名單——插件還在持續新增功能，多一個欄位不能讓按鈕消失，安全性由收件網址
    釘死在插件自己的 claim 端點保證；未知的取得方式代碼不出現按鈕、勳章本身照常顯示。`disabled` 按鈕
    保留原因、在 App 中不可按、點按顯示論壇原因。
  - 人工审核：先 GET 申請頁，頁內有 claim 表單才把理由一起 POST；只有 `p.emp` 時直接把論壇原因回給
    使用者、不送出任何東西。舊插件的 GET 動作與 specmedal 流程保留為後備。
  - 操作結果訊息去掉跳轉 script 與備援連結，只留論壇原文；購買確認優先顯示 `data-confirm` 原句。
- fixtures（`test/data/medal_*_v3_x5.html`）：登入版第一頁、空分類、遊客版第一頁、人工审核申請頁
  （未達條件為實抓、可申請版依插件模板組成）、claim 拒絕（實測實抓）與成功（依拒絕頁鏡像組成）；
  formhash 一律改為 `XXXXXXXX`、uid 改為假值。回歸測試：`test/regression/test_112_medal_center_plugin_v3_test.dart`；
  舊版形狀仍由 `test_084` 覆蓋。
- 尚未實機驗證：實際購買／申請成功的線上寫入（測試帳號條件不足，僅實測了拒絕路徑）；簽到領取（6）
  目前線上沒有此類勳章，僅按協定支援。

## 38. 銀行（2026-09-26）

- 個人資料頁新增「銀行」，只顯示於自己的資料頁。沿用論壇 `bank_ane:bank` 插件。
- 銀行列表、開戶標記；已開戶銀行的活期摘要、論壇錢包餘額、幣別、利息及注意事項；自己／收到的交易記錄及分頁。日誌的 IP 欄位不保存或顯示。
- 原生業務選單包括營業大廳／開戶、活期存取、定期、匯款、貸款、帳戶管理、手動結息、帳戶總覽及排行。定期／貸款紀錄不依賴活期餘額；銀行頁面依伺服器文字呈現條款、日期、利率及狀態。積分買賣目前由論壇停用，直接顯示停用原因。
- 交易輸入後再確認銀行、操作、金額、幣別、天數、收款人、費用與相關記錄；不顯示密碼。金額及天數為最多18位正整數，不截斷或四捨五入；定存至少30天，匯款至少10。匯款費用依公布的千分比費率用整數運算向上取整，最終以論壇結算為準。開戶及改密碼需兩次輸入一致，銷戶有獨立確認提示。交易處理中不可連點送出或返回而遺失結果，一般 GET 仍可離頁。
- 表單須為同源 `/plugin.php?id=bank_ane:bank` POST，伺服器供應的 `bankid`、`action=cur`、`op=in/out`、`banknum`、`bankpass`、`banksubmit=true` 必須完整且啟用。未知／缺欄位、錯銀行、幣別不明只顯示網頁入口；不從瀏覽路徑補猜隱藏參數。
- 交易前用同一帳號 client 重新 GET 驗證表單、UID、銀行及幣別；每次確認最多一個 POST。各種失敗不重送；只 GET 更新餘額／日誌。尚未取得實際成功回應作為成功判定依據，因此明確標示「結果待核對」，不以 HTTP 200 或餘額差值判成功。
- 新增業務表單以真實 response HTML 核對 `cur/ok`、`fix/in`、`chg/ok`、`len/try`、`pas/cg`、`pas/cl` 及 `open`。只接受對應銀行／服務、同源 POST、已知可輸入欄位、伺服器明確提供的隱藏值。定期支取／貸款記錄操作限於有記錄描述、數字識別欄位及操作按鈕的實際 POST 表單，不猜測記錄 ID 或操作；未知格式提供網頁入口。送出前重讀並比對記錄、條款、幣別和表單，僅允許 CSRF token 更新。
- 多帳號以 UID + 請求世代丟棄舊結果，切帳号或換銀行使舊確認失效。密碼不放入 cubit state、不存本機，日誌遮罩涵蓋 `bankpass`、`bankpass2`、`newbankpass`、`newbankpass2`。
- 銀行表單使用 `singleAttempt` 傳輸：Dio 不跟隨轉址；Android OkHttp 專用 client 禁重試／轉址並以 one-shot body 阻止 408／503 或斷線後重送。其他請求維持既有策略。`test_123` 覆蓋實際 Dart 編碼與 IO 轉址，`HttpClientTest` 用 MockWebServer 驗證原生送出次數；獨立 Android CI 與 Android test build 納入這些測試。
- 理財日誌允許表格內含分頁列，空資料維持正常空狀態。日誌讀取失敗不清空已讀餘額；交易後日誌刷新失敗不抹去新的餘額及結果待核對提示。
- 完整設計见 `docs/specs/2026-09-26-bank-complete-design.md`；初始設計保留於 `docs/specs/2026-09-26-bank-design.md`。
- 驗證由 `test_120`（解析／表單）、`test_121`（活期畫面／确认）、`test_122`（帳號與競態）、`test_123`（實際傳輸）、`test_124`（業務表單／同帳號重驗／費率與記錄變動／遮罩）及 `test_125`（業務畫面／確認／小螢幕／銷戶後選單）覆蓋。樣本為合成資料；沒有用真實帳戶執行交易、改密碼或銷戶。非空定期／貸款記錄的實際操作表單尚待帳號持有人驗收，不能把合成表單測試當成線上成功證據。

## 39. 勳章關鍵字搜尋、原生頭銜商店（GitHub #122、#123，2026-09-27）

- 勳章搜尋：照網站搜尋表單 `POST plugin.php?id=dsu_medalCenter:memcp`（`formhash`＋`searchstr`），範圍為全部勳章的名稱與說明；翻頁用伺服器 `sq=<UTF-8 base64>&page=N` 連結。重新整理保留查詢（第 1 頁重送搜尋、之後重讀連結），清除回到搜尋前分類，選分類即離開搜尋，空白查詢回一般列表。搜尋中／失敗／無結果文案與一般載入、空分類區分；購買、申請、重試在結果內照常。
- 搜尋表單須同源且只帶 `id=dsu_medalCenter:memcp`；分頁連結只允許 `id`／`typeid`／`page`／`sq`，`sq` 不與 `typeid` 並存，重複參數、壞跳脫、非 base64 或非 UTF-8 皆拒絕；`sq` 以 `%2B`/`%2F`/`%3D` 重組，`+` 不會變空白。舊搜尋、切分類前與切帳號前的回應丟棄。
- 頭銜商店：「我的頭銜」商店鈕開原生頁 `/titleShop`，返回時刷新擁有頭銜。列出 `table.dt`（称号ID／称号名称／称号价格／图片／购买）各列、伺服器說明段落、「天使币」餘額行；價格保留原字串（含 4294967295）；狀態依伺服器：有合法表單可購買、「已拥有」、其餘顯示原文。
- 購買：確認框優先引用 `data-c` 原句、註明不自動佩戴；確認後以同帳號 repository 重讀當頁，核對 UID、表單、ID、名稱、價格、確認句，變動則不送出並要求重新確認；再以 `singleAttempt` POST 一次，之後 GET 商店，該列成為「已拥有」才算成功，`.alert_error` 且未擁有為被拒，其餘一律「結果未確認」且不重送。購買中鎖住連點、翻頁與重新整理；切帳號作廢流程、不顯示舊結果。購買表單只接受同源 `action=buy` POST、恰好 `formhash`／`tsdmtitle_return`（只回商店）／`buyid`（等於該列）三個隱藏欄位及 `buysubmit=true`。
- 設計見 `docs/specs/2026-09-27-medal-search-title-shop-design.md`。測試：`test_126`（搜尋連結／表單／狀態／畫面）、`test_127`（商店解析與表單驗證）、`test_128`（購買狀態、重驗、單次 POST、切帳號）、`test_129`（商店畫面、取消、鎖定、窄螢幕）。樣本皆為合成資料。
- 尚未實機驗證：真實購買的成功／失敗回應頁（未做購買），成功只以購買後商店狀態判定。

## 40. 全 App UI 預覽 110 回饋修正（PR #135、GitHub #139，2026-09-28）

### 40.1 回覆編輯器

- Material 3 預設把 bottom sheet 限制在 640dp 寬；手機橫向（792dp）時展開的編輯器比頁面窄，底部收合的回覆框從兩側露出來，看起來像兩個輸入框。`ReplyBar` 開 sheet 時改傳空的 `BoxConstraints`，sheet 與回覆列一樣貫穿整頁，內容仍靠自己置中到閱讀欄寬。
- 編輯器頂部的拖動條移除（#139）：與右下角「收起」按鈕功能重複，只佔空間；向下滑仍可關閉。

### 40.2 首頁簽到／紅包狀態

- 簽到：`CheckinBloc` 新增 `CheckinStatusRequested`，讀 `CheckinRepository.checkedInToday(uid)`（cookie 表的 `lastCheckin` 是否為本機今天），是則進 `CheckinStateChecked`；首頁載入成功後送出。按鈕在 `CheckinStateChecked`、`CheckinStateSuccess`、`CheckinStateFailed(CheckinResultAlreadyChecked)` 時顯示「已簽到」並停用，tooltip 說明是本 App 的記錄。只知道 App 自己做過的簽到（手動或自動）；網頁上簽到的要再點一下，論壇回「已經簽到」後才會記錄。
- 紅包：論壇首頁只有在尚未領取時才嵌 `hongbaoDailyInit`，領過後頁面與沒有紅包時一樣。App 在領取成功或論壇回「已領過」時，把該帳號的 `dateflag` 存到設定表 `dailyRedPacketClaimed.<uid>`；首頁沒有紅包時，若記錄的 `dateflag` 等於本機今天（`YYYYMMDD`），顯示「紅包已領取」，tooltip 說明是 App 的記錄。頁面上有紅包時一律以頁面為準。站方的日界未知，以本機日期近似，跨午夜前後可能差幾小時。
- 不會為了狀態多打任何請求；不會把「沒有紅包」直接說成「已領取」。

### 40.3 作者牌子

- 樓層作者列：用戶組牌子與第二牌子同高 `postAuthorBadgeHeight`（32dp），第二牌子依 184:100 比例約 59dp 寬（原本 120／138dp，明顯大過用戶組牌子）。
- 作者彈窗：兩枚牌子同高 72dp；個人資料頁的稱號區塊改為置中，與用戶組區塊一致。

### 40.4 驗證

- `test/regression/test_172_feedback111_test.dart`：三種視窗（橫向含瀏海、直向、寬視窗）編輯器貫穿整頁且無拖動條、收起後回覆列回來；簽到記錄今天／昨天／換帳號／未登入；紅包記錄今天／別天／別帳號、頁面有紅包優先、領取成功與「已領過」會記錄、失敗不記錄；牌子尺寸換算。
- 未實機驗證：Android 橫向鍵盤面板、真實論壇簽到與紅包流程。

### 40.5 第二輪（preview112 回饋）

- 首頁排版：`homeLayoutFor(width, platform)` 與版塊列表同一原則——Android／iOS 任何寬度都是 compact；只有桌面平台依寬度進 medium（≥600）／wide（≥960）。橫屏手機原本被當成寬視窗，問候卡片的稱號牌子放大到 240dp、簽到／紅包／活動／勳章四顆按鈕排成不整齊兩行。
- 設定「主題模式」：三段式切換鈕改為列尾 `trailing`，與標題同列；副標仍顯示目前模式。2 倍字級下仍在視窗內（test_172 第 4 組）。

### 40.6 第三輪（preview113 回饋）

- 首頁問候卡片（compact）：內容寬 ≥ 560×字級 時四顆按鈕（簽到、紅包、活動總覽、勳章與稱號）排一行；≥ 300×字級 維持簽到／紅包一行＋入口第二行；更窄全部直疊。
- 帖子標題：`AppContentWidth` 置中子元件，短標題原本因此看起來置中、長標題靠左；標題改包 `SizedBox(width: double.infinity)` 一律靠左。
- 標題上方空白：`EasyRefreshController(controlFinishRefresh: true)` 但從未呼叫 `finishRefresh()`，下拉更新後 header 停在 processing、在 locator 位置留下 100dp 空白（新 UI 重新載入時列表不再被拆掉重建，所以顯露出來）。改為 build 時 `finishRefresh()` 與 `finishLoad()` 一起結束。test_171 加下拉更新案例（測試環境下修正前後都沒有空白，未能重現回報畫面；此修正依 EasyRefresh 的 API 契約補上，實機效果待測試者確認）。

## 41. 貼文內容縮放、桌面端 Esc／滑鼠返回鍵（GitHub #137、#138，2026-09-28）

- 貼文內容縮放：設定 → 外觀新增 `threadContentScale`（double，預設 1.0，範圍 1.0–2.0、步進 0.1），存於 drift `settings` 表既有的 `double_value` 欄位，不需 migration。貼文頁（`ThreadPage`）只對樓層列表（`PostList`／`PostCard`）套用 `MediaQuery.textScaler = 全域文字縮放 × 貼文內容縮放`，乘積上限 3.0；標題列、軟關閉提示與回覆列維持全域縮放。所有平台皆可用。
- 桌面返回鍵：`DesktopBackHandler` 掛在 `MaterialApp.router` 的 builder（`lib/app.dart`），只在 `isDesktop` 生效。Esc（按下）與滑鼠返回側鍵（`kBackMouseButton`）以主焦點所在的路由判定：只處理 `PageRoute` 且非該 navigator 首頁的情況，呼叫 `Navigator.maybePop`，因此頁面的 `PopScope`（例如草稿確認）仍然生效，主頁各分頁（首頁／主題／設定的殼路由）不會觸發退出 App。對話框、彈出選單、modal bottom sheet 不是 `PageRoute`，Esc 交還給路由自身的 dismiss 動作（可點遮罩關閉者才關閉）；焦點在文字輸入（`EditableText` 或任何實作 `TextInputClient` 的編輯器，含 BBCode 編輯器）時 Esc 與側鍵都不動作；展開的回覆編輯器是頁面的 local history entry，`maybePop` 會先收起編輯器、再按一次才離開頁面。右鍵不使用。
- 測試：`test_173`（設定套用到樓層、不影響標題列與回覆列、與全域縮放相乘與上限）、`test_174`（可返回時 Esc／側鍵 pop、根頁不動、輸入框有焦點不動、對話框與持久 bottom sheet 先關閉、`PopScope` 拒絕時不 pop、非桌面停用）。
- 尚未實機驗證：未在 Windows 實機測 Esc／滑鼠側鍵（含 BBCode 編輯器焦點下的行為）與放大後的實際觀感；測試以 Linux 桌面環境的 widget test 為準。

## 42. 1.29.0 後續小修（2026-09-29）

- 首頁／關於：「贊助與功能許願」改名「支援開發與功能許願」（三語）。
- 首頁桌面版稱號牌子：`homeGreetingBadgeWideWidth` 240 → 184。論壇的稱號圖只有 184×100（`img.tsdm39.com/img01/title/*.gif`，無 @2x），放大顯示必然模糊；改回原圖尺寸。手機端本來就 ≤184。

## 43. 窄屏版面修正、底欄滑動（GitHub #145，2026-09-29）

- 底欄滑動（#145，bbtu1）：`StatefulShellRoute` 改用 `AnimatedBranchPageView`（PageView，關閉手勢），非當前分頁包 `TickerMode(enabled: false)`，`MediaQuery.disableAnimations` 時 `jumpToPage`。
- 設定「主題模式」：切換鈕固定 156dp（compact 三段），`LayoutBuilder` 以 `TextPainter` 量標題與目前模式的寬度，放得下才放列尾，否則放文字下方。原因：720×1600（360dp）手機上列尾放不下，標題被擠成一字一行。
- 首頁問候卡片：手機直向兩種排版（簽到／紅包並排或直疊）下，「活動總覽」「勳章與稱號」都改為一行各佔一半，標籤 `FittedBox` 縮字不換行。回報的手機（360dp、系統字級略大）落在直疊排版。
- `AppDialogTitle(singleLine: true)`：標題單行、過長縮字；贊助彈窗與其 GitHub 按鈕、首頁贊助卡片標題都保持單行。
- 驗證：test_172 第 4 組新增 320／360／384dp × 1／1.15／2 倍字級案例；主題模式與彈窗 6 項、首頁 1 項在修正前失敗。

## 44. @ 提及適配 atplus 插件（2026-09-30）

### 44.1 論壇端事實（2026-09-30 以測試帳號唯讀實測）

- 帖子頁與回覆頁載入 `source/plugin/atplus/static/at-panel.js?v=1.3.0`，設定 `ATPLUS={"api":"plugin.php?id=atplus:search",...}`；編輯器旁有「@ 提及」按鈕。
- 面板選到的人插入 `@` + U+2063 + 用戶名 + U+2063 + 空格；伺服器**只認**這種帶標記的 @。在輸入框直接打 `@名字` 只是普通文字（插件 1.0.3 起）。
- 整組 @（1.1.0）：`@` + U+2064 + 組名 + U+2064，伺服器再檢查權限；測試帳號 `groups` 為空。
- API（POST，form）：`op=init` → `{"ok":1,"recent":[...],"friends":[...],"groups":[...]}`；`op=search&q=` → `{"ok":1,"list":[...]}`；每筆 `{uid, username, avatar(相對路徑), group, friend}`。`op=card&uids=` 給名片用，App 未用。
- 舊的 `misc.php?mod=getatuser` 仍在，但只剩名字。

### 44.2 App 端行為

- 送出時 `toOfficialMentions` 把編輯器的 `[@]name[/@]` 轉成 `@⁣name⁣ `（`atplusUserMark`）；原本的純 `@name` 在新插件下不會成為提及。編輯舊帖時原文內的標記原樣保留，再送出仍有效。
- `MentionRepository.loadCandidates`：已登入時先問 `op=init`，成功就用插件的「最近 @ 過」與好友（`MentionCandidates.siteSearch = true`），不再抓好友頁與 getatuser；插件沒回 JSON（未安裝、錯誤）時退回原本兩個來源。訪客不問插件。
- `searchUsers(keyword)` → `op=search`；`UserMentionCubit.setKeyword` 在 siteSearch 時搜尋，只保留最新關鍵字的回應。選人面板依序顯示：最近 @ 過、好友、全站搜尋（排除已顯示的）、舊 @ 名單、「提醒『輸入的名字』」。
- 未做：整組 @（U+2064）、@ 名片。

### 44.3 驗證

- test_022、test_049 更新為帶標記格式；test_049 新增 atplus 群組（解析、插件優先且不問舊來源、訪客不問、cubit 搜尋、選人面板挑選全站搜尋結果）。插件回 404 時的退回路徑由原有案例涵蓋。
- 未實測：真的發出一則 @ 並確認對方收到提醒（會對測試帳號以外的人產生提醒，未做）。

## 45. 公共消息漏收、首頁分頁區塊（GitHub #154、#155，2026-10-01）

### 45.1 公共消息（#154）

- 現象：公共消息發出時 App 開著就收不到；關掉 App 一段時間再開、或下拉重新整理（視窗退回 3 天）才會出現。原版 r0 也有。
- 事實（2026-10-01 測試帳號唯讀）：`home.php?mod=space&do=pm&filter=announcepm` 的 `dl#gpmlist_5` 帶 `newpm` 與 `div.newpm_avt`，時間 `<span title="2026-10-1 11:16">9 小時前</span>` 是撰寫時間。回報者日誌 13:34–13:37 每分鐘抓取，since 都在 11:16 之後，bm=0；14:49 以 3 天視窗抓才 bm=1。
- 推斷：論壇分批把公共消息寫給各會員，送達某帳號時時間仍是撰寫時間；執行中的 App 視窗早已越過那個時間，就永遠濾掉。
- 修正：`NotificationV2.fromDocuments` 對公共消息改為「未讀一律保留，已讀才依 since 過濾」。新舊判斷仍由 `freshNotifications` 以 pmid 比對儲存，提醒只發一次；儲存為 upsert，重複抓取不會多出資料。
- 未驗證：沒有辦法觸發一則新公共消息實測，需等站方下次發送時由測試者確認。

### 45.2 首頁分頁區塊（#155）

- 論壇首頁的 `Kahrpba` 分頁區塊（`td#Kahrpba_nav`／`td#Kahrpba_show`）又出現了，7 個分頁。「見習天使」每列只有一個連結：`<a href="home.php?mod=space&uid=N">欢迎NAME加入~</a>`。
- 原解析器要求每列兩個連結（帖子＋作者），整個分頁變空，`PinSection` 的格子固定高度，於是出現大片空白卡片。
- 修正：單一連結且指向個人空間的列解析成「成員」（名字取自「欢迎…加入」，點開個人資料）；沒有任何可顯示列的分頁不畫；排行分頁改用 `PinnedThreadGroup.isRank` 標記，不再靠索引 6（拿掉空分頁後索引會變）。解析抽成 `HomepageBloc.parsePinnedThreadGroups`。
- 驗證：test_185（`test/data/homepage_kahrpba_tabs_x5.html`，2026-10-01 實際區塊，使用者已去識別化）。


## 46. 巢狀引用框下方的大片空白（GitHub #158，2026-10-02）

- 現象：活動帖 tid 1267109 全文包在四層 `<blockquote>` 裡，App 在內文結束後留下比內文還長的空白，外面三層的引用豎線一路延伸。
- 事實（2026-10-02 測試帳號唯讀，未回帖）：四層引用同時開、同時關；最內層結尾是隱藏內容區塊加 `<br />`。
- 根因：`_buildBlockQuote` 回傳 `[WidgetSpan(引用框), emptySpan]`，靠 `\n` 讓後面的文字換行。引用框是外層引用的最後一個元素時，這個 `\n` 結束的空白末行在 Flutter 會和前一行（整個內層引用框）一樣高，每包一層高度就翻倍（實測內層 2119 → 4258 → 8536 → 17092）。最外層 `munchElement` 本來就會刪尾端換行，巢狀內容沒刪。
- 修正：引用框內容在包進 `QuotedText` 前刪掉尾端的換行與純空白文字，做法同折疊區塊與 details 卡片。網頁上區塊尾端的 `<br>` 本來就不會多一行，行為一致。
- 驗證：test_186（自組結構，不含原帖內容）：兩層、活動帖四層結構、引用後接文字仍換行。修正前前兩項失敗（差 96px、1624px）。

## 47. 取下第二稱號誤報失敗（GitHub #160，2026-10-02）

- 現象：取下稱號後提示載入錯誤，網頁上其實已取下。日誌：`failed to set title 0: current title is 674, message=设定成功…`。
- 事實（2026-10-02 測試帳號唯讀）：沒有裝備稱號時，「当前使用的称号」區塊內只有 `<p class="emp">您当前还没有装备称号哦...</p>`，沒有 `table.dt`。
- 根因：`SecondaryTitle.parseTitlesPage` 在區塊裡找不到表格時退回「頁面第一個 `table.dt`」，那是「当前拥有的称号」，第一列被當成正在使用，核對失敗。
- 修正：只有找不到區塊標題時才依表格順序退回；區塊存在但沒有表格＝未裝備。
- 驗證：test_187（自組頁面）：有裝備、未裝備、無區塊標題的舊版面。修正前「未裝備」案例得到 `[674]`。未實測取下（會改動帳號狀態，測試帳號也沒有稱號）。

## 48. App 內更新與互動檢視的後續修正、Windows App 內更新（PR #162 審查，2026-10-03）

### 48.1 審查的三項 P2

- 更新快取：`ReleaseUpdateRepository.cleanup(keepVersionCode)` 刪除快取目錄下直接的 `update-<code>-<ts>.(apk|zip|part)`：`.part` 一律刪，完整檔只留目前提供的新版版本碼；Windows 另刪 `staging-<code>`、`backup-<code>`。`UpdateDownloadCubit.restore` 每次檢查版本都會觸發，已是最新版時也會；清理不阻塞 restore（restore 只讀同版本的完整檔），下載開始前會先等清理完成，避免刪到正在寫的 `.part`。
- 互動視窗來源：`documentUrl` 改成 `https://p<SHA-256 前 62 位>.invalid/document.html`，每個（帳號、來源頁、樓層）各自是一個可註冊網域。原本都在 `tsdm.invalid` 底下，帖子腳本可以用 `Domain=tsdm.invalid` 的 Cookie 跨帖子、跨帳號傳資料。
- NAT64：`publicAddress` 遇到 `64:ff9b::/96` 時取最後 4 bytes，套用原本的 IPv4 規則。

### 48.2 Windows App 內更新

- 資產：`tsdm_client-windows.zip`（內含 `tsdm_client/` 資料夾），版本碼不加 ABI 位數。下載、大小與 SHA-256 核對、重啟後恢復，都和 Android 共用同一套流程（`UpdateTarget`）。快取放在 application support 的 `updates/`。
- 安裝（`WindowsUpdateInstaller`）：
  1. 前提檢查：執行檔必須是 `tsdm_client.exe`，旁邊要有 `flutter_windows.dll`（debug 執行或不明的資料夾配置不處理）；資料夾要可寫入（Program Files 會提示搬家）。
  2. 解壓到 `staging-<code>`：每個項目都必須在 `tsdm_client/` 底下，不能有 `..`、反斜線或磁碟代號，解壓結果必須含 exe 和 engine。
  3. 寫入 `apply-update.ps1`（純 ASCII），用 detached 方式啟動 `powershell.exe`，約 0.8 秒後 App 自行結束。
  4. 腳本流程：等 App 行程結束，備份「新版會覆蓋到的舊檔」，逐檔複製（每檔重試 20 次），完成後重新啟動 App。換檔失敗時，只還原實際換過的檔案，並刪除新增的檔案。日誌寫在 `updates/update.log`。
  5. 只寫入 release 裡有的檔案，資料夾裡其他檔案不動；使用者資料本來就在 AppData。
- 驗證：
  - test_188：清理、Windows 資產與恢復、解壓的路徑檢查（含 zip-slip）、安裝參數、不可寫入、Windows 卡片文字。
  - 在實機 Windows 用真的腳本、舊版資料夾（885 檔）加 1.30.0 檔案驗證三種情況：
    - 成功：檔案與新版 SHA-256 一致，資料夾裡的其他檔案保留，App 自動重開。
    - 檔案被鎖、連讀取都不行：在備份階段就停下，沒有改任何東西。
    - 檔案可讀不可寫：換檔失敗後還原，結果與舊版 SHA-256 一致。
  - 未做：在 App 內實際按下安裝的完整流程（需要用含此功能的 Windows 版，從舊版更新到新版才能驗）。

## 49. 互動內容的閃退、誤判與顯示（GitHub #165，2026-10-03）

- **閃退**：日誌顯示 7:39:42 打開互動視窗、7:39:53 返回帖子，7:39:55 App 重新啟動。`InteractiveHtmlImages.close()` 在 `onDestroy`（主執行緒）取消請求、`evictAll` 連線池，會關閉 TLS socket；TLS 關閉要寫網路，Android 會丟 `NetworkOnMainThreadException`，OkHttp 的 `closeQuietly` 對 RuntimeException 會再丟出，最後讓整個行程結束。現在 `close()` 立刻拒絕新的載入，socket 改在背景執行緒關閉，並吞掉例外。沒有 logcat，這是依時間點和程式推斷的最可能原因。
- **誤判**：論壇自己加在每則訊息的三種標記都被當成作者寫的互動內容：
  - 圖片的 `onmouseover="img_onmouseoverfunc(this)"`
  - 正文開頭的 `<script>replyreload += ',' + pid;</script>`

  前兩者現在視為論壇原生；作者自己寫的 handler、script、按鈕照樣算。折疊區塊的原生按鈕帶 `class="spoilerbutton"`，原本就已排除（PR #166 審查後拿掉了多餘的「沒有 class 也排除」規則）。
- **細長豎條**（tid 1267377）：全文包在四層 `<blockquote>`。互動視窗沒有論壇的樣式表，瀏覽器預設每層左右各留 40px，四層就把手機寬度吃光了。文件現在加上論壇的引用框樣式（左邊框、不縮排右側），`overflow-wrap` 也從 `anywhere` 改成 `break-word`，避免表格的最小寬度被壓成一個字。
- **延遲載入圖片**：論壇把圖片網址放在 `file`／`zoomfile`，沒有 `src`。互動視窗沒有論壇的載入腳本，所以圖片空白。現在這兩個屬性也列入允許的圖片清單；`src` 空白或是 `none.gif` 佔位圖時，文件載入後改用 `file`。
- **語言**：Dart 端把 `LocaleSettings.currentLocale.languageTag` 傳給原生；`InteractiveHtmlActivity.Labels` 有簡體、繁體、英文三組文字，沒收到語言時才依系統語言。
- **橫屏安全區**：`layoutInDisplayCutoutMode = SHORT_EDGES`，背景延伸到瀏海；原本的 insets padding（systemBars、displayCutout、ime）讓控制列和頁面避開瀏海。
- **驗證**：
  - test_189：用實際帖子結構（名字已替換）驗證貼圖回覆、四層引用活動帖不算互動，作者自己寫的 handler、script、按鈕照樣算；interactive_post_viewer_test 驗證會傳出語言。
  - 原生 InteractiveHtmlPolicyTest：引用樣式、延遲載入圖片、`Labels`、`close()` 立即返回並拒絕新的載入。
  - 未在實機上重現閃退。

## 50. 0 點到 1 點的簽到被記成已簽（2026-10-06 回報）

- 現象：不能自動簽到，App 顯示「已簽到」，網頁上「今天未簽到」。回報版本 1.31.1+122。
- 事實（2026-10-06 測試帳號唯讀 GET，未簽到）：
  - 簽到頁寫著「本社区规定的签到时间是自1:00到23:59时止」。
  - 不能簽到時，頁面標題是 `<h1 class="mt">您今天已经签到过了或者签到时间还未开始</h1>`，「已簽」和「還沒開放」都是這一句。
  - 右側「簽到服務台」`div#qdmsgt` 會明確寫【今天未签到】或【今天已签到】，並附上次簽到時間。
- 根因：`_checkCheckinResultText` 先比對「已经签到」，0:00–0:59 的頁面就被判成 `CheckinResultAlreadyChecked`。手動和自動簽到都會因此記下今天的簽到時間，所以首頁顯示已簽到、按鈕停用，自動簽到當天也不再嘗試。
- 修正：
  1. 新增 `parseCheckinDeskStatus`：服務台寫【今天已签到】時，回報已簽到。
  2. 文字裡只要有「签到时间还未开始／还没有到」，就判為 `CheckinResultEarlyInTime`（不記錄），而且這項判斷放在「已经签到」之前。真的已簽過的帳號只是下次再試一次，論壇會再回「已簽到」，沒有副作用。
  3. 只寫「您今天已经签到过了」的回應，照舊判為已簽到。
- 驗證：test_190 用 2026-10-06 實際簽到頁的結構（帳號名已替換），涵蓋：
  - 0 點時段＋服務台未簽 → 未開放，不送出簽到。
  - 同樣的標題＋服務台已簽 → 已簽到。
  - 沒有服務台區塊的模稜兩可標題 → 不當成已簽。
  - 只說「已经签到」→ 已簽到。
  - 開放時段 → 照常送出簽到。

  修正前，第 1、3 項會得到 AlreadyChecked。
- 已知限制：已被誤記的帳號，當天首頁仍顯示已簽到，要到隔天才恢復；當天請在網頁補簽。

## 51. 論壇 App 接口（tsdmapp 插件）第一階段（2026-10-06）

- 背景：App 全靠抓網頁解析 HTML，論壇改版或改字就壞（簽到、通知漏收、首頁分頁…）。改由論壇插件 `tsdmapp` 提供固定 JSON：`plugin.php?id=tsdmapp:api&action=status|notify|checkin`。插件在 `~/discuz-plugin-work/projects/tsdmapp-work`（1.1.0：唯讀、只回本人資料、後台總開關、每帳號頻率限制 429）。
- App：`lib/features/tsdmapp/tsdmapp_api.dart`
  - `TsdmAppApi.ask`：用帶 Cookie 的同一個 client 問。回應不是 JSON（沒裝插件），或回 `error: off`（站方關閉），就一小時內不再問。429、斷線只影響這一次。
  - 提醒輪詢（`fetchNotificationWith` 有 timestamp 時）：先問 `notify&since=`。
    - 提醒、私信在 since 之後都沒有，公共消息也沒有未讀 → 不抓三頁，回空結果和論壇時鐘。
    - 有新東西 → 照舊抓三頁。網頁仍是顯示內容的來源，而且抓提醒頁就是論壇把提醒標為已讀的時機，行為不變。
    - API 回未登入 → 視同 session 過期。
    - 公共消息只看未讀：它的時間是撰寫時間（§45、#154）。
  - 簽到（`doCheckin`）：先問 `checkin`。
    - 已簽 → 已簽到，不再發請求。
    - 未開放 → 未開放（不記錄）。
    - 開放且未簽 → 照舊走網頁表單。
    - 未登入 → NotAuthorized。
    - 沒裝簽到插件，或拿不到 API 回答 → 照舊讀簽到頁（§50 的判斷）。
- 驗證：
  - test_191：閘門判斷；沒裝、關閉、429、斷線、舊版插件；提醒輪詢只發 1 個請求或照舊 4 個；簽到各狀態。
  - 依序回應網頁的舊測試（036、046、060、190）明確設定成「沒有 API」。
  - JSON 格式取自測試站插件 1.1.0 的實際回應。

## 52. App 內更新與互動檢視的審查修正（2026-10-06）

審查 App 內更新（#48）與互動檢視（#49）時找到 8 項問題，一次修正。

- **互動視窗不重建**：`InteractiveHtmlActivity` 原本沒有 `configChanges`，旋轉、調整視窗大小、切換深色模式都會重建 Activity、重新載入帖子，頁面裡的 JS 狀態（測驗進度、未送出的欄位）全部消失。manifest 現在宣告 `orientation|screenSize|screenLayout|smallestScreenSize|keyboardHidden|keyboard|navigation|density|uiMode`，`onConfigurationChanged` 只重新套用背景、標題與狀態文字的顏色及系統列明暗，並重新要求 insets；WebView 保持同一個。
- **互動判斷改從根本判別**：圖片、連結上的 `on*` handler 原本靠一份 Discuz 輔助函數清單判斷，清單外的論壇標記就誤判。現在收集帖子自己 `<script>` 定義的函數（`function NAME`、`NAME = function／箭頭函數`、`var/let/const NAME =`、`window.NAME =`），handler 符合以下任一項就算作者寫的：呼叫帖子自己定義的函數；不是單一呼叫（多條語句、`this.` 屬性賦值、`document.` 等）；參數裡有賦值或遞增；呼叫瀏覽器函數（`alert`、`open`…）；或是放在沒有實際 `href`（空白、`#`、`javascript:`）的連結上。其餘「單純呼叫一個帖子沒定義的函數」視為論壇標記。原本的已知清單保留，作為 `javascript:;` 連結上 `showWindow` 這類論壇寫法的例外。
- **檢視器文字來自 App 翻譯**：Dart 端在 `openHtml` 加上 `labels`（title、back、original、originalDescription、loading、loadFailed、openFailed、linkFailed、browserFailed、downloadInOriginal、pageMessage），取自 `postCard.interactiveHtml.viewer`（三語 i18n 已補）。`MainActivity` 轉成 Bundle 放進 intent extra，Activity 優先使用；缺少或空白的項目才退回 Kotlin 內建的三語表。
- **Windows 更新腳本必須回報已啟動**：`install()` 啟動 PowerShell 前先刪除舊的 `<updates>/apply-update.started`，並以新參數 `-Marker`、`-Nonce` 傳入隨機 nonce；腳本的第一個動作就是把 nonce 寫進該檔。App 最多等 5 秒，讀到相同 nonce 才排定 800 ms 後退出；沒讀到就丟出 `UpdateDownloadFailure.install`，App 不退出。腳本仍只含 ASCII。
- **App 沒退出時不再啟動第二個**：腳本以 `$exited` 記錄 App 是否在 60 秒內結束；沒結束時只寫日誌，不執行最後的 `Start-Process`。
- **下載前先檢查**：`UpdateInstaller` 新增 `preflight()`，回傳 null 表示可安裝。Android 一律 null；Windows 檢查是否為便攜版資料夾（`tsdm_client.exe` 旁有 `flutter_windows.dll`）以及可否寫入，分別回傳 `unsupported`、`installLocation`。`UpdateDownloadCubit.download()` 一開始就呼叫，失敗時直接顯示失敗、不下載；`install()` 仍會再檢查一次。
- **清理不再丟例外**：`ReleaseUpdateRepository.cleanup()` 改為攔下所有 `Exception`（包括 `UpdateDownloadException`、`MissingPluginException`）並寫入日誌（沒有 logger 時略過）；`download()` 等待清理時也忽略其錯誤，卡片不會停在「正在查找」。
- **雜湊移到背景**：`_matchesAsset` 先在主 isolate 檢查取消與檔案大小，再用 `Isolate.run` 呼叫 `ReleaseUpdateRepository.hashFile` 計算 SHA-256；計算期間無法中斷，但結束後若已取消就丟棄結果並拋出取消。
- **驗證**：
  - test_192：清理遇到三種例外仍完成且之後的下載會結束；背景雜湊的正確值與長度不符；雜湊期間取消會丟棄結果且保留檔案；非便攜版、不可寫入時下載前就失敗且沒有網路請求；腳本沒回報時不退出、舊 marker 不算數；腳本第一行寫 marker、只在 `$exited` 時重新啟動；新增的互動判斷正反例；三語 labels 的鍵與 Kotlin 端一致。
  - test_188、interactive_post_viewer_test 依新參數更新。
  - 原生：InteractiveHtmlActivityTest 驗證 manifest 的 configChanges、設定變更後 WebView 不重載且顏色跟著深色模式、畫面使用 App 傳入的文字；InteractiveHtmlPolicyTest 驗證 labels 的取用與退回。
  - 未在實機或 Windows 上執行更新腳本。

## 53. 論壇 App 接口第二階段：網頁 JSON 模式（2026-10-06）

- 插件 tsdmapp 1.2.0：網頁地址加上 `tsdmapp=json`。插件用全站 `common` 掛點擋掉論壇的最終輸出，頁面照常處理（所有權限與其他插件都照舊），結束時改回 JSON：
  - 白名單結構化欄位：主題、樓層、版塊、頁數。
  - `document`：App 解析器要用的區塊，從論壇最終輸出依位置原樣切出。不經 DOM 重新輸出，因為 libxml 會把網址裡的中文改寫成 `%XX`。樓層區的結尾以它後面固定出現的 `form#modactions` 定位，因為作者寫的 HTML 可能不成對。
  - `head`：原頁的 `<link>`（含 canonical）和宣告 `discuz_uid` 的腳本。檢舉連結要靠它們取得 tid 和目前登入的帳號。
- App：
  - `ThreadRepository.fetchThread` 和 `ForumRepository.fetchForum` 的請求都帶上 `tsdmapp=json`，回應交給 `tsdmAppPageDocument`：是 JSON 就以 `head` 加 `document` 重組精簡頁，是網頁就照原樣解析。後面的解析器不變。
  - 沒裝插件、裝的是舊版插件或插件關閉時，參數會被忽略，論壇照常回網頁，不會多一次請求。
  - 用 pid 找帖（`mod=redirect`）時論壇會轉址並丟掉參數，回的是網頁，照舊。
- 不接的頁面：
  - 個人資料：解析器依賴頁首 `#um`、外層 `div#wp`。
  - 版塊首頁：首頁的特殊區塊和使用者資訊。

  插件已支援這兩頁，App 之後再接。
- 驗證：
  - test_193 用測試站成對素材（網頁與 JSON，Carlos），涵蓋：
    - 帖子 5 種：一般、回覆可見、付費、第 2 頁、閱讀權限。每一樓的所有欄位（Post 的 map）、回覆參數、麵包屑、勳章、頁數都和網頁一致。
    - 版塊頁、無權限版塊。
    - JSON 裡沒有敏感欄位。
  - 測試站的 X5 模板用 `<li>` 列主題，App 只認正式站的 `<tbody>`，所以正式站樣式另外離線比對（不進 repo，頁面含真實使用者內容）：用測試帳號唯讀抓正式站 4 個帖子頁（40 樓）和 3 個版塊頁，以插件同一段切取程式產生精簡頁，App 解析結果全部一致。
  - 插件端的權限比對、升級預演見插件專案的 verify.md。

## 54. 論壇 App 接口第三階段（2026-10-06）

- 插件 tsdmapp 1.3.0–1.4.0：
  - JSON 模式擴及私信、收藏、搜尋（送出搜尋後的轉址會帶著參數）、勳章中心、稱號／成就／稱號商店（其他插件的 plugin.php 頁）、依 pid 找帖（轉址帶參數，放在錨點之前）。
  - 只處理 GET，不處理 AJAX（`inajax`）。
  - 確定要回 JSON 後，就把參數從請求裡拿掉。稱號插件會把目前網址寫進購買表單的回跳地址，帶著參數時 App 的安全檢查會拒絕那張表單。
  - `#ct` 一律切到頁尾 `#ft` 之前，因為首頁的 DIY 區塊不成對。
  - formhash 補在最前面：補在最後時，沒寫結尾的 `<form>` 會把它算進去。
  - 另外保留頁尾的 `checknewpm` 腳本（每日登入，#111）、`div.block_name`。
  - `status` 回傳 formhash（1.3.1）。
- App：
  - `withTsdmAppJson`（AJAX 網址不加）、`tsdmAppPageDocument`（重組的精簡頁包在 `div#wp.wp` 裡，因為有些解析器的選擇器經過它）、`tsdmAppPageHtml`（給把頁面當字串傳遞的地方用）。
  - 接上：私信紀錄頁（`fetchChatHistory`；聊天視窗是 AJAX，不接）、收藏三種列表、搜尋（`queryParameters` 加 `tsdmapp`）、我的稱號、稱號商店、成就、勳章中心、首頁（`ForumHomeRepository` 兩處）、個人資料。
  - 寵物中心的 formhash 先問 `status`，uid 相符才用，否則照舊讀 `pokemon:game`。
  - 首頁狀態的解析加 `HomepageBloc.parseStateForTest`（`@visibleForTesting`）。
- 驗證：
  - test_194 用測試站成對素材，涵蓋勳章中心、稱號、稱號商店、成就、首頁（狀態、分頁區塊、登入使用者、每日登入網址、紅包設定、formhash）、個人資料、搜尋，App 解析結果與網頁一致。
  - test_193 素材以 1.4.0 重抓。
  - 正式站樣式另外離線比對（不進 repo），涵蓋私信對話、收藏、搜尋、勳章、稱號、商店、成就、首頁、個人資料，全部一致。測試帳號沒有收藏、稱號、成就，這幾頁只比到空列表。

## 55. 通知重複拉取與 Windows 更新診斷（2026-10-07，#173、#172）

**#173 背景拉取常失敗。** 回報的 log 裡，3 次自動拉取失敗都是網路層錯誤（`Unable to resolve host`、timeout），同時間的一般網頁也一起失敗，與接口無關；另有 1 次 `notify` 被插件以 429（`error: busy`）擋下，之後改抓網頁成功。429 的原因是 Android 開了背景訊息服務（#80）時，App 內的 `AutoNotificationCubit` 與服務 isolate 的 `backgroundSyncTick` 各有一個計時器、同一間隔各拉一次，兩邊落在插件 3 秒的間隔內就撞上。

- **共用一次拉取**：新增 `NotificationPollSlot`（`lib/features/notification/utils/poll_slot.dart`），在共用資料庫的設定表記 `notificationPolledAt.<uid>`（毫秒）。`take()` 讀上次時間，距今不超過半個間隔就回 null（這次不拉），否則寫入現在時間並回傳這個時間戳（第二輪改為時間戳，供 `release()` 用）；時間在未來（時鐘被調回）不擋。兩個計時器不論相位差多少，每個間隔只會拉一次。
  - `AutoNotificationCubit._onTimeout`：取得 uid 後先 `take()`，失敗時記 debug、回到 ticking 狀態並結束；服務存進去的資料由既有的 `BackgroundSyncBridgeCubit` 帶進頁面。
  - `backgroundSyncTick`：確認已登入後先 `take()`，失敗回 `BackgroundSyncSkipped('polled by the app moments ago')`；App 存的資料，服務下次拉取時會判定為已知。新增選用參數 `now`（測試用）。
- **連不上時重試一次**：`NotificationRepository.fetchNotificationWith` 拆出 `_fetchNotificationOnce`。輪詢（有 `timestamp`）的結果若是 `HttpHandshakeFailedException` 且 `statusCode == null`（沒有任何回應：DNS、連線、逾時），等 `retryDelay`（預設 5 秒，建構子可設定）後整個流程再跑一次；有狀態碼的錯誤（含 429、5xx）不重試。

**#173 第二輪（2026-10-08）。** 測試包 1.33.1-test.1 回報：App 在前景或小窗模式時都正常；「純背景」時有一段時間沒有推送，之後一次拉到 21 條；兩台裝置同一網路。附的「log_2026-10-08.txt」是 App 自己的每日日誌（匯出檔名 `log_<日期>.txt`），只含兩段前景時間，中間沒有任何自動拉取紀錄；App 每次打開都記 `start app`，表示 UI isolate 在背景時已被系統回收，而服務通知的時間一直是 6:34，表示服務 isolate（同一程序）一直活著。所以純背景期間只有背景服務在拉，但它那段時間沒有拉到、也沒有存進任何東西（否則 11:01 不會一次「新」21 條）。要判斷是服務的 tick 失敗、被略過還是接口判定沒有新消息，需要服務自己的日誌 `tsdm_client_bg_<日期>.log`，但「查看歷史日誌」頁只列 `tsdm_client_<日期>.log`，使用者看不到也匯不出。這一輪：
- `DebugHistoricalLogPage` 的檔名正則接受 `tsdm_client_(bg_)?<yyyyMMdd>.log`，`HistoricalLog.background` 標記服務日誌；列表標題「日期 · 背景服務」（三語 `viewHistoryLog.backgroundService`）、圖示 `sync`，同一天 App 的在前；匯出檔名 `log_bg_<日期>.txt`。
- `NotificationPollSlot.take()` 改回傳取得的時間戳（null 表示略過），新增 `release(storage, uid, slot)`：存的值仍是這個 slot 時清為 0，讓另一邊可以立刻拉；之後另一邊已取走的不動。`AutoNotificationCubit._onTimeout` 拉取失敗時 release；`backgroundSyncTick` 的 `syncAll` 失敗或結果不是 `NotificationSyncResultSuccess` 時 release。避免 App 在背景拉取失敗（Kotlin client 逾時）卻佔掉服務那一輪。
- 驗證：test_195 新增「失敗的拉取把這一輪還回去、過期的 release 不影響新 slot」「服務連不上論壇時 release，App 可立刻拉」。
- **根因（同日稍後，使用者用 test.2 匯出服務日誌 `log_bg_2026-10-08.txt`）**：服務每分鐘的 tick 正常，但日誌裡有三段 67、76、229 分鐘的空白，各自的開頭都是一個 tick 剛 `build client without stored cookie` 就沒了下文，空白結束時才出現那個請求的錯誤（例如 8:03 發出的 privatepm 頁 GET 在 9:10 才報錯），而結束時間正好是使用者打開 App 的時間；最後一段 15:46 的 tick 到匯出時（16:18）仍未結束，16:00～16:01 的評分提醒因此漏掉。服務用的是 dart:io client（`buildDefaultDio(nativeHttp: false)`），`BaseOptions` 沒有任何 timeout；裝置休眠時系統把連線掛住，請求就一直不回，而 `backgroundSyncEntryPoint.tick()` 以 `ticking` 旗標跳過還在跑的 tick（而且不記 log），所以之後每一輪都靜悄悄地被跳過，直到 App 打開、網路恢復、那個請求才報錯結束。Kotlin client 有 15 s／30 s 逾時，所以前景和小窗模式不受影響。
  - `buildDefaultDio`：`BaseOptions` 加 `connectTimeout` 20 s、`sendTimeout` 30 s、`receiveTimeout` 60 s（dart:io client 用於桌面版與背景服務；比 Kotlin 寬，因為插件頁面較慢）。
  - `backgroundSyncTick` 新增 `deadline`（預設 `backgroundSyncDeadline` 3 分鐘）：`syncAll().run().timeout()` 逾時當作 `HttpRequestFailedException(null)`，記 warning，release poll slot，回 `BackgroundSyncSkipped('sync failed: …')`；下一輪重新建 client 拉取。
  - `tick()` 跳過仍在跑的 tick 時記 debug。
  - 驗證：test_195「論壇永不回應的 tick 在 deadline 結束並把這一輪還回去」。
- **對抗性審查（2026-10-09）修正**：
  - `take()` 原本在 `prepareNetwork`／`refreshCookieCache` 之前，這兩步失敗沒有 release，App 半個間隔內也不拉，兩邊都不拉。改成拿到 cookie 後、`syncAll` 前才 take，整段 `try/finally`，不是 `Success` 一律 release（含例外）。
  - deadline 只放棄等待、不中止請求；放棄的那輪晚點完成時，`NotificationSyncAllRepository._currentInfo` 是共用欄位，它的結果會 append 進下一輪的 `finished`，下一輪明明成功卻回報上一輪的失敗（或推送上一輪的 latest）。`syncAll` 改用區域 list 回傳自己這輪的結果，`_currentInfo` 只做進度廣播；tick 取 `finished` 裡本帳號的最後一筆。
  - 放棄的那輪晚點成功時，列已經存進資料庫但沒有推送，之後也不會再算新。`backgroundSyncTick` 新增 `onLate`：逾時後把那個 future 接到 `_outcomeOf()`（重讀設定判 Disabled／Stale），交給 entry 的 `report()`，與正常結果同樣推送、`invoke(synced)`。deadline 由 3 分鐘改 6 分鐘，高於 client 逾時加一次重試的最壞情況（約 330 s）。
  - 5 秒重試讓 `AutoNotificationCubit` 停在 Pending，登入／切換帳號等 3 秒就被拒；`fetchNotificationWith` 加 `retry` 參數，只有 `NotificationSyncAllRepository`（背景服務、同步全部帳號）帶 `retry: true`，App 內自動同步不重試。
  - 既有 bug：`_onTimeout` 先 `emit(Pending)` 再檢查 uid，未登入時狀態永遠 Pending，登出後再登入被 login_form 拒絕直到重啟。改成有 uid 才 emit Pending。
  - `take()` 的半個間隔由 `<` 改 `<=`，兩個計時器恰好差半個間隔時不再每輪都拉兩次。
  - `exitApp` 在 `exit(0)` 前 `closeLogSink()`（2 秒上限），關閉前的錯誤才會寫進檔案。
  - 歷史日誌檔名正則 `\.log$` 跳脫、日期要是真日期（`20261399` 不列）。
  - Windows 更新：App 等不到腳本回報（20 秒）時寫 `apply-update.started.<nonce>.cancelled`，腳本在 App 結束後、動任何檔案前檢查到就記錄並退出（否則遲到的腳本會在使用者之後自行關閉 App 時換檔重開，重試時兩支腳本同時換檔、開兩個實例）；`cleanup()` 刪超過一小時的取消檔。`$exited` 預設 `$false`，只在確認結束後設 `$true`；`Write-Log` 與清空日誌包 try/catch，日誌寫不進去不會讓腳本在重啟 App 前終止；`New-Item -Path`／`Copy-Item -Destination`／`Start-Process -FilePath` 會把 `[ ]` 當萬用字元，改用 `[System.IO.Directory]::CreateDirectory`、`[System.IO.File]::Copy`、`ProcessStartInfo`。腳本仍只含 ASCII。
  - 驗證：test_195 新增 prepareNetwork 失敗後 App 可立刻拉、兩輪 `syncAll` 重疊各回自己的結果、逾時後晚到的結果交給 `onLate`、未登入時不停在 Pending、取消檔與腳本的取消檢查、`$exited` 預設與 .NET 呼叫；`powershell.exe` 斷言改為同時接受完整路徑（Windows 開發機）。

**#172 Windows App 內更新沒有套用。** 回報附的是之後手動重開的 log，沒有更新過程，`update.log` 也沒附，無法確定斷在哪一步。依症狀（App 關閉、沒有重開、仍是舊版）只可能是腳本等不到 App 結束而放棄，或腳本在換檔前被中斷；換檔中途失敗會還原並重開舊版，不符合。這次先補強並讓下次回報能看出原因：

- `exitApp()`：`StorageProvider.dispose()` 加 3 秒逾時並攔下所有錯誤，桌面版之後一定執行 `exit(0)`。原本 dispose 出錯時 `exit` 不會執行，而安裝流程是以 `unawaited` 呼叫，錯誤無人處理、App 不退出。
- 更新腳本：寫完 marker、清空日誌後立刻記 `started, waiting for the app (process N) to exit`，App 結束後記 `the app exited`；`WaitForExit` 由 60 秒延長為 600 秒。腳本仍只含 ASCII。
- `WindowsUpdateInstaller.reportLastAttempt()`：`apply-update.started` 存在時，把 `update.log` 全文以 info 寫進 App 日誌，再刪除 marker，因此每次嘗試只回報一次。`main.dart` 在 Windows 啟動時以 `unawaited` 呼叫，錯誤只記 warning。
- 啟動日誌的分隔行加上 `appFullVersion`（版本、commit、日期）。
- 第三個測試包（wintest.3）2026-10-08 回報「可以了，测试成功」，附的 log 以 1.33.0 正式版啟動（分隔行沒有版本號，是 1.33.0 的格式）。
- 第一個測試包（1.33.0-wintest.1）回報：按安裝後顯示「無法開始更新」、App 沒退出，日誌裡沒有任何更新紀錄。也就是 5 秒內沒讀到 marker（或 PowerShell 啟動不了），但看不出是哪一種。第二輪修正：
  - 等 marker 的時間由 5 秒延長為 20 秒：冷啟動的 PowerShell 加上防毒掃描腳本，可能超過 5 秒。
  - 以 `%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe` 的完整路徑啟動（`powershellPath`），檔案不存在時才退回 `powershell.exe`。
  - `install()` 記錄更新資料夾與安裝資料夾、解壓完成、啟動的程式；檔案錯誤與 `ProcessException` 記 error。等不到 marker 時記錄腳本是否還在（防毒刪除）、marker 與 `update.log` 的內容。
  - `UpdateDownloadCubit` 的下載、安裝失敗都記 warning，附上失敗種類或例外。
- 第二個測試包（wintest.2）回報的 log：`release unpacked, starting C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe`，20 秒後 `script present, marker missing, log missing`，兩次一樣；只有 Defender，沒有提示，檔案都在。PowerShell 有啟動但腳本第一行都沒執行。
- **根因：`ProcessStartMode.detached`。** Dart 的 `process_win.cc` 對非 attached 模式加 `DETACHED_PROCESS`（子程序沒有任何主控台），std handle 指向 NUL；一般模式則加 `CREATE_NO_WINDOW`（隱藏的主控台）並接 pipe。在使用者的 Windows 上以 P/Invoke `CreateProcessW` 重現（`%TEMP%\tsdm-ps-test`，假的 App 程序與目標資料夾）：
  - `DETACHED_PROCESS` + NUL：powershell.exe 立刻結束、exit code 0，marker、日誌都沒有，與回報完全一致。
  - `CREATE_NO_WINDOW` + NUL：marker 寫入，腳本等到假 App 結束，`backed up 2 files`、`installed 3 files`，目標資料夾其他檔案保留。
  - `CREATE_NO_WINDOW` + pipe、父程序立刻結束（等同 App 退出後 pipe 斷掉）：腳本照常跑完。
  - 修正：`_launchDetached` 改用一般模式 `Process.start`，並 `drain` stdout／stderr。Windows 不會因父程序結束而終止子程序，Dart 也沒有用 Job object。腳本的腳本本身沒有改。
- 未處理的可能性：若 App 由會在結束時終止子程序的 Job（某些啟動器）啟動，PowerShell 會跟著被結束。腳本日誌只會停在 `started`，下次回報可以看出來；屆時再考慮脫離 Job 的啟動方式。
- **驗證**：
  - test_195：兩個輪詢者在半個間隔內第二個略過、下一個間隔照常；七種相位差下十分鐘內都只拉 10～11 次；帳號互不影響、時鐘調回不擋；App 剛拉過時服務的 tick 略過且沒有發出請求；第一次完全連不上時重試成功、持續連不上只重試一次、有狀態碼的錯誤不重試；腳本含啟動與退出的日誌、等待 600 秒、marker 寫在日誌之前、全 ASCII；上次嘗試的日誌只寫進 App 日誌一次並刪除 marker；腳本沒回報時日誌記下更新資料夾，以及腳本、marker、日誌的狀態，非 Windows 環境退回 `powershell.exe`。
  - test_090 的 tick 改用相隔一分鐘的 `now`。
  - 未在實機或 Windows 上執行。
## 56. 評分視窗按帖保留（論壇回報：連續撒糖變慢，2026-10-08）

- 回報：「如果去掉這個刷新的機制，撒糖會很快；之前 App 撒糖不會刷新」。調查：帖子頁在評分後本來就不重載（§35）；每次評分慢在 `RatePostPage` 一開啟就 GET 評分視窗（`fetchInfo`），轉圈結束才有表單，一樓一次。視窗內容除了 `pid` 和「今日剩餘」之外（formhash、分數列與區間、預設理由、`sendreasonpm` 是否強制、referer、handlekey）同一帳號在同一帖裡都相同；TSDM 允許連續評分，formhash 數天才換（§35.2）。
- `RateWindowCache`（`lib/features/rate/repository/rate_window_cache.dart`）：以「登入 uid／tid」為鍵保留最後一次抓到的 `RateWindowInfo`，`maxAge` 30 分鐘；沒有登入 uid（`SettingsRepository.loginUid` 為 0）時不保留。`tidOf()` 從 rateAction 網址取 tid。`put()` 在每次抓到視窗時（首次、背景、被拒後重抓）呼叫；`putRated()` 在評分成功時把送出的各分數（取絕對值）從「今日剩餘」扣掉再保留，剩餘或分數不是整數的欄位不動。
- `RateBloc._onRateFetchInfoRequested`：有保留的視窗時直接 `gotInfo`，`info` 用保留的視窗換上這次的 `pid`，不經過 `fetchingInfo`；接著在同一個 handler 裡抓這一樓的視窗：成功就 `put()`，而且只在 `status` 仍為 `gotInfo` 且頁面的 pid 沒變時以新視窗取代 `info`（使用者已送出就不動）；論壇拒絕這一樓（`RateInfoWithErrorException`，例如不能重複評、不能評自己）且仍在 `gotInfo` 時照舊 `failed`＋`shouldRetry=false`，頁面關閉並顯示原因；其他錯誤忽略，保留的視窗照用，過期的 formhash 會被論壇以訊息拒絕、進入 `rateFailed` 重抓。沒有保留時流程不變。
- 不做的：跨帳號、一鍵全樓、免開頁直接套範本送出。
- 對抗性審查（2026-10-09）修正四項：
  - 保留的表單讓理由下拉（`showDialog`）或範本頁可以疊在評分頁上；論壇此時拒絕這一樓，listener 的 `pop()` 關掉的是上面那層，評分頁留在 `failed` 永遠轉圈。listener 在 `shouldRetry == false` 時先 `popUntil` 回到評分頁自己的 route 再 pop。
  - 評分送出前發出的視窗 GET 在送出後才回來，`put()` 會把扣過的今日剩餘蓋回去：kept 分支與 `_refreshInfo` 都記下發出時的 `_rateCount`，回來時不同就不存。
  - `copyWith(pid:)` 漏改 referer 的 `#pid`：改用 `RateWindowCache.forPost()` 同時換 pid 與 referer 錨點（論壇只拿 referer 跳轉，無功能影響）。
  - 被拒的評分重抓視窗時論壇也拒絕這一樓（自己的樓、太舊）：`_refreshInfo` 現在和首次載入一樣 `failed`＋`shouldRetry=false` 關頁顯示原因，不再留下送不出去的表單。
  - `put()` 順手清掉過期項目。
  - 驗證：test_098 新增四項（對話框開著時拒絕仍關頁、晚到的視窗不蓋回扣分、referer 帶新 pid、被拒後重抓也被拒則關頁）。
- 驗證（test_098 新群組）：評完 A 樓再開同帖 B 樓，B 的視窗還沒回來時表單已在、天使币剩餘 20→15、此時送出用保留的 formhash 與 B 的 pid；B 的視窗先回來時剩餘與 formhash 換成論壇的；另一帖先轉圈再有表單；論壇拒絕 B 樓時頁面關閉並顯示原因、沒有送出；快取按帳號與帖分開、30 分鐘過期、扣分計算（'5'、''、'-3' → 15、40、37）。

## 57. 評分成功後留在頁面（2026-10-09）

- 需求：按「評分」成功後不跳回帖子，更新剩餘後可以直接再評同一樓；分數和理由保留；成功提示放在按鈕上方。
- `RateState.justRated`：最後一次送出被接受且之後沒再送出。`_onRateRateRequested` 成功時以 `RateWindowCache.rated()` 算出扣掉這次分數的視窗、`put()` 進快取，emit `gotInfo`＋`justRated: true`，接著 `_refreshInfo()` 背景重抓（和被拒時同一條路）；重抓回來時只在 `rate == _rateCount` 且狀態仍是 `rateFailed` 或 `gotInfo && justRated` 才取代 `info`。送出時 `justRated` 清掉。kept 分支的背景抓取也改成送出過就不存、不顯示（否則舊視窗會把剛扣的數字蓋回去）。
- 頁面：移除成功 snackbar 與相關的 `_visibleRateSuccess`／`_openRatePages` 機制、不再 `pop`；`justRated` 時在送出鈕上方顯示 `AppNoticeBanner(tr.success)`（info 色），被拒的原因橫幅優先。`RateStatus.success` 保留但不再使用。
- 驗證：test_098 改寫：成功後頁面仍在、提示在按鈕上方、分數保留、剩餘 20→15、再送一次用重抓後的 formhash、剩餘隨論壇答覆更新；被拒的原因取代成功提示；「同帖下一樓」各測試改為評完先返回再開下一樓，並多一個重抓視窗的答覆。

