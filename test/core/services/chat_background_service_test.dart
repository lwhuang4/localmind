import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/core/services/chat_background_service.dart';
import 'package:localmind/core/services/screen_keep_awake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('localmind/chat_background_test');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<String> calls;
  late List<Object?> arguments;

  setUp(() {
    calls = [];
    arguments = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      arguments.add(call.arguments);
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  ChatBackgroundService createService() =>
      ChatBackgroundService(channel: channel, supportedPlatform: true);

  test('keeps the service up until the last holder stops', () async {
    final service = createService();

    await service.start();
    await service.start();
    await service.stop();
    expect(calls, ['startForeground']);

    await service.stop();
    expect(calls, ['startForeground', 'stopForeground']);

    await service.stop();
    expect(calls, ['startForeground', 'stopForeground']);
  });

  test('the wakelock stays on while the chat screen still holds it', () async {
    final wakelock = <bool>[];
    final awake = ScreenKeepAwake(apply: (on) async => wakelock.add(on));
    final service = ChatBackgroundService(
      channel: channel,
      supportedPlatform: true,
      keepAwake: awake,
    );

    await awake.acquire('chat'); // the chat screen wants the screen on
    await service.start();
    await service.stop();
    expect(wakelock, [true]); // reply over, but the chat is still open

    await awake.release('chat');
    expect(wakelock, [true, false]); // last holder gone: finally off
  });

  test('a stop issued while the start is in flight still stops', () async {
    final service = createService();

    final start = service.start();
    final stop = service.stop();
    await Future.wait([start, stop]);

    expect(calls, ['startForeground', 'stopForeground']);
  });

  test('reports native inference to Android', () async {
    final service = createService();

    await service.setNativeWorkActive(true);
    await service.setNativeWorkActive(false);

    expect(calls, ['setNativeWorkActive', 'setNativeWorkActive']);
    expect(arguments, [true, false]);
  });

  test('skips the native work report off Android', () async {
    final service = ChatBackgroundService(
      channel: channel,
      supportedPlatform: false,
    );

    await service.setNativeWorkActive(true);

    expect(calls, isEmpty);
  });
}
