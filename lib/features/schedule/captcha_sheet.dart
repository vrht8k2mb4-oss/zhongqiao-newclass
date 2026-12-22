import 'package:material_ui/material_ui.dart';

import '../../data/captcha_ocr.dart';
import '../../data/schedule_api.dart';

/// Shows the Zhongqiao (Zhengfang) image captcha. The answer is the text shown
/// in the picture (letters and digits), not a maths expression.
Future<String?> showCaptchaSheet(
  BuildContext context,
  CaptchaChallenge challenge, {
  String? notice,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CaptchaSheet(challenge: challenge, notice: notice),
  );
}

class _CaptchaSheet extends StatefulWidget {
  const _CaptchaSheet({required this.challenge, this.notice});

  final CaptchaChallenge challenge;
  final String? notice;

  @override
  State<_CaptchaSheet> createState() => _CaptchaSheetState();
}

class _CaptchaSheetState extends State<_CaptchaSheet> {
  final _controller = TextEditingController();
  String? _error;
  bool _expanded = false;

  Future<void> _preview() async {
    FocusScope.of(context).unfocus();
    if (_expanded) {
      setState(() => _expanded = false);
      return;
    }
    final shown = await CaptchaOcr.showPreview(widget.challenge.imageBytes);
    if (!shown && mounted) setState(() => _expanded = true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) {
      setState(() => _error = '请输入图中字符');
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          22,
          0,
          22,
          MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '验证码',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                const CloseButton(),
              ],
            ),
            if (widget.notice != null)
              Text(widget.notice!, style: TextStyle(color: scheme.error)),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Image.memory(
                      widget.challenge.imageBytes,
                      width: _expanded ? 320 : 140,
                      height: _expanded ? 128 : 52,
                      fit: BoxFit.contain,
                      semanticLabel: '验证码图片',
                      errorBuilder: (_, _, _) => const Text('图片无法显示，请关闭后重试'),
                    ),
                  ),
                ),
                SizedBox(
                  width: 156,
                  child: TextField(
                    controller: _controller,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.none,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: '验证码',
                      hintText: '请输入图中字符',
                      errorText: _error,
                    ),
                  ),
                ),
              ],
            ),
            if (CaptchaOcr.supportsPreview)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _preview,
                  icon: Icon(_expanded ? Icons.zoom_out : Icons.zoom_in),
                  label: Text(_expanded ? '缩小验证码' : '放大验证码'),
                ),
              ),
            const SizedBox(height: 22),
            FilledButton(onPressed: _submit, child: const Text('同步')),
          ],
        ),
      ),
    );
  }
}
