import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/models/enums.dart';
import '../../../../features/chat/data/models/mcp_integration.dart';
import '../../../../features/chat/utils/image_upload_utils.dart';
import '../../../../features/tts/data/kitten_tts_model.dart';

enum SyntaxThemeName { light, dark }

class AppSettings {
  static const Object _unset = Object();

  final double temperature;
  final double topP;
  final int maxTokens;
  final int contextLength;

  /// True once the user has deliberately chosen [contextLength]. When false,
  /// remote servers that manage their own context (LM Studio) receive no
  /// `context_length`, so the server's configured value is kept.
  final bool contextLengthOverridden;
  final ThemeMode themeMode;
  final double fontSize;
  final bool showSystemMessages;
  final bool hapticFeedbackEnabled;
  final bool sendOnEnter;
  final String? defaultServerId;
  final bool showDataIndicator;
  final bool autoGenerateTitle;
  final bool streamingEnabled;
  final String? defaultPersonaId;
  final String? defaultModelId;
  final String? defaultModelServerId;
  final bool hasCompletedOnboarding;
  final bool hasAskedForNotifications;
  final bool mcpEnabled;
  final bool newChatMcpEnabled;
  final SyntaxThemeName codeThemeDark;
  final SyntaxThemeName codeThemeLight;
  final PreferredBackend preferredBackend;
  final EngineId ttsEngine;
  final String? ttsVoiceId;
  final double ttsSpeed;
  final KittenTtsModelVariant kittenTtsModelVariant;
  final bool autoSpeakEnabled;
  final bool conciseVoiceResponsesEnabled;
  final bool ttsProcessMarkdown;
  final int ttsSkipSeconds;
  final bool smartReplyEnabled;
  final bool aiUserResponseEnabled;
  final String? localeCode;
  final String? huggingFaceToken;
  final bool unloadModelsBeforeLoad;
  final bool tempChatKeyboardIncognito;
  final bool resumeLastChat;
  final bool imageCompressionEnabled;

  /// For on-device models without vision: read attached photos with on-device
  /// text and object recognition and send what was found as text.
  final bool readImagesOnDevice;

  /// Built-in web search. Off by default: it is the one feature that sends
  /// the user's words to a third-party service.
  final bool webSearchEnabled;

  /// A `WebSearchProviderKind` name.
  final String webSearchProvider;
  final String webSearchSearxngUrl;

  /// Run `web.search` / `web.fetch` without asking first. Off by default;
  /// other tools still ask.
  final bool webToolsAutoApprove;

  /// "comma", "new line" and the like become punctuation in dictation.
  final bool dictationSpokenPunctuation;

  /// Keep listening after a pause.
  final bool dictationContinuous;

  /// "send it", "stop listening", "clear everything".
  final bool dictationVoiceCommands;

  /// Send after a pause in dictation.
  final bool dictationAutoSend;

  /// Pause before auto-send: 1, 2, 3 or 5.
  final int dictationAutoSendSeconds;

  /// Dictation engine: `'auto'` (Whisper on phone when its model is here,
  /// else the phone's recognizer), `'whisper'` or `'phone'`.
  final String dictationEngine;

  /// The Whisper model: `'small'` (multilingual: English + Mandarin; the
  /// user's choice), `'small.en'` or `'base.en'`.
  final String whisperModel;

  /// Words Whisper should know (its initial prompt), comma-separated.
  final String dictationVocab;

  /// Chinese dictation in simplified script.
  final bool dictationSimplifiedChinese;

  /// PerfTrack hub base URL for Piper voices, e.g. `https://host:port`.
  final String hubTtsUrl;

  /// Hub voice name for English (`''` = the PC's default).
  final String hubTtsVoiceEn;

  /// Hub voice name for Chinese (`''` = the PC's default).
  final String hubTtsVoiceZh;

  /// Talk over a reading to stop it: `'auto'` (while dictating), `'on'`
  /// (whenever the app reads aloud) or `'off'`.
  final String talkOverMode;

  /// The echo canceller for talk-over: `'built-in'` or `'aec3'`.
  final String talkOverEngine;

  /// Listen for the wake phrase while LocalMind is open.
  final bool wakeWordEnabled;

  /// The wake phrase the user typed (checked by checkWakePhrase). The old
  /// key `wakeWordPhrase` held a default nobody chose and isn't read.
  final String wakePhrase;

  /// Play a chime when the wake phrase is heard.
  final bool wakeWordChime;

  /// `'low'`, `'normal'` or `'high'`.
  final String wakeWordSensitivity;

  /// Keep the screen on while a chat is on screen and the app is in the
  /// foreground (PerfTrack 2.8 keepOn, off by default).
  final bool keepScreenOnInChat;

  /// STT locale id for dictation, e.g. `'zh-CN'`. `''` = the phone's default.
  final String dictationLocale;

  /// The system (phone) TTS voice used for Chinese replies, stored as the
  /// JSON map `flutter_tts` reported for it (`name`/`locale`, iOS adds
  /// `identifier`). `''` = let the engine decide.
  final String ttsSystemVoiceZh;

  /// Tools (by exact name) the user chose to always allow: they run without
  /// the approval prompt.
  final List<String> alwaysAllowedTools;
  final ImageCompressionLevel imageCompressionLevel;
  final bool smartRepliesUsePersona;
  final bool keepPersonaOnNewChat;
  final bool roleSwapButtonEnabled;
  final bool showSystemMessagesInChat;
  final bool calendarToolsEnabled;
  final bool locationToolsEnabled;

  /// No longer shown in Settings: [thinkingDisplay] replaced it.
  final bool autoCollapseThinking;

  /// How the model's reasoning shows in chat: a [ThinkingDisplay] name.
  /// Display only: the request sent to the model is unchanged.
  final String thinkingDisplay;
  ThinkingDisplay get thinkingDisplayMode =>
      ThinkingDisplay.parse(thinkingDisplay);
  bool get hideThinking => thinkingDisplayMode == ThinkingDisplay.hidden;

  /// How tool calls show in replies: a [ToolActivityMode] name.
  final String toolActivity;
  ToolActivityMode get toolActivityMode => ToolActivityMode.parse(toolActivity);

  /// Whether the composer shows the live "processing prompt / generating"
  /// indicator and the per-chat prompts-processed chip.
  final bool showPromptProcessingIndicator;

  /// Whether `temperature` / `top_p` are sent to remote APIs. Some providers
  /// (e.g. reasoning models) reject them (#81).
  final bool sendTemperature;
  final bool sendTopP;

  /// Whether downloads may continue while the app is backgrounded.
  final bool allowBackgroundDownloads;

  /// Whether downloads are restricted to WiFi/unmetered networks.
  final bool downloadOverWifiOnly;

  /// Fallback system prompt used when a chat has neither its own prompt nor
  /// a persona.
  final String defaultSystemPrompt;
  final List<McpIntegration> savedMcpIntegrations;

  AppSettings({
    this.temperature = 0.7,
    this.topP = 0.9,
    this.maxTokens = AppConstants.defaultMaxTokens,
    this.contextLength = 4096,
    this.contextLengthOverridden = false,
    this.themeMode = ThemeMode.dark,
    this.fontSize = 16.0,
    this.showSystemMessages = false,
    this.hapticFeedbackEnabled = true,
    this.sendOnEnter = false,
    this.defaultServerId,
    this.showDataIndicator = true,
    this.autoGenerateTitle = true,
    this.streamingEnabled = true,
    this.defaultPersonaId,
    this.defaultModelId,
    this.defaultModelServerId,
    this.hasCompletedOnboarding = false,
    this.hasAskedForNotifications = false,
    this.mcpEnabled = false,
    this.newChatMcpEnabled = false,
    this.codeThemeDark = SyntaxThemeName.dark,
    this.codeThemeLight = SyntaxThemeName.light,
    this.preferredBackend = PreferredBackend.cpu,
    this.ttsEngine = EngineId.system,
    this.ttsVoiceId,
    this.ttsSpeed = 1.0,
    this.kittenTtsModelVariant = KittenTtsModelVariant.nanoInt8,
    this.autoSpeakEnabled = false,
    this.conciseVoiceResponsesEnabled = true,
    this.ttsProcessMarkdown = true,
    this.ttsSkipSeconds = 10,
    this.smartReplyEnabled = true,
    this.aiUserResponseEnabled = false,
    this.localeCode,
    this.huggingFaceToken,
    this.unloadModelsBeforeLoad = false,
    this.tempChatKeyboardIncognito = true,
    this.resumeLastChat = true,
    this.imageCompressionEnabled = false,
    this.readImagesOnDevice = true,
    this.webSearchEnabled = false,
    this.webSearchProvider = 'searxng',
    this.webSearchSearxngUrl = '',
    this.webToolsAutoApprove = false,
    this.dictationSpokenPunctuation = true,
    this.dictationContinuous = true,
    this.dictationVoiceCommands = true,
    this.dictationAutoSend = true,
    this.dictationAutoSendSeconds = 2,
    this.dictationEngine = 'auto',
    this.whisperModel = 'small',
    this.dictationVocab = defaultDictationVocab,
    this.dictationSimplifiedChinese = true,
    this.hubTtsUrl = '',
    this.hubTtsVoiceEn = '',
    this.hubTtsVoiceZh = '',
    this.talkOverMode = 'auto',
    this.talkOverEngine = 'built-in',
    this.wakeWordEnabled = false,
    this.wakePhrase = defaultWakePhrase,
    this.wakeWordChime = true,
    this.wakeWordSensitivity = 'normal',
    this.keepScreenOnInChat = false,
    this.dictationLocale = '',
    this.ttsSystemVoiceZh = '',
    this.alwaysAllowedTools = const [],
    this.imageCompressionLevel = ImageCompressionLevel.medium,
    this.smartRepliesUsePersona = false,
    this.keepPersonaOnNewChat = false,
    this.roleSwapButtonEnabled = false,
    this.showSystemMessagesInChat = true,
    this.calendarToolsEnabled = false,
    this.locationToolsEnabled = false,
    this.autoCollapseThinking = false,
    this.thinkingDisplay = 'twoLines',
    this.toolActivity = 'compact',
    this.showPromptProcessingIndicator = true,
    this.sendTemperature = true,
    this.sendTopP = true,
    this.allowBackgroundDownloads = false,
    this.downloadOverWifiOnly = true,
    this.defaultSystemPrompt = '',
    this.savedMcpIntegrations = const [],
  });

  AppSettings copyWith({
    double? temperature,
    double? topP,
    int? maxTokens,
    int? contextLength,
    bool? contextLengthOverridden,
    ThemeMode? themeMode,
    double? fontSize,
    bool? showSystemMessages,
    bool? hapticFeedbackEnabled,
    bool? sendOnEnter,
    String? defaultServerId,
    bool? showDataIndicator,
    bool? autoGenerateTitle,
    bool? streamingEnabled,
    String? defaultPersonaId,
    Object? defaultModelId = _unset,
    Object? defaultModelServerId = _unset,
    bool? hasCompletedOnboarding,
    bool? hasAskedForNotifications,
    bool? mcpEnabled,
    bool? newChatMcpEnabled,
    SyntaxThemeName? codeThemeDark,
    SyntaxThemeName? codeThemeLight,
    PreferredBackend? preferredBackend,
    EngineId? ttsEngine,
    Object? ttsVoiceId = _unset,
    double? ttsSpeed,
    KittenTtsModelVariant? kittenTtsModelVariant,
    bool? autoSpeakEnabled,
    bool? conciseVoiceResponsesEnabled,
    bool? ttsProcessMarkdown,
    int? ttsSkipSeconds,
    bool? smartReplyEnabled,
    bool? aiUserResponseEnabled,
    Object? localeCode = _unset,
    Object? huggingFaceToken = _unset,
    bool? unloadModelsBeforeLoad,
    bool? tempChatKeyboardIncognito,
    bool? resumeLastChat,
    bool? imageCompressionEnabled,
    bool? readImagesOnDevice,
    bool? webSearchEnabled,
    String? webSearchProvider,
    String? webSearchSearxngUrl,
    bool? webToolsAutoApprove,
    bool? dictationSpokenPunctuation,
    bool? dictationContinuous,
    bool? dictationVoiceCommands,
    bool? dictationAutoSend,
    int? dictationAutoSendSeconds,
    String? dictationEngine,
    String? whisperModel,
    String? dictationVocab,
    bool? dictationSimplifiedChinese,
    String? hubTtsUrl,
    String? hubTtsVoiceEn,
    String? hubTtsVoiceZh,
    String? talkOverMode,
    String? talkOverEngine,
    bool? wakeWordEnabled,
    String? wakePhrase,
    bool? wakeWordChime,
    String? wakeWordSensitivity,
    bool? keepScreenOnInChat,
    String? dictationLocale,
    String? ttsSystemVoiceZh,
    List<String>? alwaysAllowedTools,
    ImageCompressionLevel? imageCompressionLevel,
    bool? smartRepliesUsePersona,
    bool? keepPersonaOnNewChat,
    bool? roleSwapButtonEnabled,
    bool? showSystemMessagesInChat,
    bool? calendarToolsEnabled,
    bool? locationToolsEnabled,
    bool? autoCollapseThinking,
    String? thinkingDisplay,
    String? toolActivity,
    bool? showPromptProcessingIndicator,
    bool? sendTemperature,
    bool? sendTopP,
    bool? allowBackgroundDownloads,
    bool? downloadOverWifiOnly,
    String? defaultSystemPrompt,
    List<McpIntegration>? savedMcpIntegrations,
  }) {
    return AppSettings(
      temperature: temperature ?? this.temperature,
      topP: topP ?? this.topP,
      maxTokens: maxTokens ?? this.maxTokens,
      contextLength: contextLength ?? this.contextLength,
      contextLengthOverridden:
          contextLengthOverridden ?? this.contextLengthOverridden,
      themeMode: themeMode ?? this.themeMode,
      fontSize: fontSize ?? this.fontSize,
      showSystemMessages: showSystemMessages ?? this.showSystemMessages,
      hapticFeedbackEnabled:
          hapticFeedbackEnabled ?? this.hapticFeedbackEnabled,
      sendOnEnter: sendOnEnter ?? this.sendOnEnter,
      defaultServerId: defaultServerId ?? this.defaultServerId,
      showDataIndicator: showDataIndicator ?? this.showDataIndicator,
      autoGenerateTitle: autoGenerateTitle ?? this.autoGenerateTitle,
      streamingEnabled: streamingEnabled ?? this.streamingEnabled,
      defaultPersonaId: defaultPersonaId ?? this.defaultPersonaId,
      defaultModelId: identical(defaultModelId, _unset)
          ? this.defaultModelId
          : defaultModelId as String?,
      defaultModelServerId: identical(defaultModelServerId, _unset)
          ? this.defaultModelServerId
          : defaultModelServerId as String?,
      hasCompletedOnboarding:
          hasCompletedOnboarding ?? this.hasCompletedOnboarding,
      hasAskedForNotifications:
          hasAskedForNotifications ?? this.hasAskedForNotifications,
      mcpEnabled: mcpEnabled ?? this.mcpEnabled,
      newChatMcpEnabled: newChatMcpEnabled ?? this.newChatMcpEnabled,
      codeThemeDark: codeThemeDark ?? this.codeThemeDark,
      codeThemeLight: codeThemeLight ?? this.codeThemeLight,
      preferredBackend: preferredBackend ?? this.preferredBackend,
      ttsEngine: ttsEngine ?? this.ttsEngine,
      ttsVoiceId: identical(ttsVoiceId, _unset)
          ? this.ttsVoiceId
          : ttsVoiceId as String?,
      ttsSpeed: ttsSpeed ?? this.ttsSpeed,
      kittenTtsModelVariant:
          kittenTtsModelVariant ?? this.kittenTtsModelVariant,
      autoSpeakEnabled: autoSpeakEnabled ?? this.autoSpeakEnabled,
      conciseVoiceResponsesEnabled:
          conciseVoiceResponsesEnabled ?? this.conciseVoiceResponsesEnabled,
      ttsProcessMarkdown: ttsProcessMarkdown ?? this.ttsProcessMarkdown,
      ttsSkipSeconds: ttsSkipSeconds ?? this.ttsSkipSeconds,
      smartReplyEnabled: smartReplyEnabled ?? this.smartReplyEnabled,
      aiUserResponseEnabled:
          aiUserResponseEnabled ?? this.aiUserResponseEnabled,
      localeCode: identical(localeCode, _unset)
          ? this.localeCode
          : localeCode as String?,
      huggingFaceToken: identical(huggingFaceToken, _unset)
          ? this.huggingFaceToken
          : huggingFaceToken as String?,
      unloadModelsBeforeLoad:
          unloadModelsBeforeLoad ?? this.unloadModelsBeforeLoad,
      tempChatKeyboardIncognito:
          tempChatKeyboardIncognito ?? this.tempChatKeyboardIncognito,
      resumeLastChat: resumeLastChat ?? this.resumeLastChat,
      imageCompressionEnabled:
          imageCompressionEnabled ?? this.imageCompressionEnabled,
      readImagesOnDevice: readImagesOnDevice ?? this.readImagesOnDevice,
      webSearchEnabled: webSearchEnabled ?? this.webSearchEnabled,
      webSearchProvider: webSearchProvider ?? this.webSearchProvider,
      webSearchSearxngUrl: webSearchSearxngUrl ?? this.webSearchSearxngUrl,
      webToolsAutoApprove: webToolsAutoApprove ?? this.webToolsAutoApprove,
      dictationSpokenPunctuation:
          dictationSpokenPunctuation ?? this.dictationSpokenPunctuation,
      dictationContinuous: dictationContinuous ?? this.dictationContinuous,
      dictationVoiceCommands:
          dictationVoiceCommands ?? this.dictationVoiceCommands,
      dictationAutoSend: dictationAutoSend ?? this.dictationAutoSend,
      dictationAutoSendSeconds:
          dictationAutoSendSeconds ?? this.dictationAutoSendSeconds,
      dictationEngine: dictationEngine ?? this.dictationEngine,
      whisperModel: whisperModel ?? this.whisperModel,
      dictationVocab: dictationVocab ?? this.dictationVocab,
      dictationSimplifiedChinese:
          dictationSimplifiedChinese ?? this.dictationSimplifiedChinese,
      hubTtsUrl: hubTtsUrl ?? this.hubTtsUrl,
      hubTtsVoiceEn: hubTtsVoiceEn ?? this.hubTtsVoiceEn,
      hubTtsVoiceZh: hubTtsVoiceZh ?? this.hubTtsVoiceZh,
      talkOverMode: talkOverMode ?? this.talkOverMode,
      talkOverEngine: talkOverEngine ?? this.talkOverEngine,
      wakeWordEnabled: wakeWordEnabled ?? this.wakeWordEnabled,
      wakePhrase: wakePhrase ?? this.wakePhrase,
      wakeWordChime: wakeWordChime ?? this.wakeWordChime,
      wakeWordSensitivity: wakeWordSensitivity ?? this.wakeWordSensitivity,
      keepScreenOnInChat: keepScreenOnInChat ?? this.keepScreenOnInChat,
      dictationLocale: dictationLocale ?? this.dictationLocale,
      ttsSystemVoiceZh: ttsSystemVoiceZh ?? this.ttsSystemVoiceZh,
      alwaysAllowedTools: alwaysAllowedTools ?? this.alwaysAllowedTools,
      imageCompressionLevel:
          imageCompressionLevel ?? this.imageCompressionLevel,
      smartRepliesUsePersona:
          smartRepliesUsePersona ?? this.smartRepliesUsePersona,
      keepPersonaOnNewChat: keepPersonaOnNewChat ?? this.keepPersonaOnNewChat,
      roleSwapButtonEnabled:
          roleSwapButtonEnabled ?? this.roleSwapButtonEnabled,
      showSystemMessagesInChat:
          showSystemMessagesInChat ?? this.showSystemMessagesInChat,
      calendarToolsEnabled: calendarToolsEnabled ?? this.calendarToolsEnabled,
      locationToolsEnabled: locationToolsEnabled ?? this.locationToolsEnabled,
      autoCollapseThinking: autoCollapseThinking ?? this.autoCollapseThinking,
      thinkingDisplay: thinkingDisplay ?? this.thinkingDisplay,
      toolActivity: toolActivity ?? this.toolActivity,
      showPromptProcessingIndicator:
          showPromptProcessingIndicator ?? this.showPromptProcessingIndicator,
      sendTemperature: sendTemperature ?? this.sendTemperature,
      sendTopP: sendTopP ?? this.sendTopP,
      allowBackgroundDownloads:
          allowBackgroundDownloads ?? this.allowBackgroundDownloads,
      downloadOverWifiOnly: downloadOverWifiOnly ?? this.downloadOverWifiOnly,
      defaultSystemPrompt: defaultSystemPrompt ?? this.defaultSystemPrompt,
      savedMcpIntegrations: savedMcpIntegrations ?? this.savedMcpIntegrations,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'temperature': temperature,
      'topP': topP,
      'maxTokens': maxTokens,
      'defaultsVersion': _defaultsVersion,
      'contextLength': contextLength,
      'contextLengthOverridden': contextLengthOverridden,
      'themeMode': themeMode.index,
      'fontSize': fontSize,
      'showSystemMessages': showSystemMessages,
      'hapticFeedbackEnabled': hapticFeedbackEnabled,
      'sendOnEnter': sendOnEnter,
      'defaultServerId': defaultServerId,
      'showDataIndicator': showDataIndicator,
      'autoGenerateTitle': autoGenerateTitle,
      'streamingEnabled': streamingEnabled,
      'defaultPersonaId': defaultPersonaId,
      'defaultModelId': defaultModelId,
      'defaultModelServerId': defaultModelServerId,
      'hasCompletedOnboarding': hasCompletedOnboarding,
      'hasAskedForNotifications': hasAskedForNotifications,
      'mcpEnabled': mcpEnabled,
      'newChatMcpEnabled': newChatMcpEnabled,
      'codeThemeDark': codeThemeDark.index,
      'codeThemeLight': codeThemeLight.index,
      'preferredBackend': preferredBackend.index,
      'ttsEngine': ttsEngine.name,
      'ttsVoiceId': ttsVoiceId,
      'ttsSpeed': ttsSpeed,
      'kittenTtsModelVariant': kittenTtsModelVariant.name,
      'autoSpeakEnabled': autoSpeakEnabled,
      'conciseVoiceResponsesEnabled': conciseVoiceResponsesEnabled,
      'ttsProcessMarkdown': ttsProcessMarkdown,
      'ttsSkipSeconds': ttsSkipSeconds,
      'smartReplyEnabled': smartReplyEnabled,
      'aiUserResponseEnabled': aiUserResponseEnabled,
      'localeCode': localeCode,
      'huggingFaceToken': huggingFaceToken,
      'unloadModelsBeforeLoad': unloadModelsBeforeLoad,
      'tempChatKeyboardIncognito': tempChatKeyboardIncognito,
      'resumeLastChat': resumeLastChat,
      'imageCompressionEnabled': imageCompressionEnabled,
      'readImagesOnDevice': readImagesOnDevice,
      'webSearchEnabled': webSearchEnabled,
      'webSearchProvider': webSearchProvider,
      'webSearchSearxngUrl': webSearchSearxngUrl,
      'webToolsAutoApprove': webToolsAutoApprove,
      'dictationSpokenPunctuation': dictationSpokenPunctuation,
      'dictationContinuous': dictationContinuous,
      'dictationVoiceCommands': dictationVoiceCommands,
      'dictationAutoSend': dictationAutoSend,
      'dictationAutoSendSeconds': dictationAutoSendSeconds,
      'dictationEngine': dictationEngine,
      'whisperModel': whisperModel,
      'dictationVocab': dictationVocab,
      'dictationSimplifiedChinese': dictationSimplifiedChinese,
      'hubTtsUrl': hubTtsUrl,
      'hubTtsVoiceEn': hubTtsVoiceEn,
      'hubTtsVoiceZh': hubTtsVoiceZh,
      'talkOverMode': talkOverMode,
      'talkOverEngine': talkOverEngine,
      'wakeWordEnabled': wakeWordEnabled,
      'wakePhrase': wakePhrase,
      'wakeWordChime': wakeWordChime,
      'wakeWordSensitivity': wakeWordSensitivity,
      'keepScreenOnInChat': keepScreenOnInChat,
      'dictationLocale': dictationLocale,
      'ttsSystemVoiceZh': ttsSystemVoiceZh,
      'alwaysAllowedTools': alwaysAllowedTools,
      'imageCompressionLevel': imageCompressionLevel.name,
      'smartRepliesUsePersona': smartRepliesUsePersona,
      'keepPersonaOnNewChat': keepPersonaOnNewChat,
      'roleSwapButtonEnabled': roleSwapButtonEnabled,
      'showSystemMessagesInChat': showSystemMessagesInChat,
      'calendarToolsEnabled': calendarToolsEnabled,
      'locationToolsEnabled': locationToolsEnabled,
      'autoCollapseThinking': autoCollapseThinking,
      'thinkingDisplay': thinkingDisplay,
      // Read by builds from before the Thinking choice.
      'hideThinking': hideThinking,
      'toolActivity': toolActivity,
      'showPromptProcessingIndicator': showPromptProcessingIndicator,
      'sendTemperature': sendTemperature,
      'sendTopP': sendTopP,
      'allowBackgroundDownloads': allowBackgroundDownloads,
      'downloadOverWifiOnly': downloadOverWifiOnly,
      'defaultSystemPrompt': defaultSystemPrompt,
      'savedMcpIntegrations': savedMcpIntegrations
          .map((i) => i.toJson())
          .toList(),
    };
  }

  /// Bumped when a default changes; settings saved under an older version
  /// that still hold the old default get the new one once.
  static const _defaultsVersion = 2;

  /// Settings from before the Thinking choice only have the Hide thinking
  /// switch: on becomes Hidden, anything else the two-line preview.
  static String _migratedThinkingDisplay(Map<String, dynamic> map) {
    final saved = map['thinkingDisplay'] as String?;
    if (saved != null) return ThinkingDisplay.parse(saved).name;
    return map['hideThinking'] == true
        ? ThinkingDisplay.hidden.name
        : ThinkingDisplay.twoLines.name;
  }

  static int _migratedMaxTokens(Map<String, dynamic> map) {
    final saved = (map['maxTokens'] as num?)?.toInt();
    final version = (map['defaultsVersion'] as num?)?.toInt() ?? 1;
    if (saved == null ||
        (version < 2 && saved == AppConstants.legacyDefaultMaxTokens)) {
      return AppConstants.defaultMaxTokens;
    }
    return saved;
  }

  factory AppSettings.fromMap(Map<String, dynamic> map) {
    return AppSettings(
      temperature: map['temperature']?.toDouble() ?? 0.7,
      topP: map['topP']?.toDouble() ?? 0.9,
      maxTokens: _migratedMaxTokens(map),
      contextLength: map['contextLength']?.toInt() ?? 4096,
      // Settings saved before this flag existed: only a non-default value
      // can be a deliberate choice, so 4096 migrates to server-default mode.
      contextLengthOverridden:
          map['contextLengthOverridden'] as bool? ??
          ((map['contextLength'] as num?)?.toInt() ?? 4096) != 4096,
      themeMode: ThemeMode.values[map['themeMode'] ?? 2],
      fontSize: map['fontSize']?.toDouble() ?? 16.0,
      showSystemMessages: map['showSystemMessages'] ?? false,
      hapticFeedbackEnabled: map['hapticFeedbackEnabled'] ?? true,
      sendOnEnter: map['sendOnEnter'] ?? false,
      defaultServerId: map['defaultServerId'],
      showDataIndicator: map['showDataIndicator'] ?? true,
      autoGenerateTitle: map['autoGenerateTitle'] ?? true,
      streamingEnabled: map['streamingEnabled'] ?? true,
      defaultPersonaId: map['defaultPersonaId'],
      defaultModelId: map['defaultModelId'] as String?,
      defaultModelServerId: map['defaultModelServerId'] as String?,
      hasCompletedOnboarding: map['hasCompletedOnboarding'] ?? false,
      hasAskedForNotifications: map['hasAskedForNotifications'] ?? false,
      mcpEnabled: map['mcpEnabled'] ?? false,
      newChatMcpEnabled: map['newChatMcpEnabled'] ?? false,
      codeThemeDark: SyntaxThemeName.values[map['codeThemeDark'] ?? 0],
      codeThemeLight: SyntaxThemeName.values[map['codeThemeLight'] ?? 1],
      preferredBackend: _parsePreferredBackend(map['preferredBackend']),
      ttsEngine: _parseEngine(map['ttsEngine']),
      ttsVoiceId: map['ttsVoiceId'],
      ttsSpeed: map['ttsSpeed']?.toDouble() ?? 1.0,
      kittenTtsModelVariant: _parseKittenVariant(map['kittenTtsModelVariant']),
      autoSpeakEnabled: map['autoSpeakEnabled'] ?? false,
      conciseVoiceResponsesEnabled: map['conciseVoiceResponsesEnabled'] ?? true,
      ttsProcessMarkdown: map['ttsProcessMarkdown'] ?? true,
      ttsSkipSeconds: _parseTtsSkipSeconds(map['ttsSkipSeconds']),
      smartReplyEnabled: map['smartReplyEnabled'] ?? true,
      aiUserResponseEnabled: map['aiUserResponseEnabled'] ?? false,
      localeCode: map['localeCode'] as String?,
      huggingFaceToken: map['huggingFaceToken'] as String?,
      unloadModelsBeforeLoad: map['unloadModelsBeforeLoad'] ?? false,
      tempChatKeyboardIncognito: map['tempChatKeyboardIncognito'] ?? true,
      resumeLastChat: map['resumeLastChat'] ?? true,
      imageCompressionEnabled: map['imageCompressionEnabled'] ?? false,
      readImagesOnDevice: map['readImagesOnDevice'] as bool? ?? true,
      webSearchEnabled: map['webSearchEnabled'] as bool? ?? false,
      webSearchProvider: map['webSearchProvider'] as String? ?? 'searxng',
      webSearchSearxngUrl: map['webSearchSearxngUrl'] as String? ?? '',
      webToolsAutoApprove: map['webToolsAutoApprove'] as bool? ?? false,
      dictationSpokenPunctuation:
          map['dictationSpokenPunctuation'] as bool? ?? true,
      dictationContinuous: map['dictationContinuous'] as bool? ?? true,
      dictationVoiceCommands: map['dictationVoiceCommands'] as bool? ?? true,
      dictationAutoSend: map['dictationAutoSend'] as bool? ?? true,
      dictationAutoSendSeconds: normalizeAutoSendSeconds(
        (map['dictationAutoSendSeconds'] as num?)?.toInt(),
      ),
      dictationEngine: map['dictationEngine'] as String? ?? 'auto',
      whisperModel: map['whisperModel'] as String? ?? 'small',
      dictationVocab: map['dictationVocab'] as String? ?? defaultDictationVocab,
      dictationSimplifiedChinese:
          map['dictationSimplifiedChinese'] as bool? ?? true,
      hubTtsUrl: map['hubTtsUrl'] as String? ?? '',
      hubTtsVoiceEn: map['hubTtsVoiceEn'] as String? ?? '',
      hubTtsVoiceZh: map['hubTtsVoiceZh'] as String? ?? '',
      talkOverMode: map['talkOverMode'] as String? ?? 'auto',
      talkOverEngine: map['talkOverEngine'] as String? ?? 'built-in',
      wakeWordEnabled: map['wakeWordEnabled'] as bool? ?? false,
      wakePhrase: map['wakePhrase'] as String? ?? defaultWakePhrase,
      wakeWordChime: map['wakeWordChime'] as bool? ?? true,
      wakeWordSensitivity: map['wakeWordSensitivity'] as String? ?? 'normal',
      keepScreenOnInChat: map['keepScreenOnInChat'] as bool? ?? false,
      dictationLocale: map['dictationLocale'] as String? ?? '',
      ttsSystemVoiceZh: map['ttsSystemVoiceZh'] as String? ?? '',
      alwaysAllowedTools: [
        ...?(map['alwaysAllowedTools'] as List?)?.whereType<String>(),
      ],
      imageCompressionLevel: _parseImageCompressionLevel(
        map['imageCompressionLevel'],
      ),
      smartRepliesUsePersona: map['smartRepliesUsePersona'] ?? false,
      keepPersonaOnNewChat: map['keepPersonaOnNewChat'] ?? false,
      roleSwapButtonEnabled: map['roleSwapButtonEnabled'] ?? false,
      showSystemMessagesInChat: map['showSystemMessagesInChat'] ?? true,
      calendarToolsEnabled: map['calendarToolsEnabled'] ?? false,
      locationToolsEnabled: map['locationToolsEnabled'] ?? false,
      autoCollapseThinking: map['autoCollapseThinking'] ?? false,
      thinkingDisplay: _migratedThinkingDisplay(map),
      toolActivity: map['toolActivity'] as String? ?? 'compact',
      showPromptProcessingIndicator:
          map['showPromptProcessingIndicator'] ?? true,
      sendTemperature: map['sendTemperature'] ?? true,
      sendTopP: map['sendTopP'] ?? true,
      allowBackgroundDownloads: map['allowBackgroundDownloads'] ?? false,
      downloadOverWifiOnly: map['downloadOverWifiOnly'] ?? true,
      defaultSystemPrompt: map['defaultSystemPrompt'] as String? ?? '',
      savedMcpIntegrations: _parseSavedMcpIntegrations(
        map['savedMcpIntegrations'],
      ),
    );
  }

  static List<McpIntegration> _parseSavedMcpIntegrations(dynamic value) {
    if (value is List) {
      return value
          .whereType<Map<String, dynamic>>()
          .map((m) => McpIntegration.fromJson(m))
          .toList();
    }
    return const [];
  }

  static ImageCompressionLevel _parseImageCompressionLevel(dynamic value) {
    if (value is String) {
      try {
        return ImageCompressionLevel.values.byName(value);
      } catch (_) {}
    }
    return ImageCompressionLevel.medium;
  }

  static PreferredBackend _parsePreferredBackend(dynamic value) {
    if (value is int && value < PreferredBackend.values.length) {
      return PreferredBackend.values[value];
    }
    // Handle migration from old LiteLmBackendType (had cpu=0, gpu=1, npu=2)
    // Map npu (2) to gpu since flutter_edge_ai only has cpu/gpu
    if (value is int && value == 2) return PreferredBackend.gpu;
    return PreferredBackend.cpu;
  }

  static EngineId _parseEngine(dynamic value) {
    if (value is String) {
      return engineIdFromString(value);
    }
    if (value is int && value >= 0 && value < EngineId.values.length) {
      return EngineId.values[value];
    }
    return EngineId.system;
  }

  static KittenTtsModelVariant _parseKittenVariant(dynamic value) {
    if (value is String) {
      try {
        return KittenTtsModelVariant.values.byName(value);
      } catch (_) {}
    }
    return KittenTtsModelVariant.nanoInt8;
  }

  static int _parseTtsSkipSeconds(dynamic value) {
    const allowed = {5, 10, 15, 30};
    if (value is int && allowed.contains(value)) return value;
    return 10;
  }

  String toJson() => json.encode(toMap());

  factory AppSettings.fromJson(String source) =>
      AppSettings.fromMap(json.decode(source));
}

/// How tool calls show in a reply.
enum ToolActivityMode {
  /// One slim line per turn that expands to the details.
  compact,

  /// Every call's card and result bubble.
  full,

  /// Nothing, except failed calls.
  hidden;

  static ToolActivityMode parse(String? name) => values.firstWhere(
    (mode) => mode.name == name,
    orElse: () => ToolActivityMode.compact,
  );
}

/// How the model's reasoning shows in a reply.
enum ThinkingDisplay {
  /// Not at all.
  hidden,

  /// The latest two lines while it thinks, then folded to two lines.
  twoLines,

  /// Always fully open.
  full;

  static ThinkingDisplay parse(String? name) => values.firstWhere(
    (mode) => mode.name == name,
    orElse: () => ThinkingDisplay.twoLines,
  );
}

/// The wake phrase to start with (user decision C).
const defaultWakePhrase = 'hey mind';

/// Whisper's word list to start with (PerfTrack's DEFAULT_VOCAB + LocalMind).
const defaultDictationVocab =
    'LocalMind, PerfTrack, Copilot, Whisper, LinkWatch, CustRes, AXN, LP9, '
    'llama-server, models.ini, relay, FMEA, RE budget, VBR, MAN, YAN';

/// Auto-send pauses offered in settings, in seconds.
const autoSendSecondsChoices = [1, 2, 3, 5];

/// [value] if it's one of [autoSendSecondsChoices]; larger values become 5,
/// anything else 2 (PerfTrack's rule).
int normalizeAutoSendSeconds(int? value) {
  if (value == null) return 2;
  if (autoSendSecondsChoices.contains(value)) return value;
  return value > 5 ? 5 : 2;
}
