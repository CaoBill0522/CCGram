import 'dart:convert';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/format.dart';
import 'package:ccgram/core/settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // The Keychain: keeps nothing, refuses nothing.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
  });

  /// A service set up for [format] at [url], answering through [client].
  Future<AiService> service(AiFormat format, String url, http.Client client, {String model = ''}) async {
    final settings = await AppSettings.load();
    final config = AppConfig();
    settings.aiFormat = format.name;
    settings.aiConsented = true;
    settings.setAiBaseUrl(format.name, url);
    if (model.isNotEmpty) settings.setAiModel(format.name, model);
    await config.saveAiKey(format.name, 'test-key');
    return AiService(config, settings, transport: client);
  }

  group('endpoint', () {
    test('an OpenAI-compatible address without a path gets /v1', () {
      expect(AiService.endpoint(AiFormat.openai, 'https://api.example.com', 'models').toString(), 'https://api.example.com/v1/models');
      expect(AiService.endpoint(AiFormat.openai, 'https://api.example.com/', 'models').toString(), 'https://api.example.com/v1/models');
    });

    test('an address with its own path is used as typed', () {
      expect(
        AiService.endpoint(AiFormat.openai, 'https://gw.example.com/api/v1', 'chat/completions').toString(),
        'https://gw.example.com/api/v1/chat/completions',
      );
    });

    test('a Claude address gets /v1 once', () {
      expect(AiService.endpoint(AiFormat.claude, 'https://api.example.com', 'messages').toString(), 'https://api.example.com/v1/messages');
      expect(AiService.endpoint(AiFormat.claude, 'https://proxy.example.com/v1', 'messages').toString(), 'https://proxy.example.com/v1/messages');
    });

    test('an address without a scheme is taken as https', () {
      expect(AiService.endpoint(AiFormat.openai, 'api.example.com', 'models').toString(), 'https://api.example.com/v1/models');
    });
  });

  test('nothing is set up out of the box', () async {
    final ai = AiService(AppConfig(), await AppSettings.load());
    expect(ai.enabled, isTrue);
    expect(ai.isConfigured, isFalse);
    expect(ai.baseUrlFor(ai.format), isEmpty);
    expect(ai.keyFor(ai.format), isEmpty);
    expect(() => ai.complete(system: 's', user: 'u'), throwsA(isA<AiException>()));
  });

  test('OpenAI-compatible models are fetched with the key, sorted and kept', () async {
    late http.Request seen;
    final ai = await service(
      AiFormat.openai,
      'https://api.example.com',
      MockClient((request) async {
        seen = request;
        return http.Response(
          jsonEncode({
            'data': [
              {'id': 'zeta'},
              {'id': 'alpha'},
            ],
          }),
          200,
        );
      }),
    );
    final models = await ai.fetchModels(AiFormat.openai);
    expect(seen.url.toString(), 'https://api.example.com/v1/models');
    expect(seen.headers['authorization'], 'Bearer test-key');
    expect([for (final m in models) m.id], ['alpha', 'zeta']);
    expect([for (final m in ai.modelsFor(AiFormat.openai)) m.id], ['alpha', 'zeta'], reason: 'kept for the settings page');
  });

  test('Claude models come with their limits and whether they take an effort', () async {
    late http.Request seen;
    final ai = await service(
      AiFormat.claude,
      'https://api.example.com',
      MockClient((request) async {
        seen = request;
        return http.Response(
          jsonEncode({
            'data': [
              {
                'id': 'model-a',
                'display_name': 'Model A',
                'max_tokens': 128000,
                'capabilities': {
                  'effort': {'supported': true},
                },
              },
              {
                'id': 'model-b',
                'display_name': 'Model B',
                'max_tokens': 8192,
                'capabilities': {
                  'effort': {'supported': false},
                },
              },
            ],
            'has_more': false,
          }),
          200,
        );
      }),
    );
    final models = await ai.fetchModels(AiFormat.claude);
    expect(seen.url.path, '/v1/models');
    expect(seen.headers['x-api-key'], 'test-key');
    expect(seen.headers['anthropic-version'], isNotEmpty);
    expect(models.first.label, 'Model A（model-a）');
    expect(models.first.effort, isTrue);
    expect(models.last.effort, isFalse);
    expect(models.last.maxTokens, 8192);
  });

  test('a wrong key says so', () async {
    final ai = await service(AiFormat.openai, 'https://api.example.com', MockClient((_) async => http.Response('{"error":{"message":"bad key"}}', 401)));
    expect(() => ai.fetchModels(AiFormat.openai), throwsA(predicate((e) => '$e'.contains('API Key 无效'))));
  });

  test('a setting the model turns down is dropped and the request sent again', () async {
    final bodies = <Map<String, dynamic>>[];
    final ai = await service(
      AiFormat.openai,
      'https://api.example.com',
      MockClient.streaming((request, body) async {
        final sent = jsonDecode(await body.bytesToString()) as Map<String, dynamic>;
        bodies.add(sent);
        if (sent.containsKey('reasoning_effort')) {
          return http.StreamedResponse(Stream.value(utf8.encode('{"error":{"message":"Unrecognized request argument: reasoning_effort"}}')), 400);
        }
        const sse = 'data: {"choices":[{"delta":{"content":"你好"}}]}\n\ndata: [DONE]\n\n';
        return http.StreamedResponse(Stream.value(utf8.encode(sse)), 200);
      }),
      model: 'm',
    );
    expect(await ai.complete(system: 's', user: 'u'), '你好');
    expect(bodies, hasLength(2));
    expect(bodies.last.containsKey('reasoning_effort'), isFalse);
    expect(bodies.last['model'], 'm');
  });

  test('switched off, nothing is sent', () async {
    var sent = 0;
    final ai = await service(
      AiFormat.openai,
      'https://api.example.com',
      MockClient((_) async {
        sent++;
        return http.Response('', 200);
      }),
      model: 'm',
    );
    final settings = await AppSettings.load();
    settings.aiEnabled = false;
    final off = AiService(
      AppConfig(),
      settings,
      transport: MockClient((_) async {
        sent++;
        return http.Response('', 200);
      }),
    );
    expect(ai.isConfigured, isTrue);
    await expectLater(off.complete(system: 's', user: 'u'), throwsA(predicate((e) => '$e'.contains('已关闭'))));
    expect(sent, 0);
  });

  test('nothing is sent before the user agreed to it', () async {
    var sent = 0;
    final ai = await service(
      AiFormat.openai,
      'https://api.example.com',
      MockClient((_) async {
        sent++;
        return http.Response('', 200);
      }),
      model: 'm',
    );
    // The same stored preferences as the service's own settings.
    (await AppSettings.load()).aiConsented = false;
    expect(ai.isConfigured, isTrue);
    await expectLater(ai.complete(system: 's', user: 'u'), throwsA(predicate((e) => '$e'.contains('同意'))));
    expect(sent, 0);
  });

  group('rare messages', () {
    test('a rich message reads as its plain text, a block per line', () {
      final rich = {
        'blocks': [
          {
            '@type': 'pageBlockTitle',
            'title': {'@type': 'richTextPlain', 'text': '标题'},
          },
          {
            '@type': 'pageBlockParagraph',
            'text': {
              '@type': 'richTexts',
              'texts': [
                {'@type': 'richTextPlain', 'text': '第一句，'},
                {
                  '@type': 'richTextBold',
                  'text': {'@type': 'richTextPlain', 'text': '加粗'},
                },
              ],
            },
          },
        ],
      };
      expect(richMessageText(rich), '标题\n第一句，加粗');
    });

    test('prices are written in each currency\'s own units', () {
      expect(formatPrice('USD', 1250), '12.50 USD');
      expect(formatPrice('JPY', 500), '500 JPY');
      expect(formatPrice('KWD', 1250), '1.250 KWD');
      expect(formatPrice('XTR', 50), '50 颗星星');
    });
  });
}
