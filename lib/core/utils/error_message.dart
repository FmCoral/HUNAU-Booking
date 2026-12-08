import 'package:chilleast_core/chilleast_core.dart';

/// 把异常转成可以直接展示给用户的文案。
///
/// 校园能力统一抛 [CampusException]，其 `message` 本来就是给人看的；
/// 其余异常退回 `toString()`，并去掉冗余的 `Exception: ` 前缀。
String errorMessage(Object error) {
  if (error is CampusException) return error.message;
  return error.toString().replaceFirst('Exception: ', '');
}
