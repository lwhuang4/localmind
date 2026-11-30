/// Words in a tool's name that mean it changes something or reaches
/// someone: creating, deleting or editing data, sending, paying, running.
const _riskyWords = {
  'book',
  'buy',
  'call',
  'cancel',
  'clear',
  'create',
  'delete',
  'drop',
  'edit',
  'email',
  'exec',
  'execute',
  'insert',
  'install',
  'kill',
  'mail',
  'message',
  'modify',
  'move',
  'pay',
  'post',
  'publish',
  'purchase',
  'put',
  'remove',
  'rename',
  'reply',
  'run',
  'save',
  'schedule',
  'send',
  'set',
  'share',
  'sms',
  'submit',
  'transfer',
  'update',
  'upload',
  'write',
};

/// Whether [toolName] looks like it writes, deletes or sends. Tools carry
/// no read-only flag, so this reads the verbs in the name:
/// `calendar.create_event` is risky, `calendar.list_events` is not. ("add"
/// is left out: `calc.add` adds numbers.)
bool isRiskyTool(String toolName) {
  final words = toolName
      .replaceAllMapped(RegExp('([a-z0-9])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9]+'))
      .where((word) => word.isNotEmpty);
  return words.any(_riskyWords.contains);
}
