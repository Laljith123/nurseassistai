import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';

/// The three on-device brains a nurse can pick from. Every option runs fully
/// offline once downloaded; they differ only in size, speed and smarts.
enum AiModelTier { lite, standard, pro }

class AiModelOption {
  const AiModelOption({
    required this.tier,
    required this.name,
    required this.tagline,
    required this.description,
    required this.minRamGb,
    required this.variant,
    required this.contextTokens,
  });

  final AiModelTier tier;

  /// Short, human name shown in the picker.
  final String name;

  /// One line a nurse can decide on.
  final String tagline;
  final String description;

  /// Rough phone memory needed to run it comfortably.
  final int minRamGb;

  /// The exact, commit-pinned build from the flutter_edge_ai catalog. Pinning
  /// means the file (and its SHA-256) never changes under us.
  final LiteRtLmVariant variant;

  /// Context window we open the model with: patient context, the nurse's
  /// message, tool results and the reply all have to fit.
  final int contextTokens;

  ModelType get modelType => variant.modelType;
  String get fileName => variant.file.installFilename;
  int get sizeBytes => variant.file.sizeBytes;
  bool get supportsAudio => variant.supportsAudio;
  bool get supportsImage => variant.supportsImage;

  String get sizeLabel {
    final gb = sizeBytes / (1024 * 1024 * 1024);
    if (gb >= 1) return '${gb.toStringAsFixed(1)} GB';
    return '${(sizeBytes / (1024 * 1024)).round()} MB';
  }

  static AiModelOption byTier(AiModelTier tier) =>
      all.firstWhere((o) => o.tier == tier);

  static AiModelOption? byFileName(String fileName) {
    for (final option in all) {
      if (option.fileName == fileName) return option;
    }
    return null;
  }

  static final List<AiModelOption> all = [
    AiModelOption(
      tier: AiModelTier.lite,
      name: 'Lite',
      tagline: 'Fast and small. For older or low-memory phones.',
      description:
          'Qwen3 0.6B. Charts vitals, meds and notes, but gives shorter, '
          'simpler answers.',
      minRamGb: 3,
      variant: LiteRtLmModels.qwen3_0_6b.dynamicInt4,
      contextTokens: 4096,
    ),
    AiModelOption(
      tier: AiModelTier.standard,
      name: 'Standard',
      tagline: 'Recommended. Smart, multitasking, works on most phones.',
      description:
          'Gemma 4 E2B. Handles several tasks in one message, understands '
          'voice, and writes good summaries.',
      minRamGb: 6,
      variant: LiteRtLmModels.gemma4E2bIt.generic,
      contextTokens: 4096,
    ),
    AiModelOption(
      tier: AiModelTier.pro,
      name: 'Pro',
      tagline: 'Smartest. Needs a flagship phone (12 GB memory).',
      description:
          'Gemma 4 E4B. Best reasoning and summaries, but slower and uses '
          'much more memory and battery.',
      minRamGb: 12,
      variant: LiteRtLmModels.gemma4E4bIt.generic,
      contextTokens: 4096,
    ),
  ];
}
