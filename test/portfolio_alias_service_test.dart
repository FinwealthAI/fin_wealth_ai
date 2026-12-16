import 'package:dio/dio.dart';
import 'package:fin_wealth/services/portfolio_alias_service.dart';
import 'package:flutter_test/flutter_test.dart';

class MemStore implements KeyValueStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

class FakeRadar implements RadarClient {
  FakeRadar(this.table, {this.matches = const []});
  final Map<String, dynamic> table;
  final List<Map<String, dynamic>> matches;
  final calls = <String>[];
  @override
  Future<dynamic> getTable(String url, String token) async {
    calls.add('GET $url');
    return table;
  }

  @override
  Future<Map<String, dynamic>> postMatch(String url, String token, List<String> names) async {
    calls.add('POST $url ${names.join(',')}');
    return {'matches': matches.where((m) => names.contains(m['name'])).toList()};
  }
}

const token = 'abcdefghijklmnopqrstuvwxyz1234';

Map<String, dynamic> table() => {
      'version': 1,
      'entries': [
        {
          'key': 'p1',
          'alias': 'Khách A',
          'names': ['Nguyễn Văn Mẫu']
        },
        {
          'key': 'p2',
          'alias': 'Khách B',
          'names': ['Trần Thị Thử']
        },
      ],
      'moved': {'old1': 'p2'},
    };

void main() {
  group('tên thật chỉ trên máy', () {
    test('lưu, đọc lại và hiện tên thật thay bí danh', () async {
      final store = MemStore();
      final svc = PortfolioAliasService(store: store, radar: FakeRadar(table()));
      await svc.setRealName(7, '  Nguyễn  Văn Mẫu ', alias: 'Danh mục 1');
      expect(await svc.displayName(7, 'Danh mục 1'), 'Nguyễn Văn Mẫu');
      expect(await svc.displayName(8, 'Danh mục 2'), 'Danh mục 2');
      expect(await svc.realNames(), {7: 'Nguyễn Văn Mẫu'});
      // Đọc lại từ bộ nhớ bằng một service mới.
      final again = PortfolioAliasService(store: store, radar: FakeRadar(table()));
      expect((await again.entry(7))?.realName, 'Nguyễn Văn Mẫu');
    });

    test('tên thật trùng bí danh thì không lưu, forget xoá', () async {
      final store = MemStore();
      final svc = PortfolioAliasService(store: store, radar: FakeRadar(table()));
      await svc.setRealName(1, 'Danh mục 1', alias: 'Danh mục 1');
      expect(await svc.entry(1), isNull);
      await svc.setRealName(2, 'Cô Thử', alias: 'Danh mục 2');
      await svc.forget(2);
      expect(await svc.realNames(), isEmpty);
    });
  });

  group('bí danh', () {
    test('kiểm tra và tạo bí danh', () {
      expect(PortfolioAliasService.validateAlias(''), isNotNull);
      expect(PortfolioAliasService.validateAlias('x' * 41), isNotNull);
      expect(PortfolioAliasService.validateAlias('Cô Thử', realName: 'co thu'), isNotNull);
      expect(PortfolioAliasService.validateAlias('Danh mục 1', realName: 'Cô Thử'), isNull);
      expect(PortfolioAliasService.defaultAlias(['Danh mục 1', 'danh muc 2']), 'Danh mục 3');
      expect(PortfolioAliasService.uniqueAlias('Khách A', ['khach a']), 'Khách A (2)');
      expect(PortfolioAliasService.uniqueAlias('Khách A', ['Khách A', 'Khách A (2)']), 'Khách A (3)');
      expect(PortfolioAliasService.uniqueAlias('Khách B', ['Khách A']), 'Khách B');
      expect(PortfolioAliasService.fold('  Đặng   Ánh '), 'dang anh');
    });
  });

  group('comm-radar tuỳ chọn', () {
    test('mặc định tắt: không gọi comm-radar', () async {
      final radar = FakeRadar(table());
      final svc = PortfolioAliasService(store: MemStore(), radar: radar);
      expect((await svc.connection()).enabled, isFalse);
      expect((await svc.table()).people, isEmpty);
      expect(await svc.match(['Nguyễn Văn Mẫu']), isEmpty);
      expect(radar.calls, isEmpty);
    });

    test('lưu kết nối, giữ token cũ, tắt', () async {
      final store = MemStore();
      final svc = PortfolioAliasService(store: store, radar: FakeRadar(table()));
      expect(() => svc.saveConnection('ftp://x', token), throwsA(isA<AliasException>()));
      expect(
          () => svc.saveConnection('https://radar.example/internal/aliases', 'short'), throwsA(isA<AliasException>()));
      await svc.saveConnection('https://radar.example/internal/aliases', token);
      await svc.saveConnection('https://radar2.example/internal/aliases', '');
      final c = await svc.connection();
      expect(c.url, 'https://radar2.example/internal/aliases');
      expect(c.token, token);
      expect(c.tokenTail, '1234');
      await svc.saveConnection('', '');
      expect((await svc.connection()).enabled, isFalse);
    });

    test('bảng người, theo moved, gợi ý và từ chối', () async {
      final radar = FakeRadar(table(), matches: [
        {'name': 'Trần Thị Thử', 'key': 'p2', 'alias': 'Khách B', 'by': 'llm'},
      ]);
      final svc = PortfolioAliasService(store: MemStore(), radar: radar);
      await svc.saveConnection('https://radar.example/internal/aliases/', token);
      final t = await svc.table();
      expect(t.people.map((p) => p.alias), ['Khách A', 'Khách B']);
      expect(t.person('old1')?.key, 'p2');
      expect(t.byName('nguyen van mau')?.key, 'p1');

      final m = await svc.match(['Trần Thị Thử']);
      expect(radar.calls.last, 'POST https://radar.example/internal/aliases/match Trần Thị Thử');
      expect(m[PortfolioAliasService.fold('Trần Thị Thử')]?.key, 'p2');

      // Gợi ý theo kết quả match, rồi theo trùng tên trong bảng.
      expect(svc.suggestion(null, 'Trần Thị Thử', t, m)?.key, 'p2');
      expect(svc.suggestion(null, 'Nguyễn Văn Mẫu', t, const {})?.key, 'p1');

      await svc.reject(5, 'p1');
      expect(svc.suggestion(await svc.entry(5), 'Nguyễn Văn Mẫu', t, const {}), isNull);

      await svc.link(5, 'old1');
      final e = await svc.entry(5);
      expect(svc.suggestion(e, 'Nguyễn Văn Mẫu', t, const {}), isNull);
      expect(svc.wantedAlias(e, 'Danh mục 1', t), 'Khách B');
      await svc.unlink(5);
      expect(svc.wantedAlias(await svc.entry(5), 'Danh mục 1', t), 'Danh mục 1');
    });

    test('bảng sai dạng báo lỗi', () {
      expect(() => RadarTable.parse({'x': 1}), throwsA(isA<AliasException>()));
      final t = RadarTable.parse({
        'entries': [
          {'key': '', 'alias': 'Bỏ'},
          {'key': 'k', 'alias': 'x' * 41},
          {'key': 'ok', 'alias': 'Giữ'},
        ]
      });
      expect(t.people.map((p) => p.key), ['ok']);
    });
  });

  group('báo lỗi comm-radar', () {
    DioException err(DioExceptionType type, [int? code]) {
      final req = RequestOptions(path: 'https://radar.example/internal/aliases');
      return DioException(
          requestOptions: req,
          type: type,
          response: code == null ? null : Response(requestOptions: req, statusCode: code));
    }

    test('theo mã HTTP', () {
      expect(DioRadarClient.describeError(err(DioExceptionType.badResponse, 401)), 'comm-radar từ chối token');
      expect(DioRadarClient.describeError(err(DioExceptionType.badResponse, 404)), 'comm-radar chưa có bảng bí danh');
      expect(DioRadarClient.describeError(err(DioExceptionType.badResponse, 500)), 'comm-radar trả mã 500');
    });

    test('hết giờ chờ và lỗi mạng trên app cài máy', () {
      expect(DioRadarClient.describeError(err(DioExceptionType.connectionTimeout)), contains('không trả lời kịp'));
      expect(DioRadarClient.describeError(err(DioExceptionType.badCertificate)), contains('Chứng chỉ'));
      expect(DioRadarClient.describeError(err(DioExceptionType.connectionError)), contains('Tailscale'));
    });

    test('bản web: chỉ đúng dòng CORS cần thêm cho trang đang mở', () {
      final msg = DioRadarClient.describeError(err(DioExceptionType.connectionError),
          web: true, origin: 'https://m.finwealth.vn');
      expect(msg, contains('ALIASES_CORS_ORIGINS=https://m.finwealth.vn'));
    });
  });
}
