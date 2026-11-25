# 贡献指南

## 开发环境

| 依赖 | 版本 |
| --- | --- |
| Flutter | 3.38+ |
| Dart | 3.10+ |
| JDK | 17+（Android 构建） |

```bash
cd ukids_family/client
flutter pub get
flutter run
```

## 提交前必做

```bash
cd ukids_family/client
flutter analyze     # 必须 0 error / 0 warning
flutter test        # 必须全绿
```

**不要提交** `build/`、`.dart_tool/`、`archive/` 下的任何文件 —— `.gitignore` 已覆盖，
但请注意别用 `git add -f` 强加。

## 分支

| 分支 | 用途 |
| --- | --- |
| `main` | 稳定分支 |
| `feat/<简述>` | 新功能 |
| `fix/<简述>` | 修 bug |
| `chore/<简述>` | 构建 / 依赖 / 文档 |

## Commit 规范

采用 [Conventional Commits](https://www.conventionalcommits.org/)：

```
<type>(<scope>): <subject>

[optional body]
```

| type | 用途 |
| --- | --- |
| `feat` | 新功能 |
| `fix` | 修 bug |
| `refactor` | 重构（不改行为） |
| `perf` | 性能优化 |
| `docs` | 文档 |
| `test` | 测试 |
| `chore` | 构建 / 依赖 / 杂项 |
| `style` | 格式（不改逻辑） |

示例：

```
feat(local): 支持 .ukids 离线资源包导入
fix(import): 修正 Windows 打包路径反斜杠导致的播放失败
docs: 更新资源导入规范
```

## 代码风格

- Dart 用 `flutter_lints` 默认规则（见 `analysis_options.yaml`）
- 注释用中文，解释 **为什么** 而不是 **做了什么**
- 数据层改动遵循既有模式：`lib/local/repo_*.dart` 一个模块一个文件，
  方法返回 `Map<String, dynamic>`，键名与页面消费的模型对齐

## 数据库改动

修改 schema 时必须：

1. `lib/local/schema.dart` 里的 `kSchemaVersion` +1
2. 在 `kMigrations` 里加该版本的迁移语句（增量 `CREATE` / `ALTER`）
3. **不要**直接改已有表结构而不加迁移 —— 用户设备上的旧库会升级失败

## 新增数据模块的清单

1. `lib/local/repo_xxx.dart` —— 数据访问
2. 在 `LocalApp` 里挂上该 Repo
3. `test/local/repo_xxx_test.dart` —— 单元测试（用内存 SQLite）
4. 页面接入

## 资源格式改动

`docs/资源导入规范.md` 是用户可见的文档。改 manifest 字段或包结构时，
**必须同步更新它**，否则用户打出来的包会导不进去。
