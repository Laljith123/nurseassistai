import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/clinical_tools.dart' show describeWhen;
import '../../models/types.dart';
import '../../providers/patient_provider.dart';

/// This patient's past conversations, newest first.
class ChatHistorySheet extends StatelessWidget {
  const ChatHistorySheet({super.key});

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const FractionallySizedBox(
      heightFactor: 0.7,
      child: ChatHistorySheet(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PatientProvider>();
    final sessions = provider.chatSessions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
          child: Row(
            children: [
              Text('Chats', style: Theme.of(context).textTheme.titleLarge),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: () async {
                  await provider.startNewChat();
                  if (context.mounted) Navigator.pop(context);
                },
                icon: const Icon(Icons.add_rounded),
                label: const Text('New chat'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: sessions.length,
            itemBuilder: (context, i) {
              final s = sessions[i];
              final active = provider.activeChatSession?.id == s.id;
              return ListTile(
                selected: active,
                leading: Icon(
                  active ? Icons.chat_bubble : Icons.chat_bubble_outline,
                ),
                title: Text(
                  s.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: s.createdAt.millisecondsSinceEpoch > 0
                    ? Text(describeWhen(s.createdAt))
                    : null,
                trailing: PopupMenuButton<String>(
                  onSelected: (v) => _action(context, s, v),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'rename', child: Text('Rename')),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
                onTap: () async {
                  await provider.selectChatSession(s);
                  if (context.mounted) Navigator.pop(context);
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _action(
    BuildContext context,
    ChatSession s,
    String action,
  ) async {
    final provider = context.read<PatientProvider>();
    if (action == 'delete') {
      await provider.deleteChatSession(s);
      return;
    }
    final controller = TextEditingController(text: s.title);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename chat'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (title != null && title.trim().isNotEmpty) {
      await provider.renameChatSession(s, title.trim());
    }
  }
}
