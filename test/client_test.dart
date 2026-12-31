import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pockettube/src/core/api.dart';

void main() {
  test('YtdlpApi sends bearer token and a Content-Length JSON body', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    String? seenAuth;
    String? seenBody;
    String? seenPath;
    String? seenMethod;
    String? seenContentLength;
    server.listen((request) async {
      seenAuth = request.headers.value(HttpHeaders.authorizationHeader);
      seenPath = request.uri.path;
      seenMethod = request.method;
      seenContentLength = request.headers.value(
        HttpHeaders.contentLengthHeader,
      );
      seenBody = await utf8.decoder.bind(request).join();
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'title': 'Demo clip',
          'formats': [],
          'merge_only_formats': 0,
        }),
      );
      await request.response.close();
    });

    final api = YtdlpApi(port: server.port, token: 'tok');
    addTearDown(api.close);
    final info = await api.analyze('https://example.invalid/watch');
    expect(info.title, 'Demo clip');
    expect(seenMethod, 'POST');
    expect(seenPath, '/api/v1/info');
    expect(seenAuth, 'Bearer tok');
    expect(seenContentLength, isNotNull);
    expect(jsonDecode(seenBody!), {'url': 'https://example.invalid/watch'});
  });

  test('YtdlpApi reads and deletes cookie status', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final seen = <String>[];
    server.listen((request) async {
      seen.add('${request.method} ${request.uri.path}');
      request.response.headers.contentType = ContentType.json;
      if (request.method == 'DELETE') {
        request.response.write(
          jsonEncode({
            'deleted': true,
            'present': false,
            'bytes': 0,
            'modified_at': 0,
          }),
        );
      } else {
        request.response.write(
          jsonEncode({'present': true, 'bytes': 82, 'modified_at': 1798600000}),
        );
      }
      await request.response.close();
    });

    final api = YtdlpApi(port: server.port, token: 'tok');
    addTearDown(api.close);
    final status = await api.cookies();
    expect(status.present, isTrue);
    expect(status.bytes, 82);
    expect(await api.deleteCookies(), isTrue);
    expect(seen, ['GET /api/v1/cookies', 'DELETE /api/v1/cookies']);
  });

  test('YtdlpApi surfaces service error messages', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = 400;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'error': 'url is required'}));
      await request.response.close();
    });

    final api = YtdlpApi(port: server.port, token: 'tok');
    addTearDown(api.close);
    await expectLater(
      api.analyze('bad'),
      throwsA(
        isA<ApiException>().having(
          (error) => error.message,
          'message',
          'url is required',
        ),
      ),
    );
  });
}
