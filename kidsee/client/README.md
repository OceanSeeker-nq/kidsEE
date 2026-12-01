# Sprout Family · 客户端

小芽成长家庭版的 Flutter 应用。**单机运行，无后端。**

项目总览、目录说明、文档索引见仓库根目录的 [README](../../README.md)。

## 常用命令

```bash
flutter pub get
flutter run
flutter analyze
flutter test
flutter build apk --release
```

## 代码结构速览

```
lib/
├─ local/        本地数据层（SQLite）
│  ├─ schema.dart / schema_v2.dart   建表 + 迁移
│  ├─ local_db.dart                  开关库
│  ├─ local_app.dart                 聚合入口（挂所有 Repo）
│  ├─ repo_*.dart                    各业务模块数据访问
│  ├─ manifest.dart / resource_*.dart 资源导入与校验
│  └─ local_time.dart                逻辑日（04:00 切换）
├─ screens/      页面
├─ better_player_adapter.dart   播放器统一封装（better_player 初始化 / 状态读取）
├─ models.dart   数据模型
├─ widgets.dart  公共组件
└─ theme.dart    主题
```

新增数据模块请按 [CONTRIBUTING](../../CONTRIBUTING.md) 的清单操作。
