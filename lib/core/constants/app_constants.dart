class AppConstants {
  static const String appName = 'LocalMind';
  static const String appTagline = 'Your AI. Your Device. Your Rules.';
  static const String version =
      '1.0.0'; // Fallback; prefer PackageInfo.version at runtime

  static const double defaultTemperature = 0.7;
  static const double defaultTopP = 0.9;
  static const int defaultMaxTokens = 32768;

  /// The default before 1.11.1 (fork): settings still holding it move to
  /// [defaultMaxTokens] once.
  static const int legacyDefaultMaxTokens = 2048;

  /// Context size for on-device models (it sizes their KV cache) and for
  /// servers the user gave an explicit length.
  static const int defaultContextLength = 4096;

  /// Context assumed for a remote server that doesn't report its own
  /// (OpenAI-compatible hosts such as AI Gate): drives history trimming and
  /// the context-use ring.
  static const int defaultRemoteContextLength = 32768;

  static const int connectionTimeoutMs = 5000;
  static const int receiveTimeoutMs = 60000;

  static const String serversBox = 'servers';
  static const String messagesBox = 'messages';
  static const String conversationsBox = 'conversations';
  static const String personasBox = 'personas';
  static const String settingsBox = 'settings';

  static const int lmStudioDefaultPort = 1234;
  static const int openAICompatibleDefaultPort = 8080;
  static const int ollamaDefaultPort = 11434;

  static const String openRouterBaseUrl = 'https://openrouter.ai/api/v1';
  static const String requestyBaseUrl = 'https://router.requesty.ai/v1';
  static const String standardComputeBaseUrl = 'https://api.stdcmpt.com/v1';
  static const String standardComputeRoutedModelId = 'StandardCompute';
  static const String ollamaCloudBaseUrl = 'https://ollama.com';
  static const int ollamaCloudDefaultPort = 443;

  static const String lmStudioLogoAsset = 'assets/images/lmstudio.webp';
  static const String ollamaLogoAsset = 'assets/images/ollama.webp';
  static const String openRouterLogoAsset = 'assets/images/openrouter.webp';
  static const String requestyLogoAsset = 'assets/images/requesty.webp';
}
