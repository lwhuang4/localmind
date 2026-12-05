enum ToolProviderType { builtIn, mcp, lmStudioServer }

class ToolDefinition {
  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;
  final ToolProviderType providerType;
  final String? providerRef;

  /// How long a call may run; null uses the loop's default.
  final Duration? timeout;

  const ToolDefinition({
    required this.name,
    required this.description,
    required this.inputSchema,
    required this.providerType,
    this.providerRef,
    this.timeout,
  });
}

class ToolExecutionResult {
  final bool success;
  final String output;
  final String? error;

  /// Files the call made for the chat (pictures), shown with the reply.
  final List<String> attachments;

  const ToolExecutionResult.success(this.output, {this.attachments = const []})
    : success = true,
      error = null;

  const ToolExecutionResult.failure(this.error)
    : success = false,
      output = '',
      attachments = const [];
}
