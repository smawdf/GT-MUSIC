import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/source.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  const dynamicHeaders = <String, String>{
    'Referer': 'https://a.test/',
    'User-Agent': 'UA-1',
  };

  SourceSpec makeSpec({
    required Future<SourceLink> Function(String rid) fetchLink,
    Map<String, String> headers = const <String, String>{},
  }) =>
      SourceSpec(
        id: 'mf-test',
        platform: '插件',
        name: 'mock',
        desc: 'mock',
        seed: 10,
        fetch: (rid) async => 'https://cdn.invalid/$rid.mp3',
        fetchLink: fetchLink,
        headers: headers,
      );

  test('fetchLink 的动态头传播到 Resolved.headers 和字节探测', () async {
    final probedHeaders = <Map<String, String>>[];
    final router = SourceRouter(
      customSpecs: [
        makeSpec(fetchLink: (rid) async => SourceLink(
          'https://cdn/$rid.mp3',
          headers: dynamicHeaders,
        )),
      ],
      mediaProbe: (url, headers) async {
        probedHeaders.add(headers);
        return const MediaProbe(bytes: 24 * 1024 * 1024, format: 'mp3');
      },
    );
    addTearDown(router.dispose);

    final resolved = await router.resolve('rid-dyn-1', forceRefresh: true);
    expect(resolved.headers, dynamicHeaders);
    expect(probedHeaders, hasLength(1));
    expect(probedHeaders.single, dynamicHeaders);
  });

  test('动态头在缓存命中后依然保留', () async {
    final probedHeaders = <Map<String, String>>[];
    final router = SourceRouter(
      customSpecs: [
        makeSpec(fetchLink: (rid) async => SourceLink(
          'https://cdn/$rid.mp3',
          headers: dynamicHeaders,
        )),
      ],
      verifyCachedUrls: true,
      mediaProbe: (url, headers) async {
        probedHeaders.add(headers);
        return const MediaProbe(bytes: 24 * 1024 * 1024, format: 'mp3');
      },
    );
    addTearDown(router.dispose);

    final first = await router.resolve('rid-dyn-2', forceRefresh: true);
    expect(first.headers, dynamicHeaders);
    final hit = await router.resolve('rid-dyn-2');
    expect(hit.headers, dynamicHeaders, reason: '缓存命中不能把动态头丢掉');
    // 1 次探测（解析）+ 1 次存活探测（命中），都带上同一组头。
    expect(probedHeaders, hasLength(2));
    expect(probedHeaders.every((h) => h == dynamicHeaders), isTrue);
  });

  test('静态头与动态头合并，同名键以动态头为准', () async {
    final probedHeaders = <Map<String, String>>[];
    final router = SourceRouter(
      customSpecs: [
        makeSpec(
          headers: const <String, String>{
            'Referer': 'https://static.test/',
            'X-Static': 'S',
          },
          fetchLink: (rid) async => SourceLink(
            'https://cdn/$rid.mp3',
            headers: const <String, String>{
              'Referer': 'https://a.test/',
              'User-Agent': 'UA-1',
            },
          ),
        ),
      ],
      mediaProbe: (url, headers) async {
        probedHeaders.add(headers);
        return const MediaProbe(bytes: 24 * 1024 * 1024, format: 'mp3');
      },
    );
    addTearDown(router.dispose);

    final expected = <String, String>{
      'Referer': 'https://a.test/',
      'X-Static': 'S',
      'User-Agent': 'UA-1',
    };
    final resolved = await router.resolve('rid-dyn-3', forceRefresh: true);
    expect(resolved.headers, expected);
    expect(probedHeaders.single, expected);
  });

  test('probeSource 也把动态头带进校验', () async {
    final probedHeaders = <Map<String, String>>[];
    final spec = makeSpec(fetchLink: (rid) async => SourceLink(
      'https://cdn/$rid.mp3',
      headers: dynamicHeaders,
    ));
    final router = SourceRouter(
      customSpecs: [spec],
      mediaProbe: (url, headers) async {
        probedHeaders.add(headers);
        return const MediaProbe(bytes: 24 * 1024 * 1024, format: 'mp3');
      },
    );
    addTearDown(router.dispose);

    final result = await router.probeSource(spec, 'rid-probe-1');
    expect(result.ok, isTrue);
    expect(probedHeaders.single, dynamicHeaders);
  });

  test('RemoteBook.mf 的 localId 与 sourceOfLocalId 往返', () {
    const book = RemoteBook(
      id: 'abcd',
      title: '插件书',
      artist: '',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      sourceId: RemoteBook.mf,
    );
    expect(RemoteBook.mf, 'mf');
    expect(book.localId, 'fabcd');
    expect(RemoteBook.sourceOfLocalId(book.localId), RemoteBook.mf);
    expect(book.sourceLabel, '插件');
  });
}
