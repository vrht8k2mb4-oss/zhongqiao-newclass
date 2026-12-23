import 'package:material_ui/material_ui.dart';

import '../../core/ui/app_ui.dart';

/// 作者入口标题与作者描述。设置页、全局搜索与关于页共用同一份文案。
const aboutAuthorTitle = '关于 NewClass 作者';
const aboutAuthorDescription = '作者Feinex（基于adnogpu的开源修改）';

/// 上游 NewClass 项目的 MIT 许可全文，与仓库根目录 LICENSE 保持一致。
///
/// Flutter 的许可页只会自动收集依赖包的许可，不会读取仓库根目录的 LICENSE，
/// 所以上游署名与许可全文需要在这里显式保留。
const upstreamLicense = '''MIT License

Copyright (c) 2026 adnogpu

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
''';

const _licenseLegalese =
    '$aboutAuthorDescription\n\n'
    'NewClass 中侨版基于 adnogpu 的开源项目 NewClass 修改，遵循 MIT License，'
    '保留上游版权与许可声明。\n\n'
    '$upstreamLicense';

const _thirdPartyNotice =
    '本地验证码识别使用 ddddocr 模型（MIT License）与 ONNX Runtime（MIT License）。\n'
    'Flutter 框架与 Pub 依赖的许可可在「查看开源许可」页中查看。';

/// 关于页只保留「关于 NewClass 作者」一个入口，作者详情、上游署名与
/// 开源许可都放在次级页面中。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('关于 NewClass')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    contentPadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                    leading: IconBadge(
                      icon: Icons.person_outline_rounded,
                      size: 42,
                      radius: 13,
                      color: scheme.primary,
                      background: scheme.primary.withValues(alpha: 0.1),
                    ),
                    title: Text(
                      aboutAuthorTitle,
                      style: theme.textTheme.titleMedium,
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        aboutAuthorDescription,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: scheme.outline,
                    ),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const AboutAuthorPage(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 作者与开源许可次级页：保留上游 NewClass 的 MIT 署名，并可进入
/// Flutter 许可页查看依赖包许可。
class AboutAuthorPage extends StatelessWidget {
  const AboutAuthorPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text(aboutAuthorTitle)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  color: scheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
                    child: Row(
                      children: [
                        IconBadge(
                          icon: Icons.pets_rounded,
                          size: 58,
                          radius: 18,
                          color: scheme.primary,
                          background: scheme.surfaceContainerLowest,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'NewClass',
                                style: theme.textTheme.titleLarge?.copyWith(
                                  color: scheme.onPrimaryContainer,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                aboutAuthorDescription,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                const SectionLabel(text: '作者与来源'),
                const SizedBox(height: 10),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 17),
                    child: Text(
                      'NewClass 中侨版由 Feinex 基于 adnogpu 的开源项目 NewClass 修改。'
                      '感谢上游作者 adnogpu 的开源工作。本应用遵循 MIT License，'
                      '并保留上游版权与许可声明。',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.55,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                const SectionLabel(text: '开源许可与版权声明'),
                const SizedBox(height: 10),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          upstreamLicense,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: () => showLicensePage(
                              context: context,
                              applicationName: 'NewClass',
                              applicationLegalese: _licenseLegalese,
                            ),
                            icon: const Icon(Icons.article_outlined, size: 18),
                            label: const Text('查看开源许可'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                const SectionLabel(text: '第三方组件'),
                const SizedBox(height: 10),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 17),
                    child: Text(
                      _thirdPartyNotice,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.55,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
