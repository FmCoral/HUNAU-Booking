/// 胖乖洗衣模块的唯一对外出口。
///
/// 宿主页面只从这里取 `LaundryServiceCard` 与配置页；接口、页面、历史
/// 存档都在模块内部，改动不会波及其他功能。排查时看 `services/` 里的
/// `[laundry]` 日志即可知道卡在哪一步。
library;

export 'screens/laundry_config_screen.dart';
export 'widgets/laundry_service_card.dart';
