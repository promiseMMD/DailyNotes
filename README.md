# DailyNotes

DailyNotes 是基于 Moodiary 与 promiseMMD 魔改代码建立的 Android 日记、长期记录、待办、笔记与知识库、AI 助手项目，目标是实现手机端与 PC 浏览器工作台协同编辑。

**当前阶段：开发预览，尚未完成正式交付及 Android 真机验收。请勿将预览版作为重要资料的唯一存储。**

## 正式开发规范

- **现行唯一正式开发规范：[DailyNotes 开发规范 V3.134](docs/requirements/DailyNotes开发规范_V3.134.md)**（2026-12-13 北京时间生效）。
- [V3.134 正式补充 · 长期记录主题归档后，电脑已有页面只读并保留草稿](docs/requirements/V3.134-long-record-lan-archive.md)。
- 核心架构：手机唯一权威存储；PC 局域网远程编辑；WebDAV 仅由用户主动手动触发。
- [开发进度与证据台账](docs/DEVELOPMENT_PROGRESS.md)：用于跟踪实现与测试证据，不替代正式规范，也不代表全部功能已经验收。
- 历史规范：[V3.132](docs/requirements/DailyNotes开发规范_V3.132.md)、[V3.99](docs/requirements/DailyNotes开发规范_V3.99.md)、[V2.52](docs/DailyNotes开发规范_V2.52.md)、[V2.51](docs/DailyNotes开发规范_V2.51.md)。
- [历史交接索引](docs/INDEX.md)、[Agent 工程指引](AGENTS.md)、[预览版说明](docs/PREVIEW.md)仍包含旧版本或上游指引；与 V3.134 或当前工程配置冲突时不得直接沿用，需先核对。

## 分支与开发基线

截至 2026-12-13，本 README 维护于 `dailynotes` 分支。

| 分支 | 当前定位 |
| --- | --- |
| [dailynotes](https://github.com/promiseMMD/DailyNotes/tree/dailynotes) | 当前主要开发入口；基于 Moodiary 的多模块工程，已收录 V3.134 |
| [feat/appflowy-editor-preview](https://github.com/promiseMMD/DailyNotes/tree/feat/appflowy-editor-preview) | 原主要开发分支；本次 README 更新前与 dailynotes 指向同一提交 |
| [preview/r066-unsigned](https://github.com/promiseMMD/DailyNotes/tree/preview/r066-unsigned) | R066 功能及未签名 APK 预览分支，尚有未整合至 dailynotes 的代码成果 |
| [feat/bootstrap-ui-v0](https://github.com/promiseMMD/DailyNotes/tree/feat/bootstrap-ui-v0) | 早期独立 Flutter 原型与规范历史，不是当前多模块工程的等价代码基线 |
| [main](https://github.com/promiseMMD/DailyNotes/tree/main) | 仓库默认分支，仍为初始提交，不代表当前开发成果 |

接手开发前须核对目标分支、提交 SHA、正式规范及已有成果。不得将规范一致误作代码一致，也不得未经授权合并、覆盖或删除历史分支。R066 的有效成果尚需核验与整合，避免重复开发。

## 当前功能及限制

- 已有日记、待办、笔记、助手四个主要页面，以及长期记录、本地归档、目录、书签、富文本编辑器等基础实现。
- 表格及部分剪贴板能力仍处于体验或受限阶段；具体范围以开发进度台账与实际代码为准。
- 新业务模块的完整 WebDAV 同步、跨模块备份恢复、附件工作流、PC 工作台及真机验收仍未全部完成。
- 台账中的专项覆盖率并非整个产品的完成率。APK 构建成功也不等于功能、安全或真机验收通过。

## 工程与本地开发

工程入口为 `mobile/`，共享包在 `packages/`，第三方源码在 `vendor/`。源码已应用魔改补丁，无需再运行旧仓库的补丁应用脚本。

按 [`.fvmrc`](.fvmrc) 使用 Flutter 3.47.8，Dart >=3.13.0；原生依赖见 [AGENTS.md](AGENTS.md)，其中旧分支及 flavor 指引须结合当前工程核对。

```bash
fvm dart tool/task.dart setup
fvm dart tool/task.dart analyze
fvm dart tool/task.dart test --all
```

DailyNotes 使用独立 Android flavor `dailynotes`，应用包名 `io.github.promisemmd.dailynotes`。

## APK 构建与交付

- [预览构建工作流](.github/workflows/dailynotes-preview.yml)目前仍限定 `feat/appflowy-editor-preview`；尚未适配 `dailynotes` 分支的自动构建。
- [R066 构建记录](https://github.com/promiseMMD/DailyNotes/actions/runs/48816224557)对应源码提交 `ec4ec61ab583b793bddeb134faaa6be6855b3abd`，生成未签名 ARM64 预览产物，不是正式安装交付。
- 交付时须核对源码提交、应用包名、版本号、APK SHA-256 与签名证书，并记录安装、升级及真实设备验收结果。签名密钥不入库。
- 其他构建记录见 [GitHub Actions](https://github.com/promiseMMD/DailyNotes/actions)。

## 上游与许可证

- 上游介绍：[README.upstream.md](README.upstream.md)。
- 许可证：[AGPL-3.0](LICENSE)。保留上游版权与署名；分发及网络交互须遵守适用的源码提供要求。
