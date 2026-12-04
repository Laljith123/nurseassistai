import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../../providers/patient_provider.dart';

/// The message box. Big targets, mic right next to send, and a stop button
/// while the assistant is answering.
class Composer extends StatefulWidget {
  const Composer({super.key});

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _speech = stt.SpeechToText();
  bool _listening = false;
  bool _speechReady = false;
  String _beforeDictation = '';

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
    // Rebuild to show or hide the "hide keyboard" button.
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _speech.stop();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    if (_listening) await _toggleMic();
    _controller.clear();
    if (!mounted) return;
    await context.read<PatientProvider>().sendMessage(text);
  }

  Future<void> _toggleMic() async {
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
      return;
    }
    final permission = await Permission.microphone.request();
    if (!permission.isGranted) {
      _snack('Microphone permission is needed for voice notes.');
      return;
    }
    _speechReady =
        _speechReady ||
        await _speech.initialize(
          onStatus: (s) {
            if ((s == 'done' || s == 'notListening') && mounted) {
              setState(() => _listening = false);
            }
          },
          onError: (e) {
            debugPrint('Speech error: ${e.errorMsg}');
            if (mounted) setState(() => _listening = false);
            // Offline dictation needs the phone's speech pack. We never fall
            // back to cloud recognition, so tell the nurse how to get it.
            if (e.errorMsg.contains('language') ||
                e.errorMsg.contains('server')) {
              _snack(
                'Offline voice needs your phone\'s speech language pack. '
                'Android: Settings → Speech → Offline speech recognition. '
                'iPhone: Settings → Keyboard → Dictation languages.',
              );
            }
          },
        );
    if (!_speechReady) {
      _snack('Voice input is not available on this phone.');
      return;
    }
    _beforeDictation = _controller.text.trim();
    setState(() => _listening = true);
    await _speech.listen(
      onResult: (r) {
        final joined = [
          _beforeDictation,
          r.recognizedWords,
        ].where((s) => s.isNotEmpty).join(' ');
        _controller.value = TextEditingValue(
          text: joined,
          selection: TextSelection.collapsed(offset: joined.length),
        );
      },
      listenOptions: stt.SpeechListenOptions(
        // Ask the phone to recognise speech on the device, so dictation keeps
        // working with no signal and nothing is sent to a speech server.
        onDevice: true,
        partialResults: true,
        listenMode: stt.ListenMode.dictation,
      ),
      pauseFor: const Duration(seconds: 4),
      listenFor: const Duration(minutes: 2),
    );
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PatientProvider>();
    final scheme = Theme.of(context).colorScheme;
    final hasText = _controller.text.trim().isNotEmpty;
    final responding = provider.isResponding;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                focusNode: _focus,
                minLines: 1,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.newline,
                onTapOutside: (_) => _focus.unfocus(),
                decoration: InputDecoration(
                  hintText: _listening
                      ? 'Listening… speak now'
                      : 'Message NurseAssist',
                  suffixIcon: IconButton(
                    tooltip: _listening ? 'Stop dictation' : 'Dictate',
                    onPressed: _toggleMic,
                    icon: Icon(
                      _listening
                          ? Icons.stop_circle_outlined
                          : Icons.mic_none_rounded,
                      color: _listening ? scheme.error : null,
                    ),
                  ),
                ),
              ),
            ),
            // The iPhone keyboard has no close key for a multi-line field,
            // so give the nurse an obvious way to put it away.
            if (_focus.hasFocus && !hasText) ...[
              const SizedBox(width: 4),
              SizedBox(
                width: 48,
                height: 48,
                child: IconButton(
                  tooltip: 'Hide keyboard',
                  onPressed: _focus.unfocus,
                  icon: const Icon(Icons.keyboard_hide_rounded),
                ),
              ),
            ],
            const SizedBox(width: 8),
            SizedBox(
              width: 48,
              height: 48,
              child: responding
                  ? IconButton.filledTonal(
                      tooltip: 'Stop',
                      onPressed: provider.cancelResponding,
                      icon: const Icon(Icons.stop_rounded),
                    )
                  : IconButton.filled(
                      tooltip: 'Send',
                      onPressed: hasText ? _send : null,
                      icon: const Icon(Icons.arrow_upward_rounded),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
