import 'package:flutter/material.dart';

import '../../app.dart';
import '../../l10n/l10n.dart';

/// Before anything goes to the AI service for the first time: says what is sent
/// and where, and goes ahead only once the user agrees. Asked once; Apple wants
/// this permission before personal data reaches a third-party AI.
Future<bool> ensureAiConsent(BuildContext context) async {
  if (App.settings.aiConsented) return true;
  final host = Uri.tryParse(App.ai.baseUrlFor(App.ai.format))?.host ?? '';
  final agreed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(Icons.auto_awesome, color: Theme.of(context).colorScheme.primary),
      title: Text(tr('使用 AI 功能前')),
      scrollable: true,
      content: Text(
        tr(
          '摘要、问答、翻译、回复建议和 AI 填充样式，会把相关的聊天内容（消息文字和发送者的名字）发给你在「CCGram 特性 → AI」里填写的服务{v}，由它生成结果。\n\n这些内容按该服务的隐私政策处理；CCGram 自己不保存，也不发给别处。私密聊天里不提供 AI 功能。你随时可以在「CCGram 特性 → AI」里把 AI 功能关掉。',
          {'v': host.isEmpty ? '' : '（$host）'},
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('不同意'))),
        TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('同意并继续'))),
      ],
    ),
  );
  if (agreed != true) return false;
  App.settings.aiConsented = true;
  return true;
}
