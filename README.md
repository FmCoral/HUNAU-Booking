# Book

> 湖南农业大学校园工具。用「智慧湘农」账号登录，课表、校园卡、宿舍电费与热水、软件公告集中在一处。

当前版本：**1.4.2**（build 41，arm64 `versionCode 41002`）

- 下载：<https://apk.book.hunau.fmcoral.com/latest/app-release.apk>
- 官网：<https://book.hunau.fmcoral.com>
- 问题反馈：应用内「我的 → 帮助与反馈」，或邮件 <cmail@fmcoral.com>

## 界面预览

| 登录                              | 课表                                  | 我                                |
| ------------------------------- | ----------------------------------- | -------------------------------- |
| ![登录](docs/images/01-login.png) | ![课表](docs/images/02-timetable.png) | ![我](docs/images/03-profile.png) |

| 校园卡                                    | 宿舍用水                              | 账号                                |
| -------------------------------------- | --------------------------------- | --------------------------------- |
| ![校园卡](docs/images/04-campus-card.png) | ![宿舍用水](docs/images/05-water.png) | ![账号](docs/images/06-account.png) |

| 通用设置                                 | 应用通知                                     |
| ------------------------------------ | ---------------------------------------- |
| ![通用设置](docs/images/07-settings.png) | ![应用通知](docs/images/08-notification.png) |

***

## 一、使用说明

### 1. 安装与登录

从上面的下载地址获取 APK 直接安装（仅提供 arm64 版本）。首次打开需要登录：

1. 输入「智慧湘农」的学号与密码；
2. 勾选用户协议后才能点登录；
3. 登录过程由统一认证页承载，成功后 Cookie 会保存在本地，之后启动自动静默登录。

登录态失效时会自动重新授权，不需要手动退出重登。

### 2. 课表

登录后自动同步本学期课表，也可以随时在课表页手动刷新。

- 周视图展示，左右滑动切换周，顶部显示当前周次与月份；
- 星期表头与时间轴固定，上下滚动课程时不会跟着移动；
- 点击课程可查看时间、地点、教师，并可单独改颜色；
- 同步是原子的：失败会回滚到同步前的课表，不会把本地课表清空。

同步失败多半是教务系统本身进不去，可以先确认「智慧湘农 → 教务系统」能否正常打开。

### 3. 校园卡

「我」页顶部是校园卡卡片，显示姓名、卡号与余额，点击进入详情页。

- **余额**：进入页面即刷新，失败时保留上次结果并提示重试；
- **付款码**：默认被遮挡，点「点击显示」才出码；服务端 60 秒换一次码，页面到期自动静默换新；
- **支付结果**：出示付款码后会自动轮询，支付成功会弹窗显示金额、商户与时间；
- **充值**：可选 10 / 20 / 50 元或自定义金额（1–1000 元，支持两位小数），支持微信与支付宝，支付返回后自动刷新余额。

### 4. 宿舍电费

先在「通用设置 → 宿舍配置」里选择校区 → 楼栋 → 房间，最多可保存两个宿舍。

配置好后，「我」页会分别显示两个宿舍的电费余额；点进充值页可在两个宿舍之间切换，可选 10 / 20 / 50 / 100 元或自定义整数金额（1–1000 元），使用校园卡支付。

换宿舍后旧余额缓存会一并清除，不会显示上一个房间的数字。

### 5. 宿舍用水

在「我 → 宿舍用水」输入水表右侧的 6 位设备号即可开阀，用完点结束用水，过程中会实时计时。

- 开阀失败会区分「设备正在使用」与「设备离线」，直接在屏幕中央提示；
- 历史设备号可一键填入，不必每次手输；
- 用水记录支持分页浏览，并会本地缓存一份。

受学校接口限制，用水记录**只返回当月数据**，无法查询更早月份。

### 6. 公告与通知

- **软件公告**：启动时拉取公告，取最新一条弹窗展示。同一条公告每天最多弹一次，可以勾选「不再提示」。公告支持按版本定向，只推给指定版本范围的用户；完整列表在「我 → 账号 → 公告」。
- **应用通知**：「通用设置 → 应用通知」里可分别开关上课提醒与余额提醒，两个开关默认都是关闭的。
  - 上课提醒：按课表在上课前提醒；
  - 余额提醒：仅在余额低于 5 元时触发，每 8 小时最多一次。

### 7. 检查更新

「通用设置 → 检查更新」会读取线上 `version.json`。有新版本时弹窗展示版本号与更新内容，可以选「以后再说」或直接查看并下载 APK；下载完成后跳转系统安装界面，遇到安装权限被拦截会引导去授权。

### 8. 胖乖洗衣

入口在「我 → 服务 → 胖乖洗衣」。洗衣、烘干与吹风由胖乖（企鹅科技）提供：

- 未登录时点卡片直接进官方登录页，登录成功后再进扫码页；
- 扫过一次的设备会记进「我的洗衣机」列表，之后点卡片直接进列表，点设备即可下单，不用再扫码；长按设备可移除，右上角随时补扫；
- 扫码只用于识别设备，选时长、下单与支付都在官方页面（付款在支付宝小程序）内完成，App 不接触支付信息；
- 登录态存在官方页面里，可在「设置 → 通用设置 → 胖乖配置」查看手机号（已脱敏）或退出登录。

调试用：扫码页**长按标题「胖乖洗衣」**可以手动输入设备码（`NQT=...` 或整串链接），界面上不放按钮。

排查：模块对外只暴露 [lib/features/laundry/laundry.dart](lib/features/laundry/laundry.dart) 里的卡片与配置页，内部按 `screens/`、`services/`、`widgets/` 分层；每次请求、登录态判定、历史读写都会打 `[laundry]` 前缀日志，`adb logcat -s flutter:I | grep laundry` 就能看到完整链路（含 `goods/scan/v2` 的业务码与耗时）。

### 9. 常见问题

| 现象           | 处理方式                                       |
| ------------ | ------------------------------------------ |
| 登录失败或一直转圈    | 先确认手机网络正常、学号密码能在「智慧湘农」正常登录；校园网异常时可切换移动数据重试 |
| 课表一直同步失败     | 确认「智慧湘农 → 教务系统」能正常进入；教务侧维护时只能等待            |
| 校园卡余额刷新失败    | 多为会话失效，应用会自动重新授权；仍失败可退出登录后重新登录             |
| 更新后装不上       | 部分定制系统（如 MIUI）会拦截安装，按提示到系统设置里允许「安装未知应用」    |
| 用水记录看不到更早的记录 | 接口只提供当月数据，不是应用限制                           |

***

## 二、技术说明

### 1. 技术栈

| 项目      | 说明                                                    |
| ------- | ----------------------------------------------------- |
| 框架      | Flutter（Android，arm64 为主）                             |
| 语言      | Dart，`sdk: ^3.12.0`；CI 使用 Flutter 3.47.7（Dart 3.13.5） |
| 包名      | `com.fmcoral.booking`                                 |
| 校园协议    | `chilleast_core`（git 依赖，固定到提交 `3c1eb9e`）              |
| 网络      | `dio`，负责 Web BFF、公告、热水等请求                             |
| WebView | `flutter_inappwebview`，仅用于登录与支付承载                     |
| 存储      | `shared_preferences`                                  |
| 拉起      | `url_launcher`（微信支付 Deep Link、外部链接）                   |
| 图标      | `tool/generate_icons.py` 生成，产物在 `assets/branding/`    |

### 2. 认证与协议层

登录、Cookie、课表、校园卡、电费、支付签名全部由 `chilleast_core` 承担，仓库只保留界面与业务组织代码。这是为了把易变的逆向协议收敛到独立的库里，学校侧接口一变只需要更新依赖，不用改应用。

依赖**固定到具体提交**而不是 `dev` 分支：

```yaml
chilleast_core:
  git:
    url: https://github.com/SoilZhu/chilleast_core.git
    ref: 3c1eb9ee2ef9016981e90e891cb54a8e08843001
```

升级依赖时改 `ref` 后重新 `flutter pub get`，并把 `pubspec.lock` 一起提交——CI 使用 `--enforce-lockfile`，lock 与依赖不一致会直接拒绝构建。

### 3. 状态管理

不引入 Riverpod / Bloc，使用 `ChangeNotifier` + `AuthScope`（`InheritedNotifier`）这一层最薄的原生方案：

- `lib/core/auth_controller.dart` 维护登录态、账号信息与缓存清理；
- 页面通过 `AuthScope.of(context)` 订阅，登录或登出时统一清理余额、宿舍、课表缓存；
- 账号切换后旧请求结果作废（`electricityRevision` 等版本号递增），避免串号显示。
- 课表同步有单飞互斥（`_syncInProgress`），重复触发会复用同一个 Future。

### 4. 数据与缓存

| 数据        | 位置                   | 说明                  |
| --------- | -------------------- | ------------------- |
| 登录 Cookie | `shared_preferences` | 支持静默登录，登出时清除        |
| 课表        | `shared_preferences` | 同步前备份为 `.bak`，失败回滚  |
| 校园卡余额     | 内存 + 本地缓存            | 首帧先显示缓存，再后台刷新       |
| 宿舍配置与余额   | `shared_preferences` | 两个宿舍独立存档，换房间清余额     |
| 用水记录      | 本地缓存                 | 分页展示，减少重复请求         |
| 公告已读      | `shared_preferences` | 记录最近展示日期与「不再提示」的 ID |

### 5. 设计规范

- 语义化 token 集中在 `lib/core/theme/app_tokens.dart`，色值、间距、圆角、字号不许在页面里硬编码；
- 所有按钮统一使用品牌浅绿 `#16A34A`（与底栏选中态一致），深绿 `#166534` 只用于文字强调；
- 液态玻璃组件在 `lib/core/glass/`，统一从 `glass.dart` 导出，同屏不超过 3 层，且禁止嵌套 `BackdropFilter`；
- 系统导航栏通过 `edgeToEdge` + `AnnotatedRegion` 指定为页面底色，并关闭系统对比度强制，避免部分 ROM 出现底部黑边；
- 用户可见的错误提示统一走 `lib/core/utils/error_message.dart`，取业务异常的 `message`，不把 `Exception:` 前缀直接展示给用户。

### 6. 项目结构

```
HUNAU-Booking/
├── index.html                      官网单页（由仓库直接托管）
├── android/                        Android 工程
├── assets/branding/                应用图标
├── docs/
│   ├── announcements.md            软件公告 JSON 规则
│   ├── announcements.json          公告数据（上传到 R2 的内容）
│   ├── announcements.test.json     公告测试数据
│   ├── CHANGELOG.md                更新日志
│   ├── 液态玻璃踩坑记录.md          玻璃组件实现经验
│   ├── images/                     README 界面预览截图
│   ├── release-notes/              各版本更新说明（CI 与应用内更新共用）
│   └── 发布与更新.md
├── lib/
│   ├── core/                       constants / services / theme / utils / glass / widgets
│   └── features/
│       ├── auth/                   登录与登录态
│       ├── shell/                  底部导航壳
│       ├── timetable/              课表（模型、解析、服务、周视图）
│       ├── profile/                我（账号、校园卡、宿舍电费、设置、关于、反馈）
│       ├── laundry/                胖乖洗衣（screens / services / widgets，对外只暴露 laundry.dart）
│       └── notice/                 软件公告
├── tool/generate_icons.py
└── pubspec.yaml
```

### 7. 构建与发布

发布由 `.github/workflows/release.yml` 完成，推送 `vX.Y.Z` 形式的 tag 自动触发：

1. 修改 `pubspec.yaml` 的 `version`（版本号 + build，如 `1.3.4+38`）；
2. 新增 `docs/release-notes/<版本>.txt`，并同步 `docs/CHANGELOG.md`；
3. 提交后打 tag `vX.Y.Z` 并推送：`git push origin main vX.Y.Z`；
4. CI 构建 arm64 APK，上传 Cloudflare R2，并生成 `version.json`。

`docs/release-notes/<版本>.txt` 同时是**应用内更新弹窗的文案来源**，缺失时会回退到提交正文，务必一并写好。

| 线上资源   | 地址                                                             |
| ------ | -------------------------------------------------------------- |
| 版本信息   | `https://apk.book.hunau.fmcoral.com/latest/version.json`       |
| APK 下载 | `https://apk.book.hunau.fmcoral.com/latest/app-release.apk`    |
| 软件公告   | `https://apk.book.hunau.fmcoral.com/latest/announcements.json` |
| 反馈接口   | `https://feedback.hunau.fmcoral.com/api/v1/feedback`           |

详细流程见 [发布与更新](docs/发布与更新.md)。

### 8. 文档索引

| 文档                                               | 说明                                |
| ------------------------------------------------ | --------------------------------- |
| [更新日志](docs/CHANGELOG.md)                        | 各版本变更                             |
| [公告规则](docs/announcements.md)                    | 公告 JSON 字段、版本定向与上传位置              |
| [发布与更新](docs/发布与更新.md)                           | R2、`version.json`、CI 流程           |
| [液态玻璃踩坑记录](docs/液态玻璃踩坑记录.md)                     | 玻璃组件实现中遇到的问题与结论                   |
| [技能与参考库](docs/skills/README.md)                  | 外部 Skill 备份，如液态玻璃（Compose）实现参考    |
| [液态玻璃 Skill](.trae/skills/liquid-glass/SKILL.md) | 项目内液态玻璃组件用法，实现在 `lib/core/glass/` |

***

## 致谢

- [@SoilZhu](https://github.com/SoilZhu)：提交 [PR #1](https://github.com/FmCoral/HUNAU-Booking/pull/1)，引入并维护 [chilleast\_core](https://github.com/SoilZhu/chilleast_core)，把登录、校园卡、电费与课表接口从仓库里抽出去。本文档「技术说明」中认证与协议层的设计即来自这次改动。
