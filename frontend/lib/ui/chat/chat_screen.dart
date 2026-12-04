import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:provider/provider.dart';

import '../../models/types.dart';
import '../../providers/patient_provider.dart';
import '../../widgets/ai_status_banner.dart';
import 'composer.dart';
import 'pending_card.dart';

/// The main chat. Built like ChatGPT/Claude: a quiet column of messages,
/// the assistant's text on the page (no bubble), the nurse's in a soft
/// bubble, and one input at the bottom that also takes voice.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _scroll = ScrollController();
  int _lastCount = 0;
  String _lastStream = '';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PatientProvider>();
    final messages = provider.messages;
    if (messages.length != _lastCount ||
        provider.streamingReply != _lastStream) {
      _lastCount = messages.length;
      _lastStream = provider.streamingReply;
      _scrollToEnd();
    }

    return Column(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: AiStatusBanner(),
        ),
        Expanded(
          child: messages.isEmpty && !provider.isResponding
              ? _EmptyState(onPick: provider.sendMessage)
              : ListView.builder(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  itemCount: messages.length + (provider.isResponding ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i == messages.length) {
                      return _AssistantMessage(
                        text: provider.streamingReply,
                        thinking: provider.streamingReply.isEmpty,
                      );
                    }
                    final m = messages[i];
                    return m.role == 'user'
                        ? _UserMessage(message: m)
                        : _AssistantMessage(text: m.content, message: m);
                  },
                ),
        ),
        const PendingEntriesCard(),
        const Composer(),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onPick});
  final Future<void> Function(String) onPick;

  static const _suggestions = [
    (Icons.monitor_heart_outlined, 'BP 128/82, HR 74, temp 36.9, sats 97%'),
    (Icons.medication_outlined, 'Gave paracetamol 1 g PO for pain 6/10'),
    (Icons.notes_rounded, 'Patient mobilised to chair, tolerated well'),
    (Icons.summarize_outlined, 'Give me a handover summary'),
    (Icons.search_rounded, 'Any pain or falls in the last 3 days?'),
  ];

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PatientProvider>();
    final theme = Theme.of(context);
    final name = provider.selectedPatient?.firstName.isNotEmpty == true
        ? provider.selectedPatient!.firstName
        : provider.selectedPatient?.name ?? 'your patient';
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 12),
      children: [
        Icon(
          Icons.health_and_safety_outlined,
          size: 40,
          color: theme.colorScheme.primary,
        ),
        const SizedBox(height: 12),
        Text(
          _greeting(),
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Tell me what you did or saw for $name: type it or tap the mic. '
          'I\'ll chart it after you confirm. Everything stays on this phone.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 24),
        for (final (icon, text) in _suggestions)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
              ),
              onPressed: () => onPick(text),
              child: Row(
                children: [
                  Icon(icon, size: 18),
                  const SizedBox(width: 10),
                  Expanded(child: Text(text)),
                ],
              ),
            ),
          ),
      ],
    );
  }

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 5 || h >= 21) return 'Night shift? I\'ve got you.';
    if (h < 12) return 'Good morning.';
    if (h < 17) return 'Good afternoon.';
    return 'Good evening.';
  }
}

class _UserMessage extends StatelessWidget {
  const _UserMessage({required this.message});
  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerRight,
      child: GestureDetector(
        onLongPress: () => _messageActions(context, message),
        child: Container(
          margin: const EdgeInsets.only(top: 10, bottom: 6, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(
              18,
            ).copyWith(bottomRight: const Radius.circular(6)),
          ),
          child: SelectableText(
            message.content,
            style: TextStyle(
              color: scheme.onPrimaryContainer,
              fontSize: 15.5,
              height: 1.35,
            ),
          ),
        ),
      ),
    );
  }
}

class _AssistantMessage extends StatelessWidget {
  const _AssistantMessage({
    required this.text,
    this.message,
    this.thinking = false,
  });
  final String text;
  final ChatMessage? message;
  final bool thinking;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final data = message?.data;
    final saved = data?['saved'] == true;
    final offline = data?['offline'] == true;
    return GestureDetector(
      onLongPress: message == null
          ? null
          : () => _messageActions(context, message!),
      child: Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8, right: 24),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: saved
                  ? Colors.green.withValues(alpha: 0.15)
                  : scheme.primaryContainer,
              child: Icon(
                saved ? Icons.check_rounded : Icons.auto_awesome,
                size: 15,
                color: saved ? Colors.green.shade700 : scheme.primary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: thinking
                  ? const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: _TypingDots(),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MarkdownBody(
                          data: text,
                          selectable: true,
                          styleSheet: MarkdownStyleSheet.fromTheme(theme)
                              .copyWith(
                                p: theme.textTheme.bodyLarge?.copyWith(
                                  fontSize: 15.5,
                                  height: 1.4,
                                ),
                              ),
                        ),
                        if (offline)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Answered by the simple offline parser',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _messageActions(BuildContext context, ChatMessage message) async {
  final provider = context.read<PatientProvider>();
  final action = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.copy_rounded),
            title: const Text('Copy'),
            onTap: () => Navigator.pop(ctx, 'copy'),
          ),
          if (message.role == 'user')
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit text'),
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Delete from chat'),
            subtitle: const Text('Charted records are not affected'),
            onTap: () => Navigator.pop(ctx, 'delete'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted) return;
  switch (action) {
    case 'copy':
      await Clipboard.setData(ClipboardData(text: message.content));
    case 'delete':
      await provider.deleteMessage(message);
    case 'edit':
      final controller = TextEditingController(text: message.content);
      final text = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Edit message'),
          content: TextField(
            controller: controller,
            maxLines: 5,
            autofocus: true,
          ),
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
      if (text != null && text.trim().isNotEmpty) {
        await provider.updateMessageText(message, text.trim());
      }
  }
}

class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (i) {
          final t = ((_c.value * 3) - i).clamp(0.0, 1.0);
          final opacity = 0.3 + 0.7 * (t < 0.5 ? t * 2 : (1 - t) * 2);
          return Container(
            margin: const EdgeInsets.only(right: 5),
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: color.withValues(alpha: opacity),
              shape: BoxShape.circle,
            ),
          );
        }),
      ),
    );
  }
}
