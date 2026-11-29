import 'package:aria/services/player_controller.dart';
import 'package:aria/services/widget_bridge.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.aria.player/widget');
  final calls = <MethodCall>[];

  setUp(() => calls.clear());

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  void handled() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
  }

  test('a track is pushed with the three fields the layout shows', () async {
    handled();
    final bridge = AriaWidgetBridge(platformSupported: true);

    await bridge.update('Sunset', 'Nova', true);

    expect(calls.single.method, 'update');
    expect(calls.single.arguments, {
      'title': 'Sunset',
      'artist': 'Nova',
      'playing': true,
    });
  });

  test('stopping playback is a separate call', () async {
    handled();
    final bridge = AriaWidgetBridge(platformSupported: true);

    await bridge.clear();

    expect(calls.single.method, 'clear');
  });

  test('a platform without the channel is reported as unsupported', () async {
    final bridge = AriaWidgetBridge(platformSupported: true);

    await expectLater(
      bridge.update('Sunset', 'Nova', true),
      throwsA(isA<MissingPluginException>()),
    );
  });

  test('a non-Android platform never calls the channel', () async {
    final bridge = AriaWidgetBridge(platformSupported: false);
    final controller = PlayerController(
      api: YtMusicApi(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
    );

    expect(bridge.isSupported, isFalse);
    await expectLater(bridge.update('Sunset', 'Nova', true), completes);

    bridge.attach(controller);
    await Future<void>.delayed(Duration.zero);

    expect(calls, isEmpty);
    bridge.detach();
    controller.dispose();
  });

  group('mirroring the controller', () {
    test('attaching with nothing playing clears the widget once', () async {
      handled();
      final controller = PlayerController(
        api: YtMusicApi(
          client: MockClient((_) async => http.Response('{}', 200)),
        ),
      );
      final bridge = AriaWidgetBridge(platformSupported: true)
        ..attach(controller);
      await Future<void>.delayed(Duration.zero);

      expect(calls.map((c) => c.method), ['clear']);

      // A notification that changes nothing the widget draws stays quiet.
      controller.setRepeat(RepeatMode.one);
      await Future<void>.delayed(Duration.zero);

      expect(calls, hasLength(1));

      bridge.detach();
      controller.dispose();
    });
  });
}
