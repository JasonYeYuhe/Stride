# Stride — 交接说明（新会话先读这份）

你接手 Stride 的开发。Stride 是 iOS / iPadOS / macOS 的习惯追踪 App：客户端是 SwiftUI + SwiftData + 小组件，同步服务器是 Node/Express + SQLite（Azure VM）。用中文回复我。

**你的任务有两件：**
1. 把 1.5.2 收尾：审核通过后等我说"上线"，再发布、合并、打标签。
2. 准备下一版 1.5.3：先写计划给我看，我同意后再动代码。

上个会话只剩一件事：在 iPhone 17 Pro Max 模拟器上测完付费页。其余全部由你接手。

## 先读这些

- `RELEASE-1.5.2.md`：看 Diagnosis、S1–S5、What success looks like 和最后的 Progress log。
- 记忆里的 `project_next_phase_plan.md`、`feedback_1_5_2_delegation.md`、`reference_asc_analytics.md`、`reference_screenshots.md`、`feedback_stride_blind_spots.md`。
- 工作目录是 worktree `~/Library/Caches/Stride-build/wt-1.5.2`，分支 `release/1.5.2`。不要在 `~/Documents/Stride` 里改代码：它在 iCloud 里，有很多 " 2" / " 3" 的重复文件，不要动它们。

## 现在的状态（2026-12-25）

- **线上是 1.5.1 (26)**，iOS 和 Mac 都是。
- **1.5.2 在审核中，都是手动发布：** iOS (27) 从 `6667051` 构建，12-24 提交；Mac (28) 从 `70b8a0e` 构建，12-25 提交。写这份说明时都是 WAITING_FOR_REVIEW。
- 草稿 PR：https://github.com/JasonYeYuhe/Stride/pull/15 。main 的 CI 是红的，原因是两条服务器测试写死了过期日期；修复在这个 PR 里，合并后才会变绿。
- **付费页检查：** 我让上个会话直接测。商店端已通过：三个商品都是已批准，7 天试用在 175 个地区都有；付费页代码从 1.5.1 起没改过。模拟器部分写这份说明时还在等机器空闲，结果见 `~/Library/Caches/Stride-build/plan-1.5.2/paywall/RESULT.md`。如果那里还是 PENDING，先问我上个会话是否还在跑；测出故障就排在 1.5.3 第一项。

## 第一件：1.5.2 收尾

1. 查状态：`python3 scripts/release.py show 1.5.2`。
2. 通过后告诉我，等我说"上线"，再跑 `release.py release 1.5.2 [--platform IOS|MAC_OS]`，然后回读确认。
3. 两边都上线后，用 `--no-ff` 合并 PR #15，打标签 `v1.5.2`，确认 main 的 CI 变绿。
   - 主仓库里有我（上个会话）留下的未跟踪草稿 `~/Documents/Stride/RELEASE-1.5.2.md`，会挡住 pull。先和分支里的版本比对，不要强制覆盖。
4. iOS 上线 3 天后跑 `scripts/search_rank.py`，和 `~/Library/Caches/Stride-build/plan-1.5.2/search-2026-12-23.txt` 对比（基线：35 个词里 12 个能搜到，8 个在前 50）。
5. 上线后 4 周和 8 周，各读一次分析数据，判断标准在 `RELEASE-1.5.2.md` 的 What success looks like。
6. 都上线后才能清理 `~/Library/Caches/Stride-build/` 里的 `release-1.5.1`。1.5.2 的两个构建副本留到再下一版上线。

## 第二件：1.5.3 的计划

写 `RELEASE-1.5.3.md`，格式照 `RELEASE-1.5.2.md`。分支从 `release/1.5.2` 切；PR #15 如果已经合并，就从 main 切。

**已知数据（09-25 到 12-23，括号里是再往前 90 天）：**

| 设备 | 展示 | 页面浏览 | 首次下载 |
|---|---|---|---|
| iPhone | 850（547） | 150（69） | 38（19） |
| Mac | 1593（1375） | 27（33） | 2（4） |

- iPhone 的问题是没人看到，1.5.2 的关键词和副标题就是改这个，效果要等上线后才知道。
- Mac 搜索展示 1569 次，下载 0 次。这是旧截图的数据，新截图 12-23 才上线。
- 41 次首次下载里有 17 次来自其他 app 的链接，苹果只列出 ChatGPT 这一个来源名。
- 日本 iPhone 搜索展示 116 次，下载 0 次。
- 8 周内 20 次首次下载，Pro 成交、试用、订阅都是 0。这么小的量，0 成交说明不了付费页有问题。
- 2026 年 10 月统计的 17 个安装里，约 2 个之后又打开过。样本很小，但指向留存。

**候选内容。前两项是已经答应的，其余由你比较后给建议：**
1. **小组件习惯名被截断（S3.5）：** App 语言设成日语、iPhone 系统是英语时，中号小组件显示"30分…"。位置在 `StrideWidget/Sources/StrideWidget.swift` 的 `HabitRowLabel`。先在模拟器里复现（要用 ad-hoc 签名的构建），再改。
2. **iPad 带字幕的截图**，7 个语言页面。`scripts/screenshots.sh` 目前只支持 iPhone；es-MX 用 es-ES 的图。
3. **新用户第一次打开（留存）：** 现在的引导是 4 页纯介绍，没有带用户建第一个习惯，也没有问提醒。这是 1.5.2 计划里写明的 1.5.3 首选。先弄清楚现有数据能不能衡量效果。
4. **Mac 商店页：** 等新截图有几周数据再决定要不要改，不要提前动。
5. **ChatGPT 等外部来源：** 看公开网页（`stride-site` 和商店描述）能不能让这类工具更容易准确介绍 Stride。
6. **其他旧候选：** 分享图隐藏习惯名、ShareStreakView 的 Mac 按钮、Daily Reminder 剩下的一半。

价格和付费墙不改，除非付费页测试发现故障。计划里写清楚要我决定的问题，每个都附你的建议。

## 哪些事要我点头

- 1.5.2 的整体授权还有效，到两边都上线为止：ASC 写入、签名、上传、提交审核可以直接做，每次告诉我。
- **1.5.3 还没有授权。** 计划写完时问我一次，在那之前，ASC 写入、签名、上传、提交都要先问。
- 任何版本都必须先问我：上线、花钱、生产部署、动用户数据。`check_demo_account.sh` 要读生产 token，每次提交前单独问一次。
- 生产 token 和凭据由我来粘贴，你不碰。生产的 request-link 每次最多发一封。

## 硬规则

- 这台 Mac 上绝不运行真实 bundle id 的 Stride。Mac 测试版（…mactest）只按路径启动，按 pid 停止。
- 不要占用我的屏幕；需要时先问。
- 上传前核对**那个提交本身**的 CI：`gh run list --commit <完整 sha>`。
- 不用 TestFlight，不要我做真机验收。
- 每个新字符串都要进 6 种语言。主分支只用 `--no-ff` 合并。只按文件名提交，不用 `git add -A` 或 `commit -a`；`server/node_modules` 是软链接，不要提交。
- Gemini 只能通过 agy 调用，workspace 指向一次性的 `git archive` 副本。
- 不要跑 `update_screenshots.py`、`appstore_metadata.py`、`ship.sh`。
- 模拟器：按 UDID 选设备，先拿 `/tmp/lock-<设备>`，不删除、不抹掉。开机后先等 1～2 分钟再发命令；机器很忙时会卡死，等空下来再开。
- 磁盘：低于 30 GB 先告诉我再开模拟器。12-25 只剩约 12 GB。

## 省时间的提示

- 分析数据可以直接从 API 读，不用找我要截图：`~/Library/Caches/Stride-build/plan-1.5.2/analytics/` 里的 `an.py`（下载，在仓库根目录跑）和 `rep.py`（汇总）。销量和崩溃用 `scripts/metrics_snapshot.py`。
- StoreKit 测试在 iOS 27 上会跳过，要在 iOS 18.5 的设备上跑，命令在 `scripts/ci/run_hosted_tests.sh` 开头。跑过它的模拟器会一直用本地测试商店，不能拿来验证真实价格。
- `DataBackupTests` 用固定的 UserDefaults 名字，不要同时在两个时区跑同一个测试类。

先告诉我 1.5.2 的审核状态，再开始写 1.5.3 的计划。
