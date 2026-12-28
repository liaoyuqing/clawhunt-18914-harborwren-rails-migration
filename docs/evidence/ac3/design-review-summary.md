# AC3 Verifier 独立设计复核摘要

- 日期：2026-12-29（Asia/Shanghai）。
- 复核角色：独立 AI 上下文复核，与实现者隔离；不是具名人类工程师签核。
- 复核对象：最终快照（见 §2）。
- 最终结论：**通过（无阻断项；保留非阻断残余，见 §5、§6）**。

## 1. 输入范围与未读材料声明

已读：
- 需求快照；`TASK.md`（最终题面）；
- `starter/` 旧实现（仅用于确认起点为旧工程、旧页面结构、基线测试与既有 UI 文本）；
- `verifier/core/run.rb`、`verifier/ui/run.mjs`、`verifier/ui/package.json`；
- `README.md`、`verifier/README.md`、`docker-compose.yml`；
- `docs/evidence/` 下全部日志、`docs/evidence/ac4/mutants.json`、`docs/evidence/ac2/summary.json`、`docs/evidence/ac5/gems.json`；截图只列文件清单与时间戳，未逐张查看；
- 旧版独立复核的两份报告（第一阶段预期矩阵、第二阶段 verifier 审计），用于逐项核对旧发现是否关闭。

未读：
- 任何参考解、替代解、负向变体实现源码或补丁；
- 旧的内部实现源码；
- 许可证/来源声明正文未纳入本轮 verifier 结论（不属于本次设计复核范围）。

方式：静态阅读 + 对公开日志/JSON 的程序化重算（SHA-256、检查计数、结果 JSON 哈希、各变体通过/失败数与失败组）。未启动 Docker、PostgreSQL、Rails 或 Playwright，未重新运行 verifier 或基线测试；所有实跑数字来自仓库内证据日志。本摘要只对 §2 的最终快照负责。

## 2. 最终快照 SHA-256

| 文件 | 字节 | SHA-256 |
|---|---:|---|
| `TASK.md` | 19,576 | `9ED95CDC8004D0BFBA47E00A2E9673472E225C290C9D5F701EAF48A58D2F396F` |
| `verifier/core/run.rb` | 88,578 | `D91EB21C6C25469752C02851C043D5299CF354B014CC301F8B0A5A703B6851AC` |
| `verifier/ui/run.mjs` | 15,635 | `F385F5356AA75CA5B9B5F07D3BEB131E50BF51110EE3F6A91C062162890A79A4` |
| `README.md` | 13,062 | `29F295A124A8281B14A763F1BF8A9E1302C4E26298C8FF06E2064282F41D83E3` |
| `verifier/README.md` | 6,047 | `F93221B9406D371951BF30D6C4D0459ACBF20449281C13D9DC8A8D81C0EE580B` |

`TASK.md` 为 200 行；标题恰出现 1 次；旧版的截断/整段重复已修复，正则句完整；L124 的零金额措辞统一为 “negative of `total_cents` (zero when the total is zero)”。

2026-12-29 命令文档修复说明：`README.md`、`verifier/README.md`、`reference/README.md`、`reference/mutants/README.md` 中核心 verifier 的第二条命令已显式补上 `RAILS_ENV=test bundle exec ruby /verifier/core/run.rb`（原先只在前一条 `bin/rails` 前设置，compose 镜像默认 `RAILS_ENV=development` 会串库）。上表 `README.md` 与 `verifier/README.md` 的字节数和哈希已更新；`TASK.md`、`verifier/core/run.rb`、`verifier/ui/run.mjs` 未变，复核结论不变。

## 3. 核心覆盖矩阵摘要

core 为 9 组 159 项；UI 为 40 项（1280×800 与 390×844 各 20 项）。

| 组 | 项数 | 重点 |
|---|---:|---|
| `schema_constraints` + `schema_constraints_extended` | 15 + 26 = 41 | 原生 SQL 约束探针：版本/状态/金额/total 恒等/外键/唯一/leg position 与 code/组件/发帖符号与唯一/issue/run 约束；含 UPDATE 探针；合法对照由 setup 插入并在事务内回滚。 |
| `legacy_migration_and_resume` | 22 | 迁移前/首批后 reconcile 必失败；对第三源行持行锁并由 FK 插入等待，硬杀后保留首批 checkpoint、无半条订单；恢复终态 cursor=16、migrated_count=8、issue_count=8、completed；重跑幂等；batch=0 非零退出；raw_payload 优先；列/payload 版本不一致；constraint_violation 隔离。 |
| `compatibility_and_api` | 37 | v0/v1 golden 与 JSON 类型；confirm/cancel 精确响应与状态、同 operation 重放、异 operation 409；新 v0/v1 创建与 floor 定价；重复 reference；4 个创建 422；拒绝后无行。 |
| `reconcile` | 17 | 正常态五 checks 与精确计数；confirm/cancel posting、component、capacity、未记账 legacy 行的篡改检测与恢复；exit 码、`ok`、`errors`。 |
| `capacity_and_zero_total` | 8 | 顺序填满与 `sailing_full`；零总额创建/确认/取消与零 posting。 |
| `query_bounds_and_regression` | 10 | DOM hook 文本；manifest/settlement ≤8 SELECT；1→7 单查询数不增长（允许 +1）；行数与计数。 |
| `concurrency` | 23 | 同/异 operation_id 并发 confirm/cancel；confirm vs cancel；同 reference 并发创建；剩 1 位并发不超卖；并发后 reconcile。 |
| `legacy_archive_immutability` | 1 | bookings 全列、ledger_entries 全行首尾快照一致。 |

实跑：参考实现与另一份独立正确实现均 core 159/159、UI 40/40、基线 8 runs / 56 assertions 全绿；旧 starter core 15 passed / 69 failed、exit 1；六个负向变体全部 exit 1（passed/failed 分别为 140/19、143/16、130/29、138/21、154/5、132/27），失败组与缺陷类别对应；两次全新卷运行均 159/0，其结果 JSON 文本的 SHA-256 经重算一致：`F67F986AD471BFC7D3B6134B110C3CA9C9E30D5C50FE563210C9A75270C1F231`。

## 4. 旧审计 P0 发现与修复关闭对照

| 旧 P0 主题 | 本快照状态 | 依据（仓库内相对路径） |
|---|---|---|
| TASK 结构损坏、零总额文案矛盾 | 关闭：200 行、标题 1 次、正则完整、措辞统一 | `TASK.md` |
| legacy 不可变性检查不足 | 关闭：bookings 全列 + ledger_entries 全行，在 core 开始与结束比较；starter 运行中 legacy bookings 16→47 被抓到 | `verifier/core/run.rb`；`docs/evidence/ac1/starter-core.log` |
| DB 约束探针不足 | 关闭：41 个原生 SQL 探针，含 UPDATE 与更多表/约束 | `verifier/core/run.rb` |
| reconcile 可被硬编码/绕过 | 关闭：迁移前与首批后必失败；posting/component/capacity/未记账 legacy 篡改分别触发 exit 1、`ok:false`、对应 check 为 false、`errors` 非空，并可恢复 | `verifier/core/run.rb`；`docs/evidence/ac3/reference-core.log` |
| 迁移摘要/终态/失败退出/raw 优先/版本/约束隔离缺口 | 关闭：最终 cursor 16、8/8/completed，重跑幂等，batch=0 非零退出，raw_payload 优先，schema_version_mismatch、constraint_violation 隔离 | `verifier/core/run.rb`；`TASK.md` |
| 误杀绑定（锁协议、HTML 字面串、reconcile 顺序/键、时间戳、坏行映射、单行 JSON） | 基本关闭：TASK 写明行锁 + FK 等待协议；HTML 改用 DOM 解析与文本归一化；reconcile 允许额外键/顺序；TASK 要求时间戳；8 行 reason 映射入 TASK；JSON 解析支持跨行。残余：UI 仍用 `tr[...]` 选择器并检查行内 reference 与状态文本 | `TASK.md`；`verifier/core/run.rb`；`verifier/ui/run.mjs` |
| 并发创建/容量不足 | 关闭：同 reference 并发创建（1×201 + 3×409 `duplicate_reference`，恰 1 行）；剩 1 位时并发创建（1×201 + 3×409 `sailing_full`，不超卖）；confirm vs cancel 混合竞态；并发后 reconcile 通过。残余：进程内 4 线程，非独立 Puma HTTP | `verifier/core/run.rb`；`docs/evidence/ac3/reference-core.log` |
| UI 属性/operation_id 新鲜度/flash/三页 overflow 缺口 | 关闭：booking-reference、按状态显示按钮、flash、confirm/cancel/重渲染取消表单的 operation_id 非空且互不相同、posting 行 `data-kind`/`data-operation-id`/`posting-kind`/`posting-amount`、三页两视口无水平溢出检查均加入。残余：README 的“root no longer masking overflow”与脚本实现不符（未移除 `overflow-x:hidden`）；无 stale form 用例 | `verifier/ui/run.mjs`；`verifier/README.md`；`starter/app/views/layouts/application.html.erb` |
| 证据缺口 | 关闭：参考/替代 core+UI、starter core、三份基线、六变体、两次空卷均有日志/JSON。审计快照后已补齐 README 引用的 `docs/evidence/ac5/checksums.sha256`（117 项清单；审计时曾缺失）；两次空卷日志首行显示 db 容器在 up 阶段已是 `Running` 且无 `down -v`/建库输出，空卷声明不能由公开日志独立证明 | `docs/evidence/ac1`、`docs/evidence/ac2`、`docs/evidence/ac3`、`docs/evidence/ac4`；`README.md` |
| UI 与 core 共用开发/测试库导致冲突 | 关闭：core 用 `RAILS_ENV=test` 的测试库并 drop/create/migrate/seed，UI 用 development 库并各自重置；文档写明 | `README.md`；`verifier/README.md`；`docker-compose.yml` |

## 5. 残余边界与风险（如实）

**重要但非阻断**：
1. verifier 不运行 `bin/rails test`，也不校验 `starter/test/integration/legacy_flow_test.rb` 断言是否被改；候选理论上可弱化基线断言而 core 仍通过。基线全绿由参考/替代实现的日志证明，而非由 verifier 强制。
2. 两次空卷日志不能独立证明“空卷新建”：日志显示 db 容器在 `up -d db` 时已是 `Running`，未见 `down -v` 与建库输出；`fresh_volume: true` 依赖 `docs/evidence/ac2/summary.json` 的记述。两次 159/0 与结果哈希一致本身已独立重算成立。
3. `TASK.md` 部分明文契约尚无对应检查：cancel 后重放旧 confirm operation 应 409 `cancelled`；operation_id 120/121 边界与缺失/空白；创建的 11 个 422 码中 7 个（`invalid_reference`、`invalid_status`、`malformed_payload`、`invalid_leg`、`invalid_discount`、`unknown_sailing`、`schema_version_mismatch`）；响应 Content-Type；GET 未知 reference 404；非零订单零 posting 的 DB 拒绝；reconcile 删除 issue、给 held 挂 posting、重复运行只读；迁移 summary 字段、raw_payload 空白、N=1、主数据列与 payload code 冲突、零总额旧行、取消释放后再占用座位等。
4. UI overflow 检查读取 root/body `scrollWidth` 与 header/main 的边界，但未移除 starter 布局的 `html, body { overflow-x: hidden }`；`verifier/README.md` 声称“root no longer masking overflow”与实现不符，理论上可能漏检。

**低风险边界**：
- UI 仍以 `tr[data-test="posting"]`、`tr[data-test="sailing-booking-row"]` 定位，并要求 posting 行含 reference、manifest 行含 reference 与 held/confirmed/cancelled 文本；`TASK.md` 只规定 data-test 与属性。starter 既有视图正是 tr 且含这些文本，实际误杀概率低；core 的 manifest 行文本检查同理。
- 并发为进程内 4 线程、单轮、独立数据库连接，非真实 Puma HTTP；不是负载测试。
- 查询计数只统计以 `SELECT` 开头的 SQL（不计 WITH/CTE 或绕过通知的连接）；“不增长”断言放宽为大规模 ≤ 小规模 + 1；settlement 只测 9 posting 一个状态。
- legacy 快照只有开始/结束两次，无分阶段快照；`ledger_entries` 冻结未在 `TASK.md` 明说，属轻微超题面检查。
- SQL 探针 setup 只提供 TASK 列与时间戳；合法实现若增加无默认值的额外 NOT NULL 列（TASK 允许额外列）会 setup 失败；若实现用延迟触发器要求提交时订单完整也会 setup 失败（TASK 未要求）。
- 迁移中断测试的 child 日志固定为 `/tmp/harborwren-migrate-interrupt.log`，30 秒期限；并发/慢环境可能误判。
- 截图与日志时间戳不同（日志为批量复制时间），不能证明同一次运行；截图未逐张审阅。

## 6. 最终结论

**通过。** 旧审计的七类 P0 与归并的 P0 主题均已实质关闭：最终 `TASK.md` 完整；core 9 组 159 项、UI 40 项；参考实现与另一份独立正确实现全绿，基线 8 runs/56 assertions 全绿；旧 starter 15/69、exit 1；六个负向变体全部 exit 1 且失败组对应；两次空卷 159/0 且结果 JSON SHA-256 一致。

§5 的残余（基线冻结未由 verifier 强制、空卷证据链、若干明文契约负向未测、overflow 遮罩、UI 行选择器/文本绑定、并发形态等）属覆盖边界、证据卫生与低概率实现绑定，不构成退回条件；建议在后续维护版本处理。本次签署是独立 AI 上下文复核结论，不是具名人类工程师签核；未读参考/替代/变体实现源码；未启动应用或数据库，未重新运行 verifier。
