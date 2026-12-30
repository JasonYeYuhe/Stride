#!/usr/bin/env python3
"""Drive a Stride App Store release through the ASC API, per platform, idempotently.

    scripts/release.py prepare 1.2.1     # create the version records + What's New
    scripts/release.py finish  1.2.1 15  # attach build N, then submit for review
    scripts/release.py release 1.2.1     # after approval + the device check: go live
    scripts/release.py cancel  1.2.1     # pull a version out of review (e.g. to swap its build)
    scripts/release.py show    1.2.1     # report state without changing anything
    scripts/release.py finish  1.4.0 22 --platform IOS   # one platform only
                                         # (prepare/finish/release/cancel; show reports both)

Nothing else is accepted: `--platform` is written as two words, and an argument the command does
not take (`--platform=MAC_OS`, `-p MAC_OS`, a bare `MAC_OS`, a misspelt option) is refused before
anything reaches App Store Connect.

Versions are created with releaseType MANUAL: an approved version waits in
PENDING_DEVELOPER_RELEASE until `release` is run. It used to be AFTER_APPROVAL, so an
approval could publish a build before anyone had tapped a sign-in link on a real device —
1.3.0 was switched to MANUAL while already in review (2026-09-28) for exactly that.

Why this exists: scripts/asc_api.py is platform-blind (it grabs versions[0] and
hopes) and still posts to appStoreVersionSubmissions, which Apple replaced with
reviewSubmissions — that is why 1.2.0's final submit had to be finished by hand in
Chrome. Every step here is re-runnable: it looks for the object first and only
creates what is missing, so a half-finished release is fixed by running it again.
"""

import re, sys, time
sys.path.insert(0, __file__.rsplit("/", 1)[0])
import asc_api as a

PLATFORMS = ["IOS", "MAC_OS"]
LOCALES = ["en-US", "zh-Hans", "zh-Hant", "ja", "ko", "es-ES"]
# The store page has one more locale than the copy below (RELEASE-1.5.2.md S2): es-MX, which the
# App Store shows in Mexico, Latin America and to Spanish readers in the US, says what es-ES says.
STORE_LOCALES = {**{l: l for l in LOCALES}, "es-MX": "es-ES"}

WHATS_NEW_BY_VERSION = {
  "1.2.1": {
    "en-US": "Fixes a bug that stopped Stride from reporting crashes, so any problem "
             "you hit now reaches us and gets fixed faster. No changes to your habits or data.",
    "zh-Hans": "修复了崩溃上报失效的问题——现在你遇到的任何异常都能传回来,修得更快。习惯和数据不受影响。",
    "zh-Hant": "修正了當機回報失效的問題——現在你遇到的任何異常都能傳回來,修得更快。習慣與資料不受影響。",
    "ja": "クラッシュレポートが送信されない不具合を修正しました。問題が届くようになり、修正が早くなります。習慣とデータに変更はありません。",
    "ko": "충돌 보고가 전송되지 않던 문제를 수정했습니다. 이제 문제가 접수되어 더 빨리 해결됩니다. 습관과 데이터는 그대로입니다.",
    "es-ES": "Corrige un fallo que impedía a Stride informar de los cierres inesperados, "
             "así cualquier problema nos llega y se arregla antes. Tus hábitos y datos no cambian.",
  },
  "1.2.2": {
    "en-US": "Widgets are here. Earlier versions shipped without them by mistake — add Stride "
             "to your Home Screen or Lock Screen. This update also fixes cross-device sync, "
             "which wasn't saving your check-ins to the server or carrying deletions between "
             "devices, and corrects streaks for \u201cSpecific days\u201d habits in time zones "
             "behind UTC.",
    "zh-Hans": "小组件回来了 —— 之前的版本因失误没有打包进去,现在可以把 Stride 添加到主屏幕和锁定屏幕。"
               "本次更新还修复了跨设备同步(此前打卡记录没有真正上传到服务器,删除也不会同步到其他设备),"
               "以及 UTC 以西时区下「指定日期」习惯连续天数计算错误的问题。",
    "zh-Hant": "小工具回來了 —— 先前的版本因疏失沒有打包進去,現在可以把 Stride 加入主畫面和鎖定畫面。"
               "本次更新也修正了跨裝置同步(先前打卡紀錄沒有真正上傳到伺服器,刪除也不會同步到其他裝置),"
               "以及 UTC 以西時區下「指定日期」習慣連續天數計算錯誤的問題。",
    "ja": "ウィジェットが使えるようになりました。これまでのバージョンでは手違いで含まれていませんでした。"
          "ホーム画面やロック画面に追加できます。今回の更新では、チェックインがサーバーに保存されず削除も"
          "他の端末に反映されなかったデバイス間同期の不具合と、UTCより西のタイムゾーンで「特定の曜日」の"
          "習慣の連続日数が正しく計算されない問題も修正しました。",
    "ko": "위젯을 사용할 수 있습니다. 이전 버전에는 실수로 포함되지 않았습니다. 홈 화면과 잠금 화면에 "
          "Stride를 추가해 보세요. 이번 업데이트에서는 체크인이 서버에 저장되지 않고 삭제도 다른 기기에 "
          "반영되지 않던 기기 간 동기화 문제와, UTC보다 서쪽 시간대에서 \u2018특정 요일\u2019 습관의 "
          "연속 일수가 잘못 계산되던 문제도 함께 수정했습니다.",
    "es-ES": "Ya están los widgets. Las versiones anteriores se publicaron sin ellos por error: "
             "añade Stride a tu pantalla de inicio o de bloqueo. Esta actualización también "
             "corrige la sincronización entre dispositivos, que no guardaba tus registros en el "
             "servidor ni propagaba las eliminaciones, y arregla las rachas de los hábitos de "
             "\u201cDías concretos\u201d en zonas horarias al oeste de UTC.",
  },
  "1.2.3": {
    "en-US": "A reliability release for anything you track across devices.\n\n"
             "\u2022 Sync keeps the newer edit. A device coming back online no longer "
             "overwrites a measurable habit you logged elsewhere, and edits made offline now "
             "reach your other devices.\n"
             "\u2022 Checking off a measurable habit from the widget, watch or Siri adds to the "
             "day instead of erasing it.\n"
             "\u2022 Best streak and completion rates now follow each habit\u2019s schedule, so "
             "\u201cMon/Wed/Fri\u201d and \u201c3\u00d7 a week\u201d habits are scored the way "
             "you actually do them.\n"
             "\u2022 Reminders stop when you delete or archive a habit.\n"
             "\u2022 Reopening the app the next morning shows today, not yesterday, and the "
             "widget refreshes as soon as anything changes.\n"
             "\u2022 Purchases that can\u2019t be verified now say so instead of failing quietly, "
             "and Pro unlocks right at launch.\n"
             "\u2022 The whole app is translated \u2014 onboarding, templates, the habit editor, "
             "Weekly Review and more no longer fall back to English.",
    "zh-Hans": "这是一次围绕可靠性的更新，尤其是多设备同步。\n\n"
               "\u2022 同步以较新的修改为准：久未联网的设备重新上线，不会再覆盖你在别处记录的计量型习惯；"
               "离线时的修改现在也能同步到其他设备。\n"
               "\u2022 从小组件、手表或 Siri 打卡计量型习惯时，会在当天的记录上累加，而不是清空。\n"
               "\u2022 最佳连续和完成率会按习惯自身的频率计算，「周一/三/五」和「每周 3 次」这类习惯"
               "不再被当成每天都要做。\n"
               "\u2022 删除或归档习惯后，对应的提醒会一并取消。\n"
               "\u2022 隔夜再打开 App 会显示今天而不是昨天；数据一有变化，小组件立即刷新。\n"
               "\u2022 无法验证的购买会给出明确提示，不再无声失败；启动时立即解锁 Pro。\n"
               "\u2022 全应用完成本地化：引导页、模板、习惯编辑器、每周回顾等不再显示英文。",
    "zh-Hant": "這是一次圍繞可靠性的更新，尤其是多裝置同步。\n\n"
               "\u2022 同步以較新的修改為準：久未連網的裝置重新上線，不會再覆蓋你在別處記錄的計量型習慣；"
               "離線時的修改現在也能同步到其他裝置。\n"
               "\u2022 從小工具、手錶或 Siri 打卡計量型習慣時，會在當天的紀錄上累加，而不是清空。\n"
               "\u2022 最佳連續和完成率會按習慣自身的頻率計算，「週一/三/五」和「每週 3 次」這類習慣"
               "不再被當成每天都要做。\n"
               "\u2022 刪除或封存習慣後，對應的提醒會一併取消。\n"
               "\u2022 隔夜再打開 App 會顯示今天而不是昨天；資料一有變化，小工具立即刷新。\n"
               "\u2022 無法驗證的購買會給出明確提示，不再無聲失敗；啟動時立即解鎖 Pro。\n"
               "\u2022 全應用完成在地化：導覽頁、範本、習慣編輯器、每週回顧等不再顯示英文。",
    "ja": "複数の端末で使うときの信頼性を高める更新です。\n\n"
          "\u2022 同期は新しい編集を優先します。久しぶりに接続した端末が、他の端末で記録した"
          "数値型の習慣を上書きすることはなくなりました。オフライン中の編集も他の端末に届きます。\n"
          "\u2022 ウィジェット、Apple Watch、Siri から数値型の習慣を記録すると、その日の記録に"
          "加算されます（消えなくなりました）。\n"
          "\u2022 最長記録と達成率が習慣ごとの頻度に従うようになり、「月・水・金」や「週3回」の"
          "習慣も実際のやり方どおりに評価されます。\n"
          "\u2022 習慣を削除・アーカイブすると、その通知も止まります。\n"
          "\u2022 翌朝アプリを開くと昨日ではなく今日が表示され、変更があるとウィジェットがすぐ"
          "更新されます。\n"
          "\u2022 確認できなかった購入は理由を表示するようになり、起動直後に Pro が有効になります。\n"
          "\u2022 アプリ全体を翻訳しました。オンボーディング、テンプレート、習慣の編集画面、"
          "週間レビューなどが英語のままになることはありません。",
    "ko": "여러 기기에서 쓸 때의 안정성을 높인 업데이트입니다.\n\n"
          "\u2022 동기화가 더 최신 편집을 유지합니다. 오랜만에 연결된 기기가 다른 기기에서 기록한 "
          "수치형 습관을 덮어쓰지 않으며, 오프라인에서 한 편집도 다른 기기에 전달됩니다.\n"
          "\u2022 위젯, 애플 워치, Siri에서 수치형 습관을 체크하면 그날의 기록에 더해집니다(지워지지 않습니다).\n"
          "\u2022 최고 연속과 달성률이 습관별 빈도를 따릅니다. \u2018월/수/금\u2019이나 \u2018주 3회\u2019 "
          "습관도 실제 방식대로 계산됩니다.\n"
          "\u2022 습관을 삭제하거나 보관하면 해당 알림도 함께 중지됩니다.\n"
          "\u2022 다음 날 아침 앱을 열면 어제가 아닌 오늘이 표시되고, 변경 사항이 생기면 위젯이 바로 갱신됩니다.\n"
          "\u2022 확인할 수 없는 구매는 이유를 알려 주며, 실행 즉시 Pro가 적용됩니다.\n"
          "\u2022 앱 전체를 번역했습니다. 온보딩, 템플릿, 습관 편집기, 주간 리뷰 등이 더 이상 영어로 "
          "표시되지 않습니다.",
    "es-ES": "Una actualización centrada en la fiabilidad, sobre todo entre dispositivos.\n\n"
             "\u2022 La sincronización conserva la edición más reciente: un dispositivo que vuelve "
             "a conectarse ya no sobrescribe un hábito medible que registraste en otro, y lo que "
             "editas sin conexión llega al resto de tus dispositivos.\n"
             "\u2022 Marcar un hábito medible desde el widget, el reloj o Siri suma al día en "
             "lugar de borrarlo.\n"
             "\u2022 La mejor racha y las tasas de cumplimiento siguen la frecuencia de cada "
             "hábito, así que \u201clunes/miércoles/viernes\u201d y \u201c3 veces por semana\u201d "
             "se puntúan como los haces de verdad.\n"
             "\u2022 Los recordatorios se cancelan al eliminar o archivar un hábito.\n"
             "\u2022 Al volver a la app a la mañana siguiente verás hoy, no ayer, y el widget se "
             "actualiza en cuanto algo cambia.\n"
             "\u2022 Las compras que no se pueden verificar ahora lo indican en vez de fallar en "
             "silencio, y Pro se activa nada más abrir la app.\n"
             "\u2022 Toda la app está traducida: la introducción, las plantillas, el editor de "
             "hábitos y el resumen semanal ya no aparecen en inglés.",
  },
  "1.3.0": {
    "en-US": "Backup and restore, a large widget, one-tap sign-in, and text that reads right "
             "in every language.\n\n"
             "\u2022 Export as JSON now saves a complete backup: every habit, group, schedule, "
             "target, note and check-in. On a device with no habits, Restore from Backup in "
             "Settings brings it all back, and Erase Local Data clears a device first if you "
             "need to.\n"
             "\u2022 A large Home Screen widget on iPhone and iPad (and extra large on iPad) lists "
             "up to eight habits, each one a tap to check off. Widgets also turn over to the new "
             "day at midnight on their own.\n"
             "\u2022 Tap the link in the sign-in email and Stride opens already signed in, with no "
             "code to copy. If your mail app opens the link as a web page instead, the code is "
             "still there to paste.\n"
             "\u2022 Turning on a reminder while creating or editing a habit now asks for "
             "notification permission first. On a new install, those reminders were never "
             "delivered.\n"
             "\u2022 Chart labels, the heatmap and Today now grow with larger text sizes and stay "
             "readable at the largest ones.\n"
             "\u2022 Text fixes: \u201c1 day\u201d and \u201c1 check-in\u201d instead of \u201c1 "
             "days\u201d and \u201c1 check-ins\u201d; the \u201cweeks\u201d label in Stats and "
             "the widget gallery are translated in every language; and choosing English in "
             "Stride\u2019s language setting now applies everywhere."
             "\n\u2022 Checking a habit again right after unchecking it works the first time. Before, it stayed unchecked until Stride was reopened.",
    "zh-Hans": "本次更新带来备份与恢复、大尺寸小组件、一键登录，并修正了各语言的文字问题。\n\n"
               "\u2022 「导出为 JSON」现在会保存完整备份：每个习惯、分组、重复周期、目标、备注和打卡记录。"
               "在没有任何习惯的设备上，用设置里的「从备份恢复」即可全部找回；如有需要，可先用"
               "「抹掉本地数据」清空设备。\n"
               "\u2022 iPhone 和 iPad 主屏幕新增大尺寸小组件（iPad 上还有超大尺寸），最多列出 8 个习惯，"
               "轻点即可打卡。小组件到午夜也会自动切换到新的一天。\n"
               "\u2022 点一下登录邮件里的链接，Stride 就会打开并完成登录，无需复制代码。如果邮件 App "
               "把链接作为网页打开，页面上仍有代码可以粘贴。\n"
               "\u2022 在新建或编辑习惯时开启提醒，现在会先请求通知权限。此前在新安装的设备上，"
               "这类提醒从未送达。\n"
               "\u2022 图表标签、热力图和「今天」页面会随更大的字体一起放大，在最大字号下也清晰可读。\n"
               "\u2022 文字修正：统计中的「周」单位和小组件库中的预览不再显示英文；在 Stride 的语言设置中"
               "选择英语后，所有文字都会切换为英语。"
               "\n\u2022 取消打卡后立即再次打卡，现在会马上生效。此前需要重新打开 Stride 才能打卡。",
    "zh-Hant": "本次更新帶來備份與恢復、大型小工具、一鍵登入，並修正了各語言的文字問題。\n\n"
               "\u2022 「匯出為 JSON」現在會儲存完整備份：每個習慣、分組、排程、目標、備註和打卡紀錄。"
               "在沒有任何習慣的裝置上，用設定裡的「從備份恢復」即可全部找回；如有需要，可先用"
               "「清除本機資料」清空裝置。\n"
               "\u2022 iPhone 與 iPad 主畫面新增大型小工具（iPad 上還有超大型），最多列出 8 個習慣，"
               "點一下即可打卡。小工具到午夜也會自動切換到新的一天。\n"
               "\u2022 點一下登入郵件裡的連結，Stride 就會開啟並完成登入，不必複製代碼。如果郵件 App "
               "把連結當成網頁開啟，頁面上仍有代碼可以貼上。\n"
               "\u2022 在新增或編輯習慣時開啟提醒，現在會先請求通知權限。先前在新安裝的裝置上，"
               "這類提醒從未送達。\n"
               "\u2022 圖表標籤、熱力圖和「今天」頁面會隨更大的字級一起放大，在最大字級下也清晰易讀。\n"
               "\u2022 文字修正：統計中的「週」單位和小工具庫中的預覽不再顯示英文；在 Stride 的語言設定中"
               "選擇英文後，所有文字都會切換為英文。"
               "\n\u2022 取消打卡後立即再次打卡，現在會馬上生效。先前需要重新開啟 Stride 才能打卡。",
    "ja": "バックアップと復元、大きいウィジェット、ワンタップでのログイン、そして各言語の表記を"
          "直した更新です。\n\n"
          "\u2022 「JSON で書き出す」で、習慣・グループ・スケジュール・目標・メモ・チェックインを"
          "すべて含む完全なバックアップを保存できるようになりました。習慣がないデバイスなら、"
          "設定の「バックアップから復元」ですべて戻せます。必要なら先に「ローカルデータを消去」で"
          "デバイスを空にできます。\n"
          "\u2022 iPhone と iPad のホーム画面に大サイズのウィジェットを追加しました（iPad では特大"
          "サイズも）。最大8つの習慣を表示し、タップひとつで記録できます。ウィジェットは午前0時に"
          "自動で新しい日に切り替わります。\n"
          "\u2022 ログインメールのリンクをタップすると、Stride が開いてそのままログインします。"
          "コードのコピーは不要です。メールアプリがリンクを Web ページとして開いた場合は、"
          "これまでどおりコードを貼り付けられます。\n"
          "\u2022 習慣の作成・編集中にリマインダーをオンにすると、先に通知の許可を求めるように"
          "なりました。これまで新しくインストールした端末では、この通知が届きませんでした。\n"
          "\u2022 グラフのラベル、ヒートマップ、「今日」の画面が大きな文字サイズに合わせて拡大し、"
          "最大サイズでも読みやすくなりました。\n"
          "\u2022 表記の修正：統計の「週」の単位とウィジェットギャラリーのプレビューが英語のまま"
          "表示されなくなりました。Stride の言語設定で英語を選ぶと、すべての表示が英語になります。"
          "\n\u2022 チェックを外した直後に同じ習慣をもう一度チェックすると、すぐに記録されるようになりました。これまではアプリを開き直すまでチェックされないままでした。",
    "ko": "백업과 복원, 대형 위젯, 탭 한 번으로 로그인, 그리고 모든 언어의 문구를 바로잡은 "
          "업데이트입니다.\n\n"
          "\u2022 \u2018JSON으로 내보내기\u2019가 이제 습관, 그룹, 반복 주기, 목표, 메모, 체크인을 모두 "
          "담은 완전한 백업을 저장합니다. 습관이 없는 기기에서는 설정의 \u2018백업에서 복원\u2019으로 "
          "모두 되돌릴 수 있고, 필요하면 \u2018로컬 데이터 지우기\u2019로 기기를 먼저 비울 수 있습니다.\n"
          "\u2022 iPhone과 iPad 홈 화면에 대형 위젯이 추가되었습니다(iPad에서는 초대형도). 습관을 "
          "최대 8개까지 보여 주며, 탭 한 번으로 체크할 수 있습니다. 위젯은 자정이 되면 알아서 새 "
          "날로 넘어갑니다.\n"
          "\u2022 로그인 이메일의 링크를 탭하면 Stride가 열리면서 바로 로그인됩니다. 코드를 복사할 "
          "필요가 없습니다. 메일 앱이 링크를 웹 페이지로 열면, 예전처럼 코드를 붙여 넣으면 됩니다.\n"
          "\u2022 습관을 만들거나 편집하면서 알림을 켜면 이제 먼저 알림 권한을 요청합니다. 이전에는 "
          "새로 설치한 기기에서 이 알림이 전달되지 않았습니다.\n"
          "\u2022 차트 레이블, 히트맵, \u2018오늘\u2019 화면이 큰 텍스트 크기에 맞춰 커지며, 가장 큰 "
          "크기에서도 읽기 쉽습니다.\n"
          "\u2022 문구 수정: 통계의 \u2018주\u2019 단위와 위젯 갤러리 미리 보기가 더 이상 영어로 표시되지 "
          "않습니다. Stride의 언어 설정에서 영어를 고르면 모든 문구가 영어로 바뀝니다."
          "\n\u2022 체크를 해제한 직후 같은 습관을 다시 체크하면 바로 체크됩니다. 이전에는 Stride를 다시 열 때까지 체크되지 않았습니다.",
    "es-ES": "Copias de seguridad que se pueden restaurar, un widget grande, inicio de sesión con un "
             "toque y textos correctos en todos los idiomas.\n\n"
             "\u2022 \u201cExportar como JSON\u201d guarda ahora una copia de seguridad completa: "
             "todos los hábitos, grupos, frecuencias, objetivos, notas y registros. En un "
             "dispositivo sin hábitos, \u201cRestaurar desde copia de seguridad\u201d, en Ajustes, "
             "lo recupera todo, y \u201cBorrar datos locales\u201d vacía antes el dispositivo si "
             "lo necesitas.\n"
             "\u2022 Nuevo widget grande para la pantalla de inicio del iPhone y el iPad (y "
             "extragrande en el iPad): muestra hasta ocho hábitos y cada uno se marca con un toque. "
             "Los widgets también pasan solos al nuevo día a medianoche.\n"
             "\u2022 Toca el enlace del correo de inicio de sesión y Stride se abre con la sesión ya "
             "iniciada, sin copiar ningún código. Si tu app de correo abre el enlace como página "
             "web, el código sigue ahí para pegarlo.\n"
             "\u2022 Activar un recordatorio al crear o editar un hábito ahora pide primero permiso "
             "para las notificaciones. En una instalación nueva, esos recordatorios no llegaban "
             "nunca.\n"
             "\u2022 Las etiquetas de los gráficos, el mapa de calor y la pantalla Hoy crecen con los "
             "tamaños de texto grandes y se leen bien incluso en los mayores.\n"
             "\u2022 Textos corregidos: \u201cRacha de 1 día\u201d y \u201c1 registro\u201d en lugar "
             "de \u201c1 días\u201d y \u201c1 registros\u201d; la unidad \u201csemanas\u201d de "
             "Estadísticas y la galería de widgets ya no aparecen en inglés; y elegir inglés en el "
             "idioma de Stride se aplica en toda la app."
             "\n\u2022 Volver a marcar un hábito justo después de desmarcarlo funciona a la primera. Antes seguía sin marcar hasta volver a abrir Stride.",
  },
  "1.3.1": {
    "en-US": "Sync is rebuilt in this version, so save a backup first: Settings → Export "
             "as JSON.\n\n"
             "• Sync now sends only what changed since the last sync, so it is much faster "
             "on a long history.\n"
             "• Signing in to a different account on a device that holds another account’s "
             "habits now asks first what to do with them. You can export a backup, then start "
             "from that account’s data, or cancel and leave this device as it is. Habits from two "
             "accounts are no longer mixed. Habits that don’t "
             "belong to any account yet can also be uploaded to the account you sign in to.\n"
             "• If a habit is deleted on another device while you edit it offline, the "
             "deletion still wins, but your edits are kept in Settings → Recovered Edits, "
             "ready to export.\n"
             "• A backup made under another account now comes back as new copies instead of "
             "disappearing at the next sync, and a restored habit that another device had deleted "
             "can be brought back with Restore as New Copies in Settings.\n"
             "• When you need to sign in again, Today shows “Sign in again to keep "
             "syncing” instead of sync failing silently.",
    "zh-Hans": "本版本重写了同步，请先保存一份备份：设置 →「导出为 JSON」。\n\n"
               "• 同步现在只发送上次同步以来的改动，记录很多时也快得多。\n"
               "• 在存有其他账户习惯的设备上登录另一个账户时，会先询问如何处理这些习惯："
               "你可以先导出备份，再从此账户的数据开始；也可以取消，让这台设备保持原样。"
               "两个账户的习惯不会再混在一起。还不属于任何账户的"
               "习惯，也可以上传到你登录的账户。\n"
               "• 离线编辑某个习惯时，如果它在另一台设备上被删除，删除仍会生效，但你的编辑会"
               "保留在「设置 → 找回的编辑」中，可以导出。\n"
               "• 在另一个账户下制作的备份，现在会以新副本的形式恢复，不会在下次同步时消失；"
               "如果恢复的习惯已被另一台设备删除，可以在设置中用「恢复为新副本」找回。\n"
               "• 需要重新登录时，「今天」页面会显示「重新登录以继续同步」，同步不再无声地失败。",
    "zh-Hant": "本版本重寫了同步，請先儲存一份備份：設定 →「匯出為 JSON」。\n\n"
               "• 同步現在只傳送上次同步以來的變更，紀錄很多時也快得多。\n"
               "• 在存有其他帳號習慣的裝置上登入另一個帳號時，會先詢問如何處理這些習慣："
               "你可以先匯出備份，再從此帳號的資料開始；也可以取消，讓這台裝置保持原樣。"
               "兩個帳號的習慣不會再混在一起。還不屬於任何帳號的"
               "習慣，也可以上傳到你登入的帳號。\n"
               "• 離線編輯某個習慣時，如果它在另一台裝置上被刪除，刪除仍會生效，但你的編輯會"
               "保留在「設定 → 找回的編輯」中，可以匯出。\n"
               "• 在另一個帳號下製作的備份，現在會以新副本的形式恢復，不會在下次同步時消失；"
               "如果恢復的習慣已被另一台裝置刪除，可以在設定中用「恢復為新副本」找回。\n"
               "• 需要重新登入時，「今天」頁面會顯示「重新登入以繼續同步」，同步不再無聲地失敗。",
    "ja": "このバージョンで同期の仕組みを作り直しました。まずバックアップを保存してください："
          "設定 →「JSON で書き出す」。\n\n"
          "• 同期は前回から変わった分だけを送るようになり、記録が多くてもずっと速く終わります。\n"
          "• 別のアカウントの習慣が入っているデバイスでほかのアカウントにログインすると、"
          "その習慣をどうするかを先に確認します。バックアップを書き出してからそのアカウントの"
          "データから始めることも、キャンセルしてこのデバイスをそのままにしておくこともできます。"
          "2つのアカウントの習慣が混ざることはなくなりました。まだどの"
          "アカウントにも属していない習慣は、ログインしたアカウントにアップロードすることもできます。\n"
          "• オフラインで編集した習慣が別のデバイスで削除されていた場合、削除は反映されますが、"
          "編集内容は「設定 → 復旧した編集」に残り、書き出せます。\n"
          "• 別のアカウントで作ったバックアップは、次の同期で消えずに新しいコピーとして復元"
          "されます。別のデバイスで削除された習慣を復元した場合は、設定の「新しいコピーとして復元」"
          "で戻せます。\n"
          "• 再ログインが必要になると、「今日」の画面に「同期を続けるには再度ログインしてください」"
          "と表示されます。これまでは同期が何も知らせずに失敗していました。",
    "ko": "이번 버전에서 동기화를 새로 만들었습니다. 먼저 백업을 저장해 두세요: 설정 → "
          "‘JSON으로 내보내기’.\n\n"
          "• 동기화가 이제 지난번 이후 바뀐 내용만 보내므로, 기록이 많아도 훨씬 빠릅니다.\n"
          "• 한 계정의 습관이 남아 있는 기기에서 다른 계정으로 로그인하면, 그 습관을 어떻게 할지 "
          "먼저 묻습니다. 백업을 내보낸 뒤 이 계정의 데이터로 시작하거나, 취소하고 이 기기를 그대로 "
          "둘 수 있습니다. 두 계정의 "
          "습관이 더 이상 섞이지 않습니다. 아직 어느 계정에도 속하지 않은 습관은 로그인한 계정에 "
          "업로드할 수도 있습니다.\n"
          "• 오프라인에서 편집한 습관이 다른 기기에서 삭제되면 삭제가 적용되지만, 편집 내용은 "
          "‘설정 → 복구된 편집’에 남아 내보낼 수 있습니다.\n"
          "• 다른 계정에서 만든 백업은 이제 다음 동기화 때 사라지지 않고 새 사본으로 복원됩니다. "
          "다른 기기에서 삭제된 습관을 복원했다면 설정의 ‘새 사본으로 복원’으로 되살릴 수 "
          "있습니다.\n"
          "• 다시 로그인해야 할 때는 ‘오늘’ 화면에 ‘동기화를 계속하려면 다시 "
          "로그인하세요’가 표시됩니다. 이전에는 동기화가 조용히 실패했습니다.",
    "es-ES": "La sincronización se ha rehecho en esta versión, así que guarda antes una copia de "
             "seguridad: Ajustes → “Exportar como JSON”.\n\n"
             "• La sincronización envía solo lo que ha cambiado desde la última vez, así que es "
             "mucho más rápida con un historial largo.\n"
             "• Si inicias sesión con otra cuenta en un dispositivo que guarda los hábitos de "
             "otra, Stride te pregunta primero qué hacer con ellos: puedes exportar una copia de "
             "seguridad y después empezar con los datos de esa cuenta, o cancelar y dejar el "
             "dispositivo como está. Los hábitos de dos cuentas ya no se mezclan. Los "
             "hábitos que aún no pertenecen a ninguna cuenta también se pueden subir a la cuenta "
             "con la que inicias sesión.\n"
             "• Si un hábito se elimina en otro dispositivo mientras lo editas sin conexión, la "
             "eliminación se mantiene, pero tus cambios se guardan en Ajustes → “Ediciones "
             "recuperadas”, listos para exportar.\n"
             "• Una copia de seguridad hecha con otra cuenta se restaura ahora como copias "
             "nuevas en lugar de desaparecer en la siguiente sincronización, y un hábito restaurado "
             "que otro dispositivo había eliminado se recupera con “Restaurar como copias "
             "nuevas” en Ajustes.\n"
             "• Cuando tengas que volver a iniciar sesión, la pantalla Hoy muestra “Inicia "
             "sesión de nuevo para seguir sincronizando” en lugar de que la sincronización "
             "falle en silencio.",
  },
  "1.4.0": {
    "en-US": "• Reminders now have buttons: Mark Done (Add 1 on a count habit) and Snooze 1 Hour, right on the lock screen or in Notification Center.\n"
             "• Reminders for a habit on specific days now arrive only on those days.\n"
             "• On iPhone and iPad, a check-in from a reminder or a widget can now sync in the background, so your other devices see it sooner.\n"
             "• On iPad, the sidebar keeps your place: moving between Today and Statistics no longer resets the day you picked or the habit you were looking at.\n"
             "• On Mac, Settings is now under Stride → Settings… (⌘,). The menu bar has New Habit, Sync Now, Export and Weekly Review, with keyboard shortcuts. If Stride’s notifications are allowed, the Dock icon shows how many habits are left today; you can turn this off in System Settings → Notifications → Stride. Restore from Backup now opens its file window, and Export saves the file where you choose.\n"
             "• Exporting a backup opens right away.\n"
             "• The Statistics heatmap now shows every day under its own weekday, and on iPad and Mac it fills its card.",
    "zh-Hans": "• 提醒现在带有按钮：「标记为完成」（计数习惯为「加 1」）和「1 小时后再提醒」，在锁定屏幕或通知中心即可直接操作。\n"
               "• 只在特定日期进行的习惯，现在只在这些日期提醒。\n"
               "• 在 iPhone 和 iPad 上，通过提醒或小组件完成的打卡现在可以在后台同步，你的其他设备能更快看到。\n"
               "• 在 iPad 上，侧边栏会记住你的位置：在「今天」和「统计」之间切换时，不再重置你选中的日期和正在查看的习惯。\n"
               "• 在 Mac 上，设置现在位于 Stride → 设置…（⌘,）。菜单栏提供「新习惯」「立即同步」「导出」和「每周回顾」，并配有键盘快捷键。如果允许 Stride 发送通知，程序坞图标会显示今天还剩几个习惯；可以在系统设置 → 通知 → Stride 中关闭。「从备份恢复」现在会打开文件窗口，「导出」会把文件保存到你选择的位置。\n"
               "• 导出备份时会立即打开。\n"
               "• 「统计」中的热力图现在会把每一天显示在对应的星期下面，在 iPad 和 Mac 上还会铺满整张卡片。",
    "zh-Hant": "• 提醒現在帶有按鈕：「標記為完成」（計數習慣為「加 1」）和「1 小時後再提醒」，在鎖定畫面或通知中心即可直接操作。\n"
               "• 只在特定日期進行的習慣，現在只在這些日期提醒。\n"
               "• 在 iPhone 和 iPad 上，透過提醒或小工具完成的打卡現在可以在背景同步，你的其他裝置能更快看到。\n"
               "• 在 iPad 上，側邊欄會記住你的位置：在「今天」和「統計」之間切換時，不再重設你選取的日期和正在查看的習慣。\n"
               "• 在 Mac 上，設定現在位於 Stride → 設定…（⌘,）。選單列提供「新習慣」「立即同步」「匯出」和「每週回顧」，並配有鍵盤快速鍵。如果允許 Stride 傳送通知，Dock 圖像會顯示今天還剩幾個習慣；可以在系統設定 → 通知 → Stride 中關閉。「從備份恢復」現在會開啟檔案視窗，「匯出」會把檔案儲存到你選擇的位置。\n"
               "• 匯出備份時會立即開啟。\n"
               "• 「統計」中的熱度圖現在會把每一天顯示在對應的星期下方，在 iPad 和 Mac 上還會填滿整張卡片。",
    "ja": "• リマインダーにボタンが付きました。「完了にする」（カウント型の習慣は「1つ追加」）と「1時間後に再通知」を、ロック画面や通知センターから直接使えます。\n"
          "• 特定の曜日だけ行う習慣のリマインダーは、その曜日にだけ届くようになりました。\n"
          "• iPhone と iPad では、リマインダーやウィジェットからのチェックインがバックグラウンドで同期されるようになり、ほかのデバイスにも早く反映されます。\n"
          "• iPad では、サイドバーが表示中の位置を覚えています。「今日」と「統計」を行き来しても、選んだ日や見ていた習慣がリセットされなくなりました。\n"
          "• Mac では、設定は Stride → 設定…（⌘,）に移りました。メニューバーに「新しい習慣」「今すぐ同期」「書き出し」「週間レビュー」が加わり、キーボードショートカットも使えます。Stride の通知を許可している場合は、今日の残りの習慣の数が Dock アイコンに表示されます。システム設定 → 通知 → Stride でオフにできます。「バックアップから復元」がファイルを選ぶウインドウを開くようになり、書き出したファイルは好きな場所に保存できます。\n"
          "• バックアップの書き出しがすぐに開くようになりました。\n"
          "• 「統計」のヒートマップで、すべての日が正しい曜日の下に表示されるようになりました。iPad と Mac ではカードいっぱいに表示されます。",
    "ko": "• 이제 알림에 버튼이 있습니다. ‘완료로 표시’(횟수 습관은 ‘1 추가’)와 ‘1시간 후 다시 알림’을 잠금 화면이나 알림 센터에서 바로 사용할 수 있습니다.\n"
          "• 특정 요일에만 하는 습관의 알림은 이제 그 요일에만 옵니다.\n"
          "• iPhone과 iPad에서는 알림이나 위젯으로 체크인한 기록이 백그라운드에서 동기화될 수 있어, 다른 기기에서도 더 빨리 보입니다.\n"
          "• iPad에서는 사이드바가 보던 위치를 기억합니다. ‘오늘’과 ‘통계’를 오가도 선택한 날짜와 보던 습관이 초기화되지 않습니다.\n"
          "• Mac에서는 설정이 Stride → 설정…(⌘,)으로 옮겨졌습니다. 메뉴 막대에 ‘새로운 습관’, ‘지금 동기화’, ‘내보내기’, ‘주간 리뷰’가 키보드 단축키와 함께 추가되었습니다. Stride의 알림을 허용하면 Dock 아이콘에 오늘 남은 습관 수가 표시되며, 시스템 설정 → 알림 → Stride에서 끌 수 있습니다. ‘백업에서 복원’이 이제 파일 창을 열고, 내보내기는 원하는 위치에 파일을 저장합니다.\n"
          "• 백업 내보내기가 바로 열립니다.\n"
          "• ‘통계’의 히트맵에서 이제 모든 날짜가 해당 요일 아래에 표시되며, iPad와 Mac에서는 카드를 가득 채웁니다.",
    "es-ES": "• Los recordatorios tienen ahora botones: «Marcar como hecho» («Sumar 1» en un hábito con recuento) y «Posponer 1 hora», directamente en la pantalla bloqueada o en el centro de notificaciones.\n"
             "• Los recordatorios de un hábito de días concretos llegan ahora solo esos días.\n"
             "• En el iPhone y el iPad, lo que marcas desde un recordatorio o un widget puede sincronizarse en segundo plano, así tus otros dispositivos lo ven antes.\n"
             "• En el iPad, la barra lateral recuerda dónde estabas: al pasar de Hoy a Estadísticas ya no se pierden el día elegido ni el hábito que mirabas.\n"
             "• En el Mac, los ajustes están ahora en Stride → Ajustes… (⌘,). La barra de menús tiene Nuevo hábito, Sincronizar ahora, Exportar y Resumen semanal, con atajos de teclado. Si las notificaciones de Stride están permitidas, el icono del Dock muestra cuántos hábitos te quedan hoy; puedes desactivarlo en Ajustes del Sistema → Notificaciones → Stride. «Restaurar desde copia de seguridad» abre ya su ventana de archivos, y Exportar guarda el archivo donde elijas.\n"
             "• Exportar una copia de seguridad se abre al instante.\n"
             "• El mapa de calor de Estadísticas muestra ahora cada día bajo su día de la semana y, en el iPad y el Mac, ocupa toda la tarjeta.",
  },
  # RELEASE-1.4.1.md's draft copy, checked against the code: Strength is the detail card's tile
  # (HabitScore.displayValue, 0-100, free); History opens from Edit history and from a heatmap
  # day; notes are not new (1.4.0's Today rows had Add Note), so the line says what is: History
  # adds or changes the note of any day with a check-in. Pro: StrengthCard and BestStreaksCard.
  # Last line: W10 (docs/X2-non-gregorian-day-keys.md section 8). Each locale uses its catalog's
  # words (Shared/<lang>.lproj/Localizable.strings: Strength, History, Edit history, Statistics,
  # Your Top 5 Streaks). No sign-in sentence (W9). ensure_localizations sends this to the Mac
  # record too, so the verbs fit both (choose, not tap). The calendar names are iOS Settings'
  # own (Language & Region > Calendar).
  "1.4.1": {
    "en-US": "• Strength: a 0–100 score for each habit that rewards consistency and recovers after a missed day. Find it on the habit’s card in Statistics.\n"
             "• Fix past days in your history: in Statistics, choose Edit history on a habit, or choose a day on its heatmap. In History you can also add or change the note on any day you checked in.\n"
             "• Stride Pro adds a strength chart and your top 5 streaks.\n"
             "• On a device set to a non-Gregorian calendar, such as Japanese or Buddhist, check-ins were saved under the wrong date. They are now saved under the right one, and the ones already saved are moved to the right day.",
    "zh-Hans": "• 习惯强度：用 0–100 的分数衡量每个习惯，坚持越久分数越高，错过一天后也会回升。可以在「统计」的习惯卡片上查看。\n"
               "• 可以在历史记录里修正过去的日子：在「统计」中选择习惯的「编辑历史记录」，或选择热力图上的某一天。在历史记录中，还可以为任何一个已打卡的日子添加或修改备注。\n"
               "• Stride Pro 新增习惯强度图表和连续记录前 5 名。\n"
               "• 在日历设置为日本日历、佛教日历等非公历日历的设备上，打卡曾被保存到错误的日期。现在会保存到正确的日期，已经保存的打卡也会移回正确的那一天。",
    "zh-Hant": "• 習慣強度：用 0–100 的分數衡量每個習慣，越持之以恆分數越高，錯過一天後也會回升。可以在「統計」的習慣卡片上查看。\n"
               "• 可以在歷史紀錄中修正過去的日子：在「統計」中選擇習慣的「編輯歷史紀錄」，或選擇熱力圖上的某一天。在歷史紀錄中，也可以為任何一個已打卡的日子新增或修改備註。\n"
               "• Stride Pro 新增習慣強度圖表和連續紀錄前 5 名。\n"
               "• 在設定為民國曆、日本曆或佛曆等非公曆曆法的裝置上，打卡曾被儲存到錯誤的日期。現在會儲存到正確的日期，已經儲存的打卡也會移回正確的那一天。",
    "ja": "• 定着度：習慣ごとに 0〜100 で表すスコアです。続けるほど上がり、できなかった日のあとも回復します。「統計」の習慣のカードに表示されます。\n"
          "• 履歴から過去の日を修正できるようになりました。「統計」で習慣の「履歴を編集」を選択するか、ヒートマップで日付を選択します。履歴では、チェックインした日であれば、どの日でもメモを追加・変更できます。\n"
          "• Stride Pro では、定着度のグラフと連続記録トップ5が加わります。\n"
          "• 暦法を和暦やタイ仏暦など西暦（グレゴリオ暦）以外に設定したデバイスでは、チェックインが違う日付で保存されていました。正しい日付で保存されるようになり、すでに保存されたチェックインも正しい日に移されます。",
    "ko": "• 습관 강도: 습관마다 0~100으로 나타내는 점수로, 꾸준할수록 오르고 하루를 놓쳐도 다시 회복됩니다. ‘통계’의 습관 카드에서 볼 수 있습니다.\n"
          "• ‘기록’에서 지난 날짜를 고칠 수 있습니다. ‘통계’에서 습관의 ‘기록 편집’을 선택하거나 히트맵의 날짜를 선택하세요. ‘기록’에서는 체크인한 날이라면 어느 날이든 메모를 추가하거나 바꿀 수 있습니다.\n"
          "• Stride Pro에는 습관 강도 차트와 연속 기록 상위 5개가 추가됩니다.\n"
          "• 일본력이나 불교력처럼 그레고리력이 아닌 달력으로 설정된 기기에서 체크인이 잘못된 날짜로 저장되었습니다. 이제 올바른 날짜로 저장되며, 이미 저장된 체크인도 올바른 날로 옮겨집니다.",
    "es-ES": "• Fuerza: una puntuación de 0 a 100 que premia la constancia en cada hábito y se recupera si fallas un día. La encontrarás en la tarjeta del hábito, en Estadísticas.\n"
             "• Corrige los días pasados en tu historial: en Estadísticas, elige «Editar historial» en un hábito o elige un día de su mapa de calor. En el historial también puedes añadir o cambiar la nota de cualquier día que hayas registrado.\n"
             "• Stride Pro añade un gráfico de fuerza y tus 5 rachas más largas.\n"
             "• En un dispositivo con un calendario no gregoriano, como el japonés o el budista, los registros se guardaban con una fecha equivocada. Ahora se guardan con la correcta, y los que ya estaban guardados pasan a su día real.",
  },
  # RELEASE-1.4.2.md W12, from the progress log (Wave A only, N1). D5: no trial here, since the
  # offer is created only at release and not every user is eligible. Pro surfaces say "Stride Pro".
  # Facts: W5 (Strength draws no bar before the start; Insights always draw, with an empty state),
  # W6 and the pre-freeze review (opens on last week until this week has 4 days; change in points;
  # "Most improved"/"Slipped" at 10 points or more), W7 (Today's card Monday 00:00 to Tuesday 23:59;
  # "Rate Stride" in Settings' About), W3 (one button, the selected plan's terms in the bar), N5 and
  # W8 (VoiceOver labels, readable colours), W9 (the Mac Dock label, set only while the app runs and
  # badges are on; History's sheet fits 700 pt) and N5 (New Habit's sheet). Each locale uses its
  # catalog's words (Advanced Analytics, Strength, Insights, Weekly Review, Today, Settings,
  # Rate Stride, History, New Habit). ensure_localizations sends this to the Mac record too.
  "1.4.2": {
    "en-US": "• Advanced Analytics (Stride Pro) are now right from a habit’s first week: the Strength chart draws no weeks from before the habit started, and Insights say when there isn’t enough to compare yet instead of disappearing.\n"
             "• Weekly Review (Stride Pro) opens on last week until this week has four days to show. It gives the change in points, and when a habit moved by 10 points or more, it can name your most improved habit and one that slipped.\n"
             "• On Monday and Tuesday, a card on Today can lead you to last week’s Weekly Review.\n"
             "• A clearer Stride Pro screen: choose a plan, and its price and terms are right beside the button.\n"
             "• Rate Stride from Settings.\n"
             "• Accessibility: VoiceOver no longer reads the emoji in Settings’ habit list or in the New Habit preview, change figures use higher-contrast colors, and on Mac more fields have clear labels.\n"
             "• On Mac, the Dock icon now shows how many habits are left today while Stride is open (if badges are allowed for Stride), and History and New Habit fit in smaller windows.",
    "zh-Hans": "• 高级分析（Stride Pro）从习惯的第一周起就准确了：习惯强度图表不再画出习惯开始之前的周；还没有足够的记录可以比较时，洞察会直接说明，而不是消失不见。\n"
               "• 每周回顾（Stride Pro）在本周满 4 天之前会打开上周。它会显示较前一周变化了多少分；如果某个习惯变化达到 10 分或以上，还会列出进步最大和有所下滑的习惯。\n"
               "• 每逢周一和周二，「今天」上会出现一张卡片，带你查看上周的每周回顾。\n"
               "• 更清晰的 Stride Pro 页面：选好方案，它的价格和条款就显示在按钮旁边。\n"
               "• 「设置」中新增「为 Stride 评分」。\n"
               "• 辅助功能：VoiceOver 不再朗读「设置」习惯列表和「新习惯」预览中的表情符号；变化数值改用对比度更高的颜色；在 Mac 上，更多输入框有了清楚的标签。\n"
               "• 在 Mac 上，Stride 打开期间，程序坞图标现在会显示今天还剩几个习惯（需允许 Stride 显示标记）；「历史记录」和「新习惯」在较小的窗口里也能完整显示。",
    "zh-Hant": "• 進階分析（Stride Pro）從習慣的第一週起就正確了：習慣強度圖表不再畫出習慣開始之前的週；還沒有足夠的紀錄可以比較時，洞察會直接說明，而不是消失不見。\n"
               "• 每週回顧（Stride Pro）在本週滿 4 天之前會開啟上週。它會顯示較前一週變化了多少分；如果某個習慣變化達到 10 分或以上，還會列出進步最大和有所下滑的習慣。\n"
               "• 每逢週一和週二，「今天」上會出現一張卡片，帶你查看上週的每週回顧。\n"
               "• 更清楚的 Stride Pro 頁面：選好方案，它的價格和條款就顯示在按鈕旁邊。\n"
               "• 「設定」中新增「為 Stride 評分」。\n"
               "• 輔助使用：VoiceOver 不再朗讀「設定」習慣列表和「新習慣」預覽中的表情符號；變化數值改用對比更高的顏色；在 Mac 上，更多輸入欄位有了清楚的標籤。\n"
               "• 在 Mac 上，Stride 開啟期間，Dock 圖像現在會顯示今天還剩幾個習慣（需允許 Stride 顯示標記）；「歷史紀錄」和「新習慣」在較小的視窗中也能完整顯示。",
    "ja": "• 高度な分析（Stride Pro）が、習慣の最初の週から正しく表示されるようになりました。定着度のグラフには習慣を始める前の週が描かれず、比べられるだけの記録がまだないときは、インサイトが消えずにそのことを伝えます。\n"
          "• 週間レビュー（Stride Pro）は、今週が4日たつまでは先週を開きます。前の週からの変化をポイントで示し、10ポイント以上変わった習慣があれば、最も伸びた習慣と下がった習慣を表示します。\n"
          "• 月曜日と火曜日には、「今日」に先週の週間レビューへのカードが表示されます。\n"
          "• Stride Pro の画面がわかりやすくなりました。プランを選ぶと、その価格と条件がボタンのすぐそばに表示されます。\n"
          "• 「設定」に「Stride を評価」が加わりました。\n"
          "• アクセシビリティ：VoiceOver が「設定」の習慣リストと「新しい習慣」のプレビューで絵文字を読み上げなくなりました。変化を示す数値はコントラストの高い色になり、Mac ではより多くの入力欄にわかりやすいラベルが付きました。\n"
          "• Mac では、Stride を開いている間、今日の残りの習慣の数が Dock アイコンに表示されるようになりました（Stride のバッジを許可している場合）。「履歴」と「新しい習慣」は小さなウインドウにも収まります。",
    "ko": "• 고급 분석(Stride Pro)이 이제 습관의 첫 주부터 정확합니다. 습관 강도 차트는 습관을 시작하기 전의 주를 그리지 않고, 아직 비교할 기록이 부족하면 인사이트가 사라지는 대신 그렇다고 알려 줍니다.\n"
          "• 주간 리뷰(Stride Pro)는 이번 주가 4일 지나기 전까지 지난주를 엽니다. 전주 대비 변화를 점수로 보여 주고, 10점 이상 달라진 습관이 있으면 가장 많이 향상된 습관과 하락한 습관을 알려 줍니다.\n"
          "• 월요일과 화요일에는 ‘오늘’에 지난주 주간 리뷰로 가는 카드가 나타납니다.\n"
          "• 더 알기 쉬워진 Stride Pro 화면: 플랜을 고르면 그 가격과 조건이 버튼 바로 옆에 표시됩니다.\n"
          "• ‘설정’에 ‘Stride 평가하기’가 추가되었습니다.\n"
          "• 손쉬운 사용: VoiceOver가 ‘설정’의 습관 목록과 ‘새로운 습관’ 미리보기에서 이모지를 읽지 않습니다. 변화 수치는 대비가 더 높은 색으로 표시되고, Mac에서는 더 많은 입력란에 명확한 레이블이 붙었습니다.\n"
          "• Mac에서는 Stride가 열려 있는 동안 Dock 아이콘에 오늘 남은 습관 수가 표시됩니다(Stride의 배지를 허용한 경우). ‘기록’과 ‘새로운 습관’은 작은 창에도 맞게 표시됩니다.",
    "es-ES": "• El Análisis avanzado (Stride Pro) es correcto desde la primera semana de un hábito: el gráfico de fuerza ya no dibuja semanas anteriores a su inicio, y la tarjeta de Análisis indica cuándo aún no hay suficiente para comparar, en lugar de desaparecer.\n"
             "• El Resumen semanal (Stride Pro) abre la semana pasada hasta que esta semana lleva cuatro días. Muestra el cambio en puntos y, cuando un hábito cambia 10 puntos o más, señala el de mayor mejora y el que bajó.\n"
             "• Los lunes y martes, una tarjeta en Hoy te lleva al Resumen semanal de la semana pasada.\n"
             "• Una pantalla de Stride Pro más clara: elige un plan y verás su precio y sus condiciones justo al lado del botón.\n"
             "• Ya puedes valorar Stride desde Ajustes.\n"
             "• Accesibilidad: VoiceOver ya no lee los emojis de la lista de hábitos de Ajustes ni de la vista previa de Nuevo hábito, las cifras de cambio usan colores de mayor contraste y, en el Mac, más campos tienen etiquetas claras.\n"
             "• En el Mac, el icono del Dock muestra ahora cuántos hábitos te quedan hoy mientras Stride está abierto (si las notificaciones de Stride pueden mostrarlo), e Historial y Nuevo hábito caben en ventanas más pequeñas.",
  },
  # RELEASE-1.5.0.md V6, from the progress log: free first, Pro last. Facts: D1/D2 (Today's card,
  # the badge, the Dock and both widget entries read DailyProgress: rest days and a times-per-week
  # goal already met are not counted; nothing due reads "Rest day"), D4/D5 and 5e4eac4 (a done
  # habit's reminders are quiet for that day, from Today, the widget and Mark Done; the Daily
  # Reminder's overlay on a perfect day), D5 (the missed-yesterday card and its "Show yesterday"),
  # D7 (the times-per-week words "N more" and the at-risk words), D6 (any week, the strip, the
  # strength chip, group sections, perfect days). No trial (D5 of 1.4.2: not every user is
  # eligible). Each locale uses its catalog's words (Today, Rest day, Show yesterday, Daily
  # Reminder, Weekly Review, Strength); no verb is touch-only, since ensure_localizations sends
  # this to the Mac record too. For the same reason the widget (iOS only) and the Dock (Mac only)
  # are named with their platform (the pre-freeze review, 2026-12-01), as 1.4.2's "On Mac" did.
  "1.5.0": {
    "en-US": "• Today’s count leaves out rest days and habits whose weekly goal is already met, and a day with nothing due reads “Rest day”. The badge counts the same way, and so do the widget on iPhone and iPad and the Dock on Mac.\n"
             "• Reminders stay quiet once a habit is done (on iPhone and iPad, even when you check it off from the widget), and the Daily Reminder skips a perfect day or a rest day.\n"
             "• Missed a habit yesterday? A card on Today says so, and Show yesterday takes you straight there.\n"
             "• Times-per-week habits say how many more check-ins they need, and when the week is at risk.\n"
             "• Weekly Review (Stride Pro) now looks back at any week, with a day-by-day strip, Strength changes, group sections and your perfect days.",
    "zh-Hans": "• 「今天」的计数不再包括休息日的习惯和本周目标已经达成的习惯；没有要做的习惯时，会显示「休息日」。标记也按同样的方式计数，iPhone 和 iPad 上的小组件、Mac 上的程序坞也是。\n"
               "• 习惯完成后，它的提醒就不会再响（在 iPhone 和 iPad 上，用小组件打卡也一样）；遇到完美的一天或休息日，「每日提醒」也不会再打扰你。\n"
               "• 昨天有习惯没打卡时，「今天」上会出现一张卡片，点「查看昨天」就能直接回到昨天。\n"
               "• 按每周次数打卡的习惯会显示还差几次，以及本周是否可能完不成。\n"
               "• 每周回顾（Stride Pro）现在可以回顾任意一周：按天显示完成情况，还有习惯强度的变化、按分组排列的板块和完美的一天。",
    "zh-Hant": "• 「今天」的計數不再包含休息日的習慣和本週目標已經達成的習慣；沒有要做的習慣時，會顯示「休息日」。標記也用同樣的方式計數，iPhone 和 iPad 上的小工具、Mac 上的 Dock 也是。\n"
               "• 習慣完成後，它的提醒就不會再響（在 iPhone 和 iPad 上，用小工具打卡也一樣）；遇到完美的一天或休息日，「每日提醒」也不會再打擾你。\n"
               "• 昨天有習慣沒打卡時，「今天」上會出現一張卡片，點「查看昨天」就能直接回到昨天。\n"
               "• 按每週次數打卡的習慣會顯示還差幾次，以及本週是否可能完不成。\n"
               "• 每週回顧（Stride Pro）現在可以回顧任何一週：按天顯示完成情況，還有習慣強度的變化、按分組排列的區塊和完美的一天。",
    "ja": "• 「今日」の数に、休息日の習慣と、今週の目標をすでに達成した習慣が含まれなくなりました。予定のない日は「休息日」と表示されます。バッジも同じ数え方で、iPhone と iPad のウィジェット、Mac の Dock も同様です。\n"
          "• 習慣を完了すると、その日はその習慣のリマインダーが届かなくなります（iPhone と iPad では、ウィジェットから完了した場合も同じです）。「毎日のリマインダー」も、完璧な一日と休息日には届きません。\n"
          "• 昨日チェックしていない習慣があると「今日」にカードが表示され、「昨日を表示」ですぐに昨日を開けます。\n"
          "• 週あたりの回数で決めた習慣に、あと何回必要か、今週の達成が危ういかどうかが表示されます。\n"
          "• 週間レビュー（Stride Pro）で、どの週でも振り返れるようになりました。日ごとの記録、定着度の変化、グループごとのまとまり、完璧な一日の数が表示されます。",
    "ko": "• ‘오늘’의 개수에서 휴식일인 습관과 이번 주 목표를 이미 달성한 습관이 빠집니다. 할 습관이 없는 날은 ‘휴식일’로 표시됩니다. 배지도 같은 방식으로 세며, iPhone과 iPad의 위젯, Mac의 Dock도 마찬가지입니다.\n"
          "• 습관을 완료하면 그날은 그 습관의 알림이 오지 않습니다(iPhone과 iPad에서는 위젯에서 완료해도 마찬가지입니다). ‘매일 알림’도 완벽한 하루와 휴식일에는 오지 않습니다.\n"
          "• 어제 체크하지 않은 습관이 있으면 ‘오늘’에 카드가 나타나고, ‘어제 보기’로 바로 어제로 이동할 수 있습니다.\n"
          "• 주당 횟수로 정한 습관에 몇 번 더 해야 하는지와 이번 주 달성이 위태로운지가 표시됩니다.\n"
          "• 주간 리뷰(Stride Pro)에서 이제 어느 주든 돌아볼 수 있습니다. 하루하루의 기록, 습관 강도 변화, 그룹별 묶음, 완벽한 하루를 보여 줍니다.",
    "es-ES": "• El recuento de Hoy ya no incluye los días de descanso ni los hábitos que ya han cumplido su objetivo semanal, y un día en que no toca nada indica «Día de descanso». El número del icono cuenta igual, y también el widget en el iPhone y el iPad y el Dock en el Mac.\n"
             "• Los recordatorios se silencian en cuanto un hábito está hecho (en el iPhone y el iPad, también si lo marcas desde el widget), y el Recordatorio diario no suena en un día perfecto ni en un día de descanso.\n"
             "• ¿Ayer quedó algún hábito sin marcar? Una tarjeta en Hoy te lo dice, y «Ver ayer» te lleva directamente a ese día.\n"
             "• Los hábitos de veces por semana indican cuántas veces faltan y cuándo la semana está en riesgo.\n"
             "• El Resumen semanal (Stride Pro) ahora repasa cualquier semana, con una tira día a día, los cambios de fuerza, secciones por grupo y tus días perfectos.",
  },
  # RELEASE-1.5.1.md G7, from the progress log: free first, Pro last (1.5.0's V6). Facts: D2 (Today's
  # header "2/3", free, drawn collapsed too), D3 (Settings: rename, recolour, reorder, delete with a
  # confirmation, all free; Edit…/Delete… in the context menu of Today's header, while Settings' rows
  # have one on the Mac only, gate 4), Q10 (30d Avg and the detail's 30-Day Rate read countedRate:
  # today only once done, "–" with nothing counted), D1 (All and groups in the chips; the Overview is
  # Pro; its changes are not claimed: they show only once there is enough history), New Group (Pro,
  # now a name and a colour) on its own Pro line, D5/D6 (notes, a tap opens History; the share image,
  # notes off by default), D4 (the Monday switch, Pro, 9:00; the notification "reminds", it is not
  # said to open the review: on the Mac with no window, or after 10 s, the tap opens nothing). D7's
  # words (Overview, Statistics, notes, notification) as the catalogs have them, and each locale's
  # word for "collapsed"; no touch-only verb (the Mac record gets this too).
  "1.5.1": {
    "en-US": "• Each group on Today now shows how many of its habits are done that day, such as 2/3, even when collapsed.\n"
             "• Groups are easier to manage: in Settings you can rename or recolor a group, reorder groups, and delete one, which now asks first (its habits stay, without a group). Edit… and Delete… are also in the context menu of a group’s header on Today.\n"
             "• In Statistics, “30d Avg” and a habit’s “30-Day Rate” no longer count today against a habit you haven’t done yet, and a habit with nothing to count yet shows “–” instead of 0%.\n"
             "• Statistics now has All and your groups before your habits. With Stride Pro, each has an Overview: the 30-day rate and average Strength, the habits ranked by Strength, and an 8-week trend.\n"
             "• New Group (Stride Pro) now lets you pick a color as well as a name.\n"
             "• Weekly Review (Stride Pro) now lists the week’s notes; choose one to open that day in History. You can also share the week as an image, with notes only if you include them.\n"
             "• Weekly Review on Mondays (Stride Pro): turn it on in Settings for a notification at 9:00 every Monday that reminds you to look back at last week.",
    "zh-Hans": "• 「今天」上的每个分组会显示当天的习惯完成了几个，例如 2/3，折叠时也会显示。\n"
               "• 分组更好管理了：在「设置」中可以重命名分组、更改颜色、调整顺序，删除前也会先确认（分组里的习惯会保留，变为未分组）。「今天」上分组标题的快捷菜单里也有「编辑…」和「删除…」。\n"
               "• 在「统计」中，习惯今天还没完成时，「30日均值」和习惯的「30日完成率」不再把今天算作错过；还没有可统计日子的习惯会显示「–」，而不是 0%。\n"
               "• 「统计」现在会在习惯前面列出「全部」和你的各个分组。有了 Stride Pro，每一项都有「概览」：30日完成率和平均习惯强度、按习惯强度排列的习惯，以及 8 周趋势。\n"
               "• 「新建分组」（Stride Pro）现在除了名称，还可以选择颜色。\n"
               "• 每周回顾（Stride Pro）现在会列出这一周的备注，选择一条就能在历史记录中打开那一天。还可以把这一周分享为图片，只有选择包含备注时才会带上备注。\n"
               "• 「周一的每周回顾通知」（Stride Pro）：在「设置」中开启后，每周一 9:00 会收到通知，提醒你回顾上周。",
    "zh-Hant": "• 「今天」上的每個分組會顯示當天的習慣完成了幾個，例如 2/3，摺疊時也會顯示。\n"
               "• 分組更好管理了：在「設定」中可以重新命名分組、更改顏色、調整順序，刪除前也會先確認（分組裡的習慣會保留，變為未分組）。「今天」上分組標題的快速選單裡也有「編輯…」和「刪除…」。\n"
               "• 在「統計」中，習慣今天還沒完成時，「30日均值」和習慣的「30日完成率」不再把今天算作錯過；還沒有可統計日子的習慣會顯示「–」，而不是 0%。\n"
               "• 「統計」現在會在習慣前面列出「全部」和你的各個分組。有了 Stride Pro，每一項都有「概覽」：30日完成率和平均習慣強度、按習慣強度排列的習慣，以及 8 週趨勢。\n"
               "• 「新增分組」（Stride Pro）現在除了名稱，也可以選擇顏色。\n"
               "• 每週回顧（Stride Pro）現在會列出這一週的備註，選擇一則就能在歷史紀錄中開啟那一天。也可以把這一週分享為圖片，只有選擇包含備註時才會附上備註。\n"
               "• 「週一的每週回顧通知」（Stride Pro）：在「設定」中開啟後，每週一 9:00 會收到通知，提醒你回顧上週。",
    "ja": "• 「今日」の各グループに、その日の完了数が「2/3」のように表示されるようになりました。折りたたんだグループにも表示されます。\n"
          "• グループを管理しやすくなりました。「設定」でグループの名前と色の変更、並べ替え、削除ができ、削除の前には確認が表示されます（グループ内の習慣は「グループなし」として残ります）。「今日」のグループの見出しのコンテキストメニューにも「編集…」と「削除…」があります。\n"
          "• 「統計」の「30日平均」と習慣の「30日達成率」で、まだ完了していない習慣の今日の分が未達成として数えられなくなりました。まだ集計できる日がない習慣は、0% ではなく「–」と表示されます。\n"
          "• 「統計」で、習慣の前に「すべて」と各グループが並ぶようになりました。Stride Pro では、それぞれの「概要」に、30日達成率と定着度の平均、定着度の高い順に並んだ習慣、8週間の推移が表示されます。\n"
          "• 「新しいグループ」（Stride Pro）で、名前に加えて色も選べるようになりました。\n"
          "• 週間レビュー（Stride Pro）に、その週のメモが表示されるようになりました。メモを選ぶと、その日の履歴が開きます。週を画像にしてシェアすることもでき、メモは含めるように選んだときだけ入ります。\n"
          "• 「毎週月曜に週間レビューを通知」（Stride Pro）：「設定」でオンにすると、毎週月曜 9:00 に、先週を振り返るよう通知が届きます。",
    "ko": "• 이제 ‘오늘’의 각 그룹에 그날 완료한 습관 수가 2/3처럼 표시되며, 그룹을 접어도 보입니다.\n"
          "• 그룹 관리가 쉬워졌습니다. ‘설정’에서 그룹의 이름과 색상을 바꾸고, 순서를 변경하고, 그룹을 삭제할 수 있으며, 삭제하기 전에 확인을 요청합니다(그룹의 습관은 ‘그룹 없음’으로 남습니다). ‘오늘’에 있는 그룹 머리글의 단축 메뉴에도 ‘편집…’과 ‘삭제…’가 있습니다.\n"
          "• ‘통계’의 ‘30일 평균’과 습관의 ‘30일 달성률’이 아직 완료하지 않은 습관의 오늘을 더 이상 놓친 날로 세지 않습니다. 아직 집계할 날이 없는 습관은 0% 대신 ‘–’로 표시됩니다.\n"
          "• 이제 ‘통계’에서 습관 앞에 ‘전체’와 각 그룹이 표시됩니다. Stride Pro에서는 각각의 ‘개요’에서 30일 달성률과 평균 습관 강도, 습관 강도 순으로 정렬된 습관, 8주 추세를 볼 수 있습니다.\n"
          "• ‘새 그룹’(Stride Pro)에서 이제 이름과 함께 색상도 고를 수 있습니다.\n"
          "• 주간 리뷰(Stride Pro)에 이제 그 주의 메모가 표시되며, 메모를 선택하면 ‘기록’에서 그날이 열립니다. 한 주를 이미지로 공유할 수도 있고, 메모는 포함하기로 선택한 경우에만 들어갑니다.\n"
          "• ‘매주 월요일 주간 리뷰’(Stride Pro): ‘설정’에서 켜면 매주 월요일 9:00에 지난주를 돌아보도록 알림이 옵니다.",
    "es-ES": "• Cada grupo de Hoy muestra cuántos de sus hábitos del día están hechos, por ejemplo 2/3, incluso con el grupo contraído.\n"
             "• Gestionar los grupos es más fácil: en Ajustes puedes cambiar el nombre o el color de un grupo, reordenar los grupos y eliminar uno, que ahora pide confirmación (sus hábitos se quedan, sin grupo). «Editar…» y «Eliminar…» están también en el menú contextual de la cabecera de un grupo en Hoy.\n"
             "• En Estadísticas, «Prom. 30d» y la «Tasa 30 días» de cada hábito ya no cuentan hoy como fallado mientras no lo hayas hecho, y un hábito sin nada que contar todavía muestra «–» en lugar de 0%.\n"
             "• Estadísticas muestra ahora «Todos» y tus grupos antes de tus hábitos. Con Stride Pro, cada uno tiene una Visión general: la tasa de 30 días y la fuerza media, los hábitos ordenados por fuerza y una tendencia de 8 semanas.\n"
             "• «Nuevo grupo» (Stride Pro) permite ahora elegir el color, además del nombre.\n"
             "• El Resumen semanal (Stride Pro) muestra ahora las notas de la semana; elige una para abrir ese día en el Historial. También puedes compartir la semana como imagen, con las notas solo si las incluyes.\n"
             "• «Resumen semanal los lunes» (Stride Pro): actívalo en Ajustes y cada lunes a las 9:00 recibirás una notificación que te recuerda repasar la semana pasada.",
  },
  # iOS (27); the Mac's 1.5.2 (28) has its own lines below.
  "1.5.2": {
    "en-US": "• Percentages on Today and in the widgets are now exact: 29 of 50 reads 58%, not 57%.",
    "zh-Hans": "• 「今天」和小组件上的百分比现在更准确了：50 个完成 29 个会显示 58%，而不是 57%。",
    "zh-Hant": "• 「今天」和小工具上的百分比現在更準確了：50 個完成 29 個會顯示 58%，而不是 57%。",
    "ja": "• 「今日」とウィジェットのパーセント表示が正確になりました。50件中29件の完了は、57%ではなく58%と表示されます。",
    "ko": "• ‘오늘’과 위젯의 퍼센트 표시가 정확해졌습니다. 50개 중 29개를 완료하면 57%가 아니라 58%로 표시됩니다.",
    "es-ES": "• Los porcentajes de Hoy y de los widgets ya son exactos: 29 de 50 muestra 58%, no 57%.",
  },
  # The Mac's 1.5.2 (28), looked up before "1.5.2" (`whats_new_for`): the Mac has no widgets.
  "1.5.2 MAC_OS": {
    "en-US": "• Percentages on Today are now exact: 29 of 50 reads 58%, not 57%.\n"
             "• In Statistics you can now choose All, a group or a habit with the keyboard: press Tab to reach it, then Space (with keyboard navigation turned on in System Settings).\n"
             "• With VoiceOver, habits and groups in Settings now have Move Up and Move Down actions.\n"
             "• Weekly Review (Stride Pro) now shows the change from the week before only when both weeks count the same habits.",
    "zh-Hans": "• 「今天」的百分比现在更准确了：50 个完成 29 个会显示 58%，而不是 57%。\n"
               "• 在「统计」中，现在可以用键盘选择「全部」、分组或习惯：按 Tab 键移到该项，再按空格键（需在“系统设置”中打开键盘导航）。\n"
               "• 使用 VoiceOver 时，「设置」里的习惯和分组新增了「上移」和「下移」操作。\n"
               "• 「每周回顾」（Stride Pro）现在只在两周统计的习惯相同时，才显示与前一周相比的变化。",
    "zh-Hant": "• 「今天」的百分比現在更準確了：50 個完成 29 個會顯示 58%，而不是 57%。\n"
               "• 在「統計」中，現在可以用鍵盤選擇「全部」、群組或習慣：按 Tab 鍵移到該項目，再按空白鍵（需在「系統設定」中開啟鍵盤導覽）。\n"
               "• 使用 VoiceOver 時，「設定」裡的習慣和群組新增了「上移」和「下移」動作。\n"
               "• 「每週回顧」（Stride Pro）現在只在兩週統計的習慣相同時，才顯示與前一週相比的變化。",
    "ja": "• 「今日」のパーセント表示が正確になりました。50件中29件の完了は、57%ではなく58%と表示されます。\n"
          "• 「統計」で、「すべて」、グループ、習慣をキーボードで選べるようになりました。Tabキーで移動し、スペースキーで選択します（システム設定でキーボードナビゲーションをオンにしている場合）。\n"
          "• VoiceOverで、「設定」の習慣とグループに「上に移動」と「下に移動」のアクションが加わりました。\n"
          "• 「週間レビュー」（Stride Pro）の前の週からの変化は、両方の週で同じ習慣を集計しているときだけ表示されるようになりました。",
    "ko": "• ‘오늘’의 퍼센트 표시가 정확해졌습니다. 50개 중 29개를 완료하면 57%가 아니라 58%로 표시됩니다.\n"
          "• ‘통계’에서 이제 ‘전체’, 그룹, 습관을 키보드로 선택할 수 있습니다. Tab 키로 이동한 다음 스페이스 바를 누르세요(시스템 설정에서 키보드 탐색을 켠 경우).\n"
          "• VoiceOver를 사용할 때 ‘설정’의 습관과 그룹에 ‘위로 이동’과 ‘아래로 이동’ 동작이 추가되었습니다.\n"
          "• ‘주간 리뷰’(Stride Pro)는 이제 두 주가 같은 습관을 집계할 때만 전주 대비 변화를 표시합니다.",
    "es-ES": "• Los porcentajes de Hoy ya son exactos: 29 de 50 muestra 58%, no 57%.\n"
             "• En Estadísticas ya puedes elegir «Todos», un grupo o un hábito con el teclado: pulsa Tabulador hasta llegar y luego la barra espaciadora (con la navegación por teclado activada en Ajustes del Sistema).\n"
             "• Con VoiceOver, los hábitos y los grupos de Ajustes tienen ahora las acciones «Mover arriba» y «Mover abajo».\n"
             "• El Resumen semanal (Stride Pro) muestra ahora el cambio respecto a la semana anterior solo cuando ambas semanas cuentan los mismos hábitos.",
  },
  # iOS (29); the Mac (29) has no widgets, so its lines below leave them out.
  "1.5.3": {
    "en-US": "• Habit names in the widgets are no longer cut short when Stride and your iPhone or iPad use different languages.\n"
             "• On a new device, Today now asks for permission when the habits from your account have reminders, so they can arrive there too.\n"
             "• New to Stride? Pick up to three habits to start with, then choose whether to get a reminder each evening.",
    "zh-Hans": "• 当 Stride 与 iPhone 或 iPad 使用不同语言时，小组件里的习惯名称不会再被截短。\n"
               "• 在新设备上登录后，如果账户里的习惯设有提醒，「今天」会请你允许通知，这样提醒在新设备上也能送达。\n"
               "• 初次使用 Stride 时，可以先选最多三个习惯，再决定是否每晚接收提醒。",
    "zh-Hant": "• 當 Stride 與 iPhone 或 iPad 使用不同語言時，小工具裡的習慣名稱不會再被截短。\n"
               "• 在新裝置上登入後，如果帳號裡的習慣設有提醒，「今天」會請你允許通知，這樣提醒在新裝置上也能送達。\n"
               "• 初次使用 Stride 時，可以先選最多三個習慣，再決定是否每晚接收提醒。",
    "ja": "• StrideとiPhoneやiPadの言語が異なるときに、ウィジェットの習慣名が途中で切れることがなくなりました。\n"
          "• 新しいデバイスでログインしたとき、アカウントの習慣にリマインダーがあれば、「今日」で通知の許可をお願いするようになりました。新しいデバイスにもリマインダーが届きます。\n"
          "• はじめてStrideを使うときは、最大3つの習慣を選んでから、毎晩のリマインダーを受け取るかどうかを決められます。",
    "ko": "• Stride와 iPhone 또는 iPad의 언어가 다를 때 위젯의 습관 이름이 잘리던 문제를 해결했습니다.\n"
          "• 새 기기에서 로그인했을 때 계정의 습관에 알림이 있으면 ‘오늘’에서 알림 허용을 요청합니다. 이제 새 기기에서도 알림을 받을 수 있습니다.\n"
          "• Stride를 처음 사용할 때 습관을 최대 3개까지 고른 다음, 매일 저녁 알림을 받을지 정할 수 있습니다.",
    "es-ES": "• Los nombres de los hábitos ya no se cortan en los widgets cuando Stride y tu iPhone o iPad usan idiomas distintos.\n"
             "• En un dispositivo nuevo, Hoy te pide ahora permiso si los hábitos de tu cuenta tienen recordatorios, para que también lleguen allí.\n"
             "• ¿Es tu primera vez con Stride? Elige hasta tres hábitos para empezar y decide después si quieres un recordatorio cada tarde.",
  },
  "1.5.3 MAC_OS": {
    "en-US": "• On a new device, Today now asks for permission when the habits from your account have reminders, so they can arrive there too.\n"
             "• New to Stride? Pick up to three habits to start with, then choose whether to get a reminder each evening.",
    "zh-Hans": "• 在新设备上登录后，如果账户里的习惯设有提醒，「今天」会请你允许通知，这样提醒在新设备上也能送达。\n"
               "• 初次使用 Stride 时，可以先选最多三个习惯，再决定是否每晚接收提醒。",
    "zh-Hant": "• 在新裝置上登入後，如果帳號裡的習慣設有提醒，「今天」會請你允許通知，這樣提醒在新裝置上也能送達。\n"
               "• 初次使用 Stride 時，可以先選最多三個習慣，再決定是否每晚接收提醒。",
    "ja": "• 新しいデバイスでログインしたとき、アカウントの習慣にリマインダーがあれば、「今日」で通知の許可をお願いするようになりました。新しいデバイスにもリマインダーが届きます。\n"
          "• はじめてStrideを使うときは、最大3つの習慣を選んでから、毎晩のリマインダーを受け取るかどうかを決められます。",
    "ko": "• 새 기기에서 로그인했을 때 계정의 습관에 알림이 있으면 ‘오늘’에서 알림 허용을 요청합니다. 이제 새 기기에서도 알림을 받을 수 있습니다.\n"
          "• Stride를 처음 사용할 때 습관을 최대 3개까지 고른 다음, 매일 저녁 알림을 받을지 정할 수 있습니다.",
    "es-ES": "• En un dispositivo nuevo, Hoy te pide ahora permiso si los hábitos de tu cuenta tienen recordatorios, para que también lleguen allí.\n"
             "• ¿Es tu primera vez con Stride? Elige hasta tres hábitos para empezar y decide después si quieres un recordatorio cada tarde.",
  },
}


def whats_new_for(version_string, platform):
    """The platform's own copy when it has one, else the version's; None when there is neither."""
    return WHATS_NEW_BY_VERSION.get(f"{version_string} {platform}") or WHATS_NEW_BY_VERSION.get(version_string)


def versions(app_id, version_string):
    """All appStoreVersions with this versionString, keyed by platform."""
    d = a.get(f"/apps/{app_id}/appStoreVersions", params={
        "filter[versionString]": version_string, "limit": 20,
        "fields[appStoreVersions]": "versionString,platform,appStoreState",
    })
    return {v["attributes"]["platform"]: v for v in d["data"]}


def previous_localizations(app_id, platform, exclude_version):
    """Metadata from the newest other version on this platform, to copy forward."""
    d = a.get(f"/apps/{app_id}/appStoreVersions", params={
        "filter[platform]": platform, "limit": 10,
        "fields[appStoreVersions]": "versionString,platform,appStoreState",
    })
    for v in d["data"]:
        if v["id"] == exclude_version:
            continue
        locs = a.get_version_localizations(v["id"])
        if locs:
            return {l["attributes"]["locale"]: l["attributes"] for l in locs}
    return {}


def ensure_version(app_id, platform, version_string):
    existing = versions(app_id, version_string).get(platform)
    if existing:
        print(f"  [{platform}] version {version_string} already exists "
              f"({existing['attributes']['appStoreState']})")
        return existing["id"]
    print(f"  [{platform}] creating version {version_string}...")
    r = a.post("/appStoreVersions", {"data": {
        "type": "appStoreVersions",
        "attributes": {"platform": platform, "versionString": version_string,
                       "releaseType": "MANUAL"},   # see the module docstring
        "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
    }})
    return r["data"]["id"]


def ensure_localizations(app_id, platform, version_id, version_string):
    whats_new_all = whats_new_for(version_string, platform)
    if whats_new_all is None:
        raise SystemExit(f"No What's New copy for {version_string} — add it to "
                         f"WHATS_NEW_BY_VERSION in this script before releasing.")
    have = {l["attributes"]["locale"]: l for l in a.get_version_localizations(version_id)}
    prev = previous_localizations(app_id, platform, version_id) if len(have) < len(STORE_LOCALES) else {}
    for loc, copy in STORE_LOCALES.items():
        whats_new = whats_new_all[copy]
        if loc in have:
            if have[loc]["attributes"].get("whatsNew") == whats_new:
                print(f"    {loc}: what's-new already set")
                continue
            a.update_localization(have[loc]["id"], whats_new=whats_new)
            print(f"    {loc}: what's-new updated")
        else:
            src = prev.get(loc, {})
            a.create_localization(
                version_id, loc,
                description=src.get("description", "") or "",
                keywords=src.get("keywords", "") or "",
                promotional_text=src.get("promotionalText", "") or "",
                whats_new=whats_new)
            print(f"    {loc}: created" + (" (metadata copied forward)" if src else " (EMPTY metadata — fill it in)"))


def find_build(app_id, build_number, platform):
    d = a.get("/builds", params={
        "filter[app]": app_id, "filter[version]": str(build_number),
        "limit": 20, "include": "preReleaseVersion",
        # preReleaseVersion MUST be listed here. fields[builds] is a whitelist over
        # relationships too, so omitting it makes ASC return the builds with an EMPTY
        # relationships object while still shipping the preReleaseVersions in
        # `included` — the platform can then never be matched, find_build returns None
        # for a build that plainly exists, and the caller waits out its whole timeout.
        "fields[builds]": "version,processingState,expired,uploadedDate,preReleaseVersion",
        "fields[preReleaseVersions]": "platform,version",
    })
    pre = {i["id"]: i["attributes"]["platform"] for i in d.get("included", [])
           if i["type"] == "preReleaseVersions"}
    for b in d["data"]:
        rel = b.get("relationships", {}).get("preReleaseVersion", {}).get("data")
        if rel and pre.get(rel["id"]) == platform and not b["attributes"].get("expired"):
            return b
    return None


def attach_build(version_id, build_id):
    a.patch(f"/appStoreVersions/{version_id}/relationships/build",
            {"data": {"type": "builds", "id": build_id}})


def submission_versions(sub_id):
    """appStoreVersion ids in a review submission.

    `include=appStoreVersion` is required: without it every item comes back with empty
    relationships, and the old "is this version already in the submission?" test was
    always false.
    """
    items = a.get(f"/reviewSubmissions/{sub_id}/items",
                  params={"include": "appStoreVersion", "limit": 50})["data"]
    return {(i.get("relationships", {}).get("appStoreVersion", {}).get("data") or {}).get("id")
            for i in items} - {None}


def submit(app_id, platform, version_id):
    """Submit `version_id` for review. Returns True only if it is now submitted.

    reviewSubmissions is the current API; appStoreVersionSubmissions is retired.

    This used to take the first open submission it found and, if that one was already
    WAITING_FOR_REVIEW or IN_REVIEW, print "nothing more to do" and return — without looking
    at WHICH version it held. With 1.2.1 still in review, `finish 1.2.2` would have attached
    the build, printed that line, exited 0, and never submitted 1.2.2.
    """
    d = a.get("/reviewSubmissions", params={
        "filter[app]": app_id, "filter[platform]": platform,
        "filter[state]": "READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW", "limit": 10})
    draft = None
    for sub in d["data"]:
        state = sub["attributes"]["state"]
        held = submission_versions(sub["id"])
        if state == "READY_FOR_REVIEW":
            draft = sub
        elif version_id in held:
            print(f"  [{platform}] already submitted: submission {sub['id']} is {state}")
            return True
        else:
            print(f"  [{platform}] NOT SUBMITTED: submission {sub['id']} is {state} with another "
                  f"version ({', '.join(sorted(held)) or 'unknown'}). Wait for it to finish, or "
                  f"remove it in App Store Connect, then run finish again.")
            return False

    sub = draft
    if sub is None:
        sub = a.post("/reviewSubmissions", {"data": {
            "type": "reviewSubmissions",
            "attributes": {"platform": platform},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
        }})["data"]
        print(f"  [{platform}] created review submission {sub['id']}")
    if version_id not in submission_versions(sub["id"]):
        a.post("/reviewSubmissionItems", {"data": {
            "type": "reviewSubmissionItems",
            "relationships": {
                "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub["id"]}},
                "appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}},
            }}})
        print(f"  [{platform}] added version to submission")
    a.patch(f"/reviewSubmissions/{sub['id']}", {"data": {
        "type": "reviewSubmissions", "id": sub["id"], "attributes": {"submitted": True}}})
    print(f"  [{platform}] SUBMITTED for review")
    return True


def parse_platform(args):
    """Takes `--platform IOS|MAC_OS` out of `args` (a list, changed in place).

    Returns the platforms the command acts on — the one named, or every one in PLATFORMS when
    the option is absent — or None when the option has no value, an unknown one, or is given
    twice. A second `--platform` used to stay in the arguments: ignored after the build number,
    read as the version or the build before them.
    """
    if "--platform" not in args:
        return list(PLATFORMS)
    i = args.index("--platform")
    if i + 1 >= len(args) or args[i + 1] not in PLATFORMS:
        return None
    platforms = [args[i + 1]]
    del args[i:i + 2]
    if "--platform" in args:
        return None
    return platforms


# The positional arguments each command takes, the command included: exactly these.
ARITY = {"show": 2, "prepare": 2, "cancel": 2, "release": 2, "finish": 3}
# A version string or a build number: one to three dot-separated integers (CFBundleShortVersionString
# and CFBundleVersion).
DOTTED_NUMBER = re.compile(r"[0-9]+(\.[0-9]+){0,2}")


def usage_error(args):
    """Why `args`, with `--platform` already taken out, is not a command line; None if it is one.

    Every argument has to be accounted for. Until the 1.4.1 W7 review only the exact
    `--platform <value>` pair was taken out and nothing else was checked, so
    `cancel 1.4.1 --platform=MAC_OS`, `--plaform MAC_OS`, `-p MAC_OS` or a bare `MAC_OS` landed in
    the build-number slot or past it. cancel and release never read that slot and finish read only
    the build there, so `platforms` stayed at both: the command pulled an iOS review in progress
    out of review, released iOS too, or submitted the Mac before its gate. None of those App Store
    Connect writes can be undone: a release is public, and a cancelled review starts over.
    """
    options = [x for x in args if x.startswith("-")]
    if options:
        if options[0].startswith("--platform="):
            value = options[0].split("=", 1)[1]
            return f"write `--platform {value}`, two words, not {options[0]!r}"
        return f"unknown option {options[0]!r}: the only option is `--platform IOS|MAC_OS`"
    if not args:
        return "no command"
    cmd = args[0]
    if cmd not in ARITY:
        return f"unknown command {cmd!r}"
    if cmd == "finish" and len(args) == 2:
        return "finish needs a build number"
    if len(args) != ARITY[cmd]:
        takes = "a version and a build number" if cmd == "finish" else "a version"
        got = " ".join(args[1:]) or "nothing"
        return f"{cmd} takes {takes} and nothing else; got: {got}"
    for label, value in zip(("version", "build number"), args[1:]):
        if not DOTTED_NUMBER.fullmatch(value):
            return f"{value!r} is not a {label}: one to three dot-separated integers"
    return None


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    # `--platform IOS|MAC_OS` limits prepare/finish/release/cancel to one platform. Added for
    # 1.4.0, whose iOS half was submitted while the Mac half still waited on its own UI pass:
    # finish used to submit every platform that had a version record. `cancel` honours it since
    # 1.4.1: it used to pull every platform's submission of the version out of review, so
    # cancelling the Mac submission to swap its build also cancelled an iOS review in progress.
    # `show` reports every platform either way. The whole command line is checked before anything
    # reaches the network (usage_error).
    platforms = parse_platform(args)
    if platforms is None:
        print(f"--platform takes one of {PLATFORMS}, once, as `--platform <value>`"); return 1
    problem = usage_error(args)
    if problem:
        print(f"{problem}\n{__doc__}"); return 1
    cmd, version_string = args[0], args[1]
    build_number = args[2] if cmd == "finish" else None
    app_id = a.find_app()

    if cmd == "show":
        for p, v in versions(app_id, version_string).items():
            at = v["attributes"]
            print(f"  {p:8} {at['versionString']:8} {at['appStoreState']}")
            for l in a.get_version_localizations(v["id"]):
                print(f"      {l['attributes']['locale']:8} whatsNew="
                      f"{(l['attributes'].get('whatsNew') or '')[:48]!r}")
        return 0

    if cmd == "prepare":
        for p in platforms:
            vid = ensure_version(app_id, p, version_string)
            ensure_localizations(app_id, p, vid, version_string)
        return 0

    if cmd == "cancel":
        # Only a submission that holds THIS version is cancelled — never "the first open one"
        # (the mistake `submit` used to make, see its docstring) — and only on `platforms`.
        not_cancelled = []
        found = {p: v for p, v in versions(app_id, version_string).items() if p in platforms}
        for p in platforms:
            if p not in found:
                print(f"  [{p}] no {version_string} version — nothing to cancel")
        for p, v in found.items():
            d = a.get("/reviewSubmissions", params={
                "filter[app]": app_id, "filter[platform]": p,
                "filter[state]": "READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW,UNRESOLVED_ISSUES",
                "limit": 10})
            hit = [sub for sub in d["data"] if v["id"] in submission_versions(sub["id"])]
            if not hit:
                print(f"  [{p}] no open submission holds {version_string} "
                      f"({v['attributes']['appStoreState']})")
                continue
            for sub in hit:
                a.patch(f"/reviewSubmissions/{sub['id']}", {"data": {
                    "type": "reviewSubmissions", "id": sub["id"], "attributes": {"canceled": True}}})
                print(f"  [{p}] cancel requested for submission {sub['id']} "
                      f"(was {sub['attributes']['state']})")
        # Cancelling is asynchronous on Apple's side. Only the platforms asked for are waited on
        # and reported: another platform's review is none of this command's business.
        for _ in range(20):
            states = {p: v["attributes"]["appStoreState"]
                      for p, v in versions(app_id, version_string).items() if p in platforms}
            if not any(st in ("WAITING_FOR_REVIEW", "IN_REVIEW") for st in states.values()):
                break
            time.sleep(15)
        for p, st in states.items():
            print(f"  [{p}] {version_string} now {st}")
            if st in ("WAITING_FOR_REVIEW", "IN_REVIEW"):
                not_cancelled.append(p)
        if not_cancelled:
            print(f"STILL IN REVIEW: {', '.join(not_cancelled)}"); return 1
        return 0

    if cmd == "release":
        # Only an approved, held version can be released; anything else is reported, not forced.
        not_released = []
        for p, v in versions(app_id, version_string).items():
            if p not in platforms:
                continue
            state = v["attributes"]["appStoreState"]
            if state == "READY_FOR_SALE":
                print(f"  [{p}] already live"); continue
            if state != "PENDING_DEVELOPER_RELEASE":
                print(f"  [{p}] {state} — not approved and held, so not released")
                not_released.append(p); continue
            a.post("/appStoreVersionReleaseRequests", {"data": {
                "type": "appStoreVersionReleaseRequests",
                "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": v["id"]}}},
            }})
            print(f"  [{p}] release requested")
        if not_released:
            print(f"NOT released: {', '.join(not_released)}"); return 1
        return 0

    if cmd == "finish":
        # Every platform that doesn't end up submitted is named here and makes the exit code
        # non-zero. Each of these used to be a `continue` and the command still exited 0.
        not_submitted = []
        for p in platforms:
            vid = versions(app_id, version_string).get(p, {}).get("id")
            if not vid:
                print(f"  [{p}] no {version_string} version — run prepare first")
                not_submitted.append(p); continue
            b = find_build(app_id, build_number, p)
            for _ in range(60):          # processing usually lands inside 15 min
                if b and b["attributes"]["processingState"] == "VALID":
                    break
                print(f"  [{p}] build {build_number} "
                      f"{b['attributes']['processingState'] if b else 'not uploaded yet'} — waiting 60s")
                time.sleep(60)
                b = find_build(app_id, build_number, p)
            else:
                print(f"  [{p}] build {build_number} never became VALID — stopping")
                not_submitted.append(p); continue
            attach_build(vid, b["id"])
            print(f"  [{p}] attached build {build_number}")
            if not submit(app_id, p, vid):
                not_submitted.append(p)
        if not_submitted:
            print(f"FAILED: {version_string} was NOT submitted for {', '.join(not_submitted)}")
            return 1
        return 0

    print(__doc__); return 1


if __name__ == "__main__":
    sys.exit(main())
