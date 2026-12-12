import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../../core/theme/app_tokens.dart';

/// 用户协议（内容与仓库根目录《用户协议》保持一致）。
class UserAgreementScreen extends StatelessWidget {
  const UserAgreementScreen({super.key});

  static const String _markdown = r'''
# Book 用户协议

**更新日期：2026年12月12日**

**生效日期：2026年11月1日**

---

欢迎使用 Book（以下简称“本软件”或“本服务”）。本协议由您与 Book 运营方（以下简称“我们”）共同订立。请您在使用本服务前仔细阅读并理解本协议。您开始使用本服务，即视为您已同意本协议的全部内容。

## 一、协议范围与接受

1. 本协议适用于您访问、登录和使用 Book 的全部功能与服务。
2. 本服务主要面向校园场景，可能提供学习交流、信息分享、内容管理或其他相关功能，具体以实际提供为准。
3. 如您不同意本协议任何内容，请停止使用本服务。

## 二、账号登录与使用

1. 本软件不设独立账号注册功能。您需使用【智慧湘农】账号及密码进行登录。
2. 您应妥善保管【智慧湘农】账号及密码，并对通过该账号在本软件中实施的行为承担相应责任。
3. 登录过程中，相关账号信息由【智慧湘农】平台进行验证。
4. 如账号异常、无法登录或忘记密码，请联系【智慧湘农】平台处理。
5. 我们可能根据校园场景或安全需要，对登录使用设置必要限制或进行核验。

## 三、用户行为规范

您在使用本服务时，应遵守法律法规、学校相关管理规定及公序良俗，不得利用本服务从事违法违规或不当行为，包括但不限于：

1. 发布、传播违法、侵权、虚假、骚扰、恶意或其他不当内容；
2. 干扰本服务正常运行，或实施危害网络安全的行为；
3. 未经授权收集、使用他人信息；
4. 其他违反法律法规或本协议的行为。

我们有权根据合理判断对相关内容和行为采取必要措施。

## 四、内容与知识产权

1. 您在本服务中发布或上传的内容，应由您保证拥有合法权利。
2. 本软件及其相关界面、标识、技术、文档等知识产权归我们或相关权利人所有。
3. 未经许可，您不得复制、修改、传播或用于其他商业用途。
4. 对于用户内容，我们可能在提供服务所必需的范围内进行使用、展示或处理。

## 五、隐私与数据

我们重视用户信息保护。关于个人信息的收集、使用、存储和保护等事项，适用本软件的《隐私政策》或相关说明。您通过【智慧湘农】账号登录后，我们可能按授权获取并提供服务所必需的信息。您使用本服务即表示您理解并同意相关安排。

此外，本软件会进行匿名活跃度统计：仅在应用启动时接收本地随机生成的匿名标识、应用版本号、运行平台与设备型号，用于了解服务使用情况、排查机型兼容性问题，不包含姓名、学号等个人信息，也不读取设备硬件标识。

本软件的「胖乖洗衣」功能接入第三方服务（胖乖 / 企鹅科技）：

1. 相机权限仅用于扫描洗衣机上的二维码以识别设备，不会拍摄、保存或上传其他画面，也不会在后台调用相机；
2. 扫码后我们仅向胖乖官方接口提交二维码中的设备标识，用于查询设备信息；
3. 洗衣的登录、下单与支付均在胖乖官方页面内完成，您的手机号与支付信息由胖乖按其规则处理，本软件不保存支付信息；
4. 为免重复登录，本软件会在本地保存胖乖页面的登录凭据，您可随时在「设置 → 通用设置 → 胖乖配置」中退出登录并清除。

## 六、服务变更、中断与终止

1. 我们可能根据运营需要、校园场景变化或技术调整，对服务内容进行变更、优化或暂停。
2. 我们可能因系统维护、安全原因或其他合理情形中断服务。
3. 如您违反本协议或相关规则，我们有权视情况采取限制、暂停或终止服务等措施。

## 七、免责声明

1. 本服务按现有技术和条件提供，我们会尽力保障服务稳定，但不对服务完全不中断、无错误作出保证。
2. 对于因不可抗力、第三方原因、网络故障、用户自身原因等导致的影响，我们在法律允许范围内不承担责任。
3. 用户应自行判断本服务中内容及信息的适用性，并承担相应使用风险。
4. 本服务可能包含第三方链接或服务，相关责任由第三方依法承担。

## 八、责任限制

在法律允许范围内，对于因使用或无法使用本服务产生的间接、附带或后续损失，我们不承担超出必要范围的责任。具体责任承担以适用法律规定为准。

## 九、协议修改

我们可能根据业务或规则变化对本协议进行修改。修改后的协议可通过适当方式公布。您继续使用本服务，即视为接受修改后的协议。

## 十、未成年人使用

如您为未成年人，应在监护人指导下阅读并决定是否使用本服务。监护人应关注未成年人的使用情况。

## 十一、其他

1. 本协议未尽事宜，以相关法律法规及我们发布的其他规则为准。
2. 如本协议任何条款被认定无效，不影响其他条款的效力。
3. 本协议的订立、履行与解释适用中华人民共和国法律。争议应优先友好协商解决；协商不成的，按法律规定处理。
4. 本协议标题仅为方便阅读，不影响条款含义。

## 十二、联系我们

如您对本协议或本服务有疑问，可通过以下方式联系我们：

- 设置-帮助与反馈
- 邮箱：cmail@fmcoral.com
''';

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return Scaffold(
      appBar: AppBar(title: const Text('用户协议')),
      body: Markdown(
        data: _markdown,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xl,
          vertical: AppSpacing.lg,
        ),
        styleSheet: MarkdownStyleSheet(
          h1: AppText.pageTitle.copyWith(color: c.text),
          h1Padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          // 章节标题上方留足空白，长文里层级更清楚。
          h2: AppText.sectionTitle.copyWith(color: c.text),
          h2Padding: const EdgeInsets.only(
            top: AppSpacing.xxl,
            bottom: AppSpacing.sm,
          ),
          p: _bodyStyle(c),
          pPadding: const EdgeInsets.only(bottom: AppSpacing.xs),
          strong: _bodyStyle(c).copyWith(fontWeight: FontWeight.w600),
          // 编号与正文左对齐，缩进统一。
          listIndent: 18,
          listBullet: _bodyStyle(c),
          listBulletPadding: const EdgeInsets.only(right: AppSpacing.sm),
          blockSpacing: AppSpacing.md,
          horizontalRuleDecoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.border)),
          ),
        ),
      ),
    );
  }

  static TextStyle _bodyStyle(AppSemanticColors c) {
    return AppText.bodyDense.copyWith(
      color: c.text,
      fontSize: 15,
      height: 1.75,
    );
  }
}
